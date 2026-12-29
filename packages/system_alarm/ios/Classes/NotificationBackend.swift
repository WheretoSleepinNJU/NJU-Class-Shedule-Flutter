import AVFoundation
import Foundation
import UserNotifications

enum NotificationBackend {
  static func schedule(
    _ request: AlarmRequestValue,
    widgetExtensionRegistered: Bool
  ) async -> [String: Any] {
    let settings = await notificationSettings()
    // `.notDetermined` 与 `.denied` 一样不能排：实测 iOS 会在未授权时对 `add`
    // 返回成功，但**不保留** pending request（系统侧查询为 0），
    // 若在这里报 degraded 就等于谎称"已排程"。
    switch settings.authorizationStatus {
    case .authorized, .provisional, .ephemeral:
      break
    case .denied, .notDetermined:
      return notificationResult(
        request,
        outcome: "notScheduled",
        reason: "authorizationDenied",
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    @unknown default:
      return notificationResult(
        request,
        outcome: "notScheduled",
        reason: "authorizationDenied",
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    }

    let identifier = "sa_\(request.id)"
    let existingPending = await pendingRequests()
    if existingPending.count >= 64 && !existingPending.contains(where: { $0.identifier == identifier }) {
      return notificationResult(
        request,
        outcome: "notScheduled",
        reason: "capacityReached",
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    }
    let content = UNMutableNotificationContent()
    content.title = request.title
    content.body = request.body ?? ""
    content.interruptionLevel = .timeSensitive
    content.userInfo = [:]

    var reason: String? = "notificationOnly"
    if let soundAsset = request.soundAsset {
      if let soundName = usableNotificationSound(named: soundAsset) {
        content.sound = UNNotificationSound(named: UNNotificationSoundName(rawValue: soundName))
      } else {
        content.sound = .default
        reason = "soundFallback"
      }
    } else {
      content.sound = .default
    }

    let trigger = calendarTrigger(for: request.fireAt)
    let notification = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
    do {
      try AlarmPersistence.put(AlarmRebuildRecord(request: request, platformId: identifier))
      try await UNUserNotificationCenter.current().add(notification)
      // `add` 只表示系统"接收"了请求。再查一次系统侧 pending，
      // 确认它真的被保留，不靠返回值推断存在。
      let kept = await pendingRequests().contains { $0.identifier == identifier }
      guard kept else {
        try? AlarmPersistence.removeRecord(id: request.id)
        AlarmEventBroadcast.emit([
          "id": request.id,
          "kind": "error",
          "reliability": "confirmed",
          "atEpochMillis": nowMillis,
          "payload": request.payload,
          "message": "系统接受了通知请求但未保留（未授权或被系统丢弃）"
        ])
        return notificationResult(
          request,
          outcome: "notScheduled",
          reason: "platformError",
          widgetExtensionRegistered: widgetExtensionRegistered
        )
      }
      AlarmEventBroadcast.emit([
        "id": request.id,
        "kind": "scheduled",
        "reliability": "confirmed",
        "atEpochMillis": nowMillis,
        "payload": request.payload,
        "message": NSNull()
      ])
      return notificationResult(
        request,
        outcome: "degraded",
        reason: reason,
        platformId: identifier,
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    } catch {
      try? AlarmPersistence.removeRecord(id: request.id)
      AlarmEventBroadcast.emit([
        "id": request.id,
        "kind": "error",
        "reliability": "confirmed",
        "atEpochMillis": nowMillis,
        "payload": request.payload,
        "message": error.localizedDescription
      ])
      return notificationResult(
        request,
        outcome: "notScheduled",
        reason: "platformError",
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    }
  }

  static func cancel(logicalID: String, platformID: String?) async -> Bool {
    let identifier = platformID ?? "sa_\(logicalID)"
    let payload = AlarmPersistence.record(for: logicalID)?.payload ?? [:]
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
    let remaining = (await pendingRequests()).contains(where: { $0.identifier == identifier })
    guard !remaining else { return false }
    let stillDelivered = (await deliveredNotifications()).contains {
      $0.request.identifier == identifier
    }
    guard !stillDelivered else { return false }
    do {
      try AlarmPersistence.removeRecord(id: logicalID)
      AlarmEventBroadcast.emit([
        "id": logicalID,
        "kind": "cancelled",
        "reliability": "confirmed",
        "atEpochMillis": nowMillis,
        "payload": payload,
        "message": NSNull()
      ])
      return true
    } catch {
      return false
    }
  }

  static func scheduled() async -> [[String: Any]] {
    let requests = await pendingRequests()
    let records = Dictionary(uniqueKeysWithValues: AlarmPersistence.records().map { ($0.id, $0) })
    let result: [[String: Any]] = requests.compactMap { pending in
      guard pending.identifier.hasPrefix("sa_") else { return nil }
      let id = String(pending.identifier.dropFirst(3))
      let record = records[id]
      let date = (pending.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
        ?? (pending.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
        ?? record?.fireAt
        ?? Date()
      return [
        "id": id,
        "fireAtEpochMillis": Int64(date.timeIntervalSince1970 * 1000),
        "scheduler": "system",
        "ringer": "notification",
        "exact": false,
        "systemVerified": true,
        "payload": record?.payload ?? [:],
        "platformId": pending.identifier
      ]
    }
    let pendingIDs = Set(requests.map(\.identifier))
    let delivered = await deliveredNotifications()
    let deliveredIDs = Set(delivered.map { $0.request.identifier })
    for record in records.values where !pendingIDs.contains("sa_\(record.id)") {
      if deliveredIDs.contains("sa_\(record.id)") {
        emitInferredEvent(record: record, kind: "alerting")
        emitInferredEvent(record: record, kind: "fired")
      } else if record.fireAt <= Date() {
        emitInferredEvent(record: record, kind: "fired")
      } else {
        emitInferredEvent(record: record, kind: "removed", reliability: "confirmed")
      }
    }
    return result
  }

  static func authorizationMaps() async -> [[String: Any]] {
    authorizationMaps(settings: await notificationSettings())
  }

  static func requestAuthorization(
    kind: String,
    completion: @escaping ([String: Any]) -> Void
  ) {
    UNUserNotificationCenter.current().requestAuthorization(
      options: [.alert, .sound, .badge]
    ) { _, _ in
      UNUserNotificationCenter.current().getNotificationSettings { settings in
        let maps = authorizationMaps(settings: settings)
        let requested = maps.first(where: { $0["kind"] as? String == kind })
          ?? ["kind": kind, "status": "unknown", "canRequest": false, "hasSettingsPage": true]
        DispatchQueue.main.async { completion(requested) }
      }
    }
  }

  private static func authorizationMaps(settings: UNNotificationSettings) -> [[String: Any]] {
    [
      [
        "kind": "notifications",
        "status": status(settings.authorizationStatus),
        "canRequest": settings.authorizationStatus == .notDetermined,
        "hasSettingsPage": true
      ],
      [
        "kind": "timeSensitive",
        "status": timeSensitiveStatus(settings),
        "canRequest": settings.timeSensitiveSetting == .notSupported
          ? false
          : settings.authorizationStatus == .notDetermined,
        "hasSettingsPage": true
      ]
    ]
  }

  private static func status(_ value: UNAuthorizationStatus) -> String {
    switch value {
    case .authorized, .provisional, .ephemeral: return "granted"
    case .denied: return "denied"
    case .notDetermined: return "notDetermined"
    @unknown default: return "unknown"
    }
  }

  private static func timeSensitiveStatus(_ settings: UNNotificationSettings) -> String {
    guard settings.authorizationStatus != .denied else { return "denied" }
    switch settings.timeSensitiveSetting {
    case .enabled: return "granted"
    case .disabled: return "denied"
    case .notSupported: return "unknown"
    @unknown default: return "unknown"
    }
  }

  private static func calendarTrigger(for date: Date) -> UNCalendarNotificationTrigger {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    var components = calendar.dateComponents(
      [.year, .month, .day, .hour, .minute, .second],
      from: date
    )
    components.calendar = calendar
    components.timeZone = calendar.timeZone
    return UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
  }

  private static func usableNotificationSound(named asset: String) -> String? {
    let url = URL(fileURLWithPath: asset)
    let name = url.lastPathComponent
    let baseName = url.deletingPathExtension().lastPathComponent
    let ext = url.pathExtension.isEmpty ? nil : url.pathExtension
    guard let soundURL = Bundle.main.url(forResource: baseName, withExtension: ext),
          let player = try? AVAudioPlayer(contentsOf: soundURL),
          player.duration < 30 else {
      return nil
    }
    return name
  }

  private static func notificationResult(
    _ request: AlarmRequestValue,
    outcome: String,
    reason: String? = nil,
    platformId: String? = nil,
    widgetExtensionRegistered: Bool
  ) -> [String: Any] {
    var constraints: [[String: Any]] = [
      ["kind": "silentSwitch", "detectable": false, "satisfied": NSNull(), "detail": NSNull()],
      ["kind": "alarmVolume", "detectable": false, "satisfied": NSNull(), "detail": NSNull()],
      ["kind": "timeZoneFollow", "detectable": true, "satisfied": false, "detail": NSNull()]
    ]
    if request.snoozeMillis != nil {
      constraints.append([
        "kind": "hostConfigured",
        "detectable": true,
        "satisfied": widgetExtensionRegistered,
        "detail": NSNull()
      ])
    }
    return [
      "id": request.id,
      "outcome": outcome,
      "scheduler": "system",
      "ringer": "notification",
      "scheduledAtEpochMillis": outcome == "notScheduled"
        ? NSNull()
        : Int64(request.fireAt.timeIntervalSince1970 * 1000),
      "exact": false,
      "reason": reason as Any? ?? NSNull(),
      "constraints": constraints,
      "platformId": platformId as Any? ?? NSNull()
    ]
  }

  private static func notificationSettings() async -> UNNotificationSettings {
    await withCheckedContinuation { continuation in
      UNUserNotificationCenter.current().getNotificationSettings {
        continuation.resume(returning: $0)
      }
    }
  }

  private static func pendingRequests() async -> [UNNotificationRequest] {
    await withCheckedContinuation { continuation in
      UNUserNotificationCenter.current().getPendingNotificationRequests {
        continuation.resume(returning: $0)
      }
    }
  }

  private static func deliveredNotifications() async -> [UNNotification] {
    await withCheckedContinuation { continuation in
      UNUserNotificationCenter.current().getDeliveredNotifications {
        continuation.resume(returning: $0)
      }
    }
  }

  private static let eventLedgerLock = NSLock()
  private static var emittedEventKeys = Set<String>()

  private static func emitInferredEvent(
    record: AlarmRebuildRecord,
    kind: String,
    reliability: String = "inferred"
  ) {
    let key = "\(record.id)|\(kind)|\(record.fireAtEpochMillis)"
    eventLedgerLock.lock()
    let shouldEmit = emittedEventKeys.insert(key).inserted
    eventLedgerLock.unlock()
    guard shouldEmit else { return }
    AlarmEventBroadcast.emit([
      "id": record.id,
      "kind": kind,
      "reliability": reliability,
      "atEpochMillis": nowMillis,
      "payload": record.payload,
      "message": NSNull()
    ])
  }

  private static var nowMillis: Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
  }
}
