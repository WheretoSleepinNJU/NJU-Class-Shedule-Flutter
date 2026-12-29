import ActivityKit
import AlarmKit
import AppIntents
import Foundation
import SwiftUI

@available(iOS 26.0, *)
enum AlarmKitBackend {
  static func authorizationMap() -> [String: Any] {
    [
      "kind": "alarmKit",
      "status": authorizationStatus(AlarmManager.shared.authorizationState),
      "canRequest": AlarmManager.shared.authorizationState == .notDetermined,
      "hasSettingsPage": true
    ]
  }

  static func requestAuthorization() async -> [String: Any] {
    do {
      let state = try await AlarmManager.shared.requestAuthorization()
      return [
        "kind": "alarmKit",
        "status": authorizationStatus(state),
        "canRequest": state == .notDetermined,
        "hasSettingsPage": true
      ]
    } catch {
      return [
        "kind": "alarmKit",
        "status": "unknown",
        "canRequest": true,
        "hasSettingsPage": true
      ]
    }
  }

  static func schedule(
    _ request: AlarmRequestValue,
    platformId: String?,
    widgetExtensionRegistered: Bool
  ) async -> [String: Any] {
    let manager = AlarmManager.shared
    let state = manager.authorizationState
    // `.notDetermined` 与 `.denied` 同属"没授权、排不上"，统一报
    // authorizationDenied；调用方据此去发起授权，而不是当成平台故障。
    guard state == .authorized else {
      return alarmResult(
        request,
        outcome: "notScheduled",
        reason: "authorizationDenied",
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    }

    let stableID = StableAlarmUUID.make(for: request.id)
    let wantsSnooze = request.snoozeMillis != nil
    let canUseSnooze = wantsSnooze && widgetExtensionRegistered
    let degradedReason = wantsSnooze && !widgetExtensionRegistered ? "hostNotConfigured" : nil
    let record = AlarmRebuildRecord(request: request, platformId: stableID.uuidString.lowercased())

    do {
      // Persist before the schedule call can report success.
      try AlarmPersistence.put(record)
      // AlarmKit 对"已存在（含正在响铃）"的同一 id 再次 schedule 会抛
      // AlarmServiceError(.invalidInput)（实测 iOS 26.4 模拟器）。稳定 UUID
      // 由逻辑 ID 派生，重复 schedule 时 oldID == stableID，因此必须显式先取消
      // 这一条，而不是只处理"平台身份变了"的情况。
      let existing = (try? manager.alarms) ?? []
      var superseded = Set<UUID>()
      superseded.insert(stableID)
      if let oldID = platformId.flatMap(UUID.init(uuidString:)) {
        superseded.insert(oldID)
      }
      for id in superseded where existing.contains(where: { $0.id == id }) {
        try? manager.cancel(id: id)
      }

      let alert = makeAlert(title: request.title, includesSnooze: canUseSnooze)
      let presentation = AlarmPresentation(
        alert: alert,
        countdown: canUseSnooze
          ? AlarmPresentation.Countdown(title: LocalizedStringResource(stringLiteral: request.title))
          : nil,
        paused: canUseSnooze
          ? AlarmPresentation.Paused(
            title: LocalizedStringResource(stringLiteral: request.title),
            resumeButton: AlarmButton(
              text: LocalizedStringResource(stringLiteral: "Resume"),
              textColor: .white,
              systemImageName: "play.fill"
            )
          )
          : nil
      )
      let metadata = SystemAlarmMetadata(
        logicalID: request.id,
        fireAtEpochMillis: record.fireAtEpochMillis,
        title: request.title,
        body: request.body
      )
      let attributes = AlarmAttributes<SystemAlarmMetadata>(
        presentation: presentation,
        metadata: metadata,
        tintColor: .orange
      )
      let countdownDuration: Alarm.CountdownDuration? = canUseSnooze
        ? Alarm.CountdownDuration(
          preAlert: nil,
          postAlert: Double(request.snoozeMillis!) / 1000
        )
        : nil
      let sound: AlertConfiguration.AlertSound = request.soundAsset.map {
        .named($0)
      } ?? .default
      let configuration = AlarmManager.AlarmConfiguration(
        countdownDuration: countdownDuration,
        schedule: .fixed(request.fireAt),
        attributes: attributes,
        stopIntent: SystemAlarmStopIntent(logicalID: request.id),
        secondaryIntent: canUseSnooze ? SystemAlarmSnoozeIntent(logicalID: request.id) : nil,
        sound: sound
      )

      _ = try await manager.schedule(id: stableID, configuration: configuration)
      AlarmEventBroadcast.emit([
        "id": request.id,
        "kind": "scheduled",
        "reliability": "confirmed",
        "atEpochMillis": nowMillis,
        "payload": request.payload,
        "message": NSNull()
      ])
      return alarmResult(
        request,
        outcome: degradedReason == nil ? "scheduled" : "degraded",
        reason: degradedReason,
        platformId: stableID.uuidString.lowercased(),
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    } catch AlarmManager.AlarmError.maximumLimitReached {
      try? AlarmPersistence.removeRecord(id: request.id)
      emitError(request, message: "maximumLimitReached")
      return alarmResult(
        request,
        outcome: "notScheduled",
        reason: "capacityReached",
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    } catch {
      try? AlarmPersistence.removeRecord(id: request.id)
      emitError(request, message: error.localizedDescription)
      return alarmResult(
        request,
        outcome: "notScheduled",
        reason: "platformError",
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    }
  }

  static func cancel(logicalID: String, platformID: UUID) async -> Bool {
    do {
      let payload = AlarmPersistence.record(for: logicalID)?.payload ?? [:]
      let alarms = try AlarmManager.shared.alarms
      if alarms.contains(where: { $0.id == platformID }) {
        try AlarmManager.shared.cancel(id: platformID)
      }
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

  static func scheduled() throws -> [[String: Any]] {
    let alarms = try AlarmManager.shared.alarms
    let records = Dictionary(uniqueKeysWithValues: AlarmPersistence.records().map { ($0.id, $0) })
    // `.alerting` 表示"已经响了、等用户处理"，不是待触发。把它算进来会让
    // `scheduled()` 与 `coverage().coveredUntil` 一起撒谎（实测：响过的闹钟
    // 仍留在 `alarms` 里直到被 dismiss）。
    return alarms.filter { $0.state != .alerting }.compactMap { alarm in
      let record = records.values.first(where: { StableAlarmUUID.make(for: $0.id) == alarm.id })
      guard let fireAt = record?.fireAt ?? fixedFireDate(alarm.schedule) else { return nil }
      let logicalID = record?.id ?? alarm.id.uuidString.lowercased()
      return [
        "id": logicalID,
        "fireAtEpochMillis": Int64(fireAt.timeIntervalSince1970 * 1000),
        "scheduler": "system",
        "ringer": "system",
        "exact": true,
        "systemVerified": true,
        "payload": record?.payload ?? [:],
        "platformId": alarm.id.uuidString.lowercased()
      ]
    }
  }

  private static func fixedFireDate(_ schedule: Alarm.Schedule?) -> Date? {
    guard case let .fixed(date)? = schedule else { return nil }
    return date
  }

  private static func makeAlert(title: String, includesSnooze: Bool) -> AlarmPresentation.Alert {
    let secondaryButton = includesSnooze
      ? AlarmButton(
        text: LocalizedStringResource(stringLiteral: "Snooze"),
        textColor: .white,
        systemImageName: "zzz"
      )
      : nil
    if #available(iOS 26.1, *) {
      return AlarmPresentation.Alert(
        title: LocalizedStringResource(stringLiteral: title),
        secondaryButton: secondaryButton,
        secondaryButtonBehavior: includesSnooze ? .countdown : nil
      )
    }
    return AlarmPresentation.Alert(
      title: LocalizedStringResource(stringLiteral: title),
      stopButton: AlarmButton(
        text: LocalizedStringResource(stringLiteral: "Stop"),
        textColor: .white,
        systemImageName: "stop.fill"
      ),
      secondaryButton: secondaryButton,
      secondaryButtonBehavior: includesSnooze ? .countdown : nil
    )
  }

  private static func authorizationStatus(_ state: AlarmManager.AuthorizationState) -> String {
    switch state {
    case .authorized: return "granted"
    case .denied: return "denied"
    case .notDetermined: return "notDetermined"
    @unknown default: return "unknown"
    }
  }

  private static func emitError(_ request: AlarmRequestValue, message: String) {
    AlarmEventBroadcast.emit([
      "id": request.id,
      "kind": "error",
      "reliability": "confirmed",
      "atEpochMillis": nowMillis,
      "payload": request.payload,
      "message": message
    ])
  }

  private static func alarmResult(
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
      "ringer": "system",
      "scheduledAtEpochMillis": outcome == "notScheduled"
        ? NSNull()
        : Int64(request.fireAt.timeIntervalSince1970 * 1000),
      "exact": outcome != "notScheduled",
      "reason": reason as Any? ?? NSNull(),
      "constraints": constraints,
      "platformId": platformId as Any? ?? NSNull()
    ]
  }

  private static var nowMillis: Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
  }
}
