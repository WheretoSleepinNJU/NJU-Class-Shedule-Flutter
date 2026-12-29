import Flutter
import Foundation
#if canImport(AlarmKit)
import AlarmKit
#endif

final class AlarmEventStream: NSObject, FlutterStreamHandler {
  private var sink: FlutterEventSink?
  private var journalObserver: NSObjectProtocol?
  private var alarmUpdatesTask: Task<Void, Never>?
  private var lastKnownAlarms: [UUID: String] = [:]
  private var isReplaying = false
  private var bufferedLiveEvents: [[String: Any]] = []

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    isReplaying = true
    startIntentObserver()
    for event in AlarmPersistence.pendingJournalEvents() {
      events(event)
    }
    isReplaying = false
    bufferedLiveEvents.forEach(events)
    bufferedLiveEvents.removeAll()
    startAlarmKitUpdates()
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    alarmUpdatesTask?.cancel()
    alarmUpdatesTask = nil
    if let journalObserver {
      NotificationCenter.default.removeObserver(journalObserver)
      self.journalObserver = nil
    }
    bufferedLiveEvents.removeAll()
    return nil
  }

  func emit(_ event: [String: Any]) {
    DispatchQueue.main.async { self.sink?(event) }
  }

  private func startIntentObserver() {
    journalObserver = NotificationCenter.default.addObserver(
      forName: AlarmEventBroadcast.notificationName,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      guard let self,
            let event = notification.userInfo?["event"] as? [String: Any] else { return }
      if self.isReplaying {
        self.bufferedLiveEvents.append(event)
      } else {
        self.sink?(event)
      }
    }
  }

  private func startAlarmKitUpdates() {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      alarmUpdatesTask?.cancel()
      alarmUpdatesTask = Task { [weak self] in
        guard let self else { return }
        let manager = AlarmManager.shared
        do {
          for alarm in try manager.alarms {
            self.lastKnownAlarms[alarm.id] = alarm.state == .alerting ? "alerting" : "scheduled"
          }
        } catch {
          self.emit([
            "id": "",
            "kind": "error",
            "reliability": "confirmed",
            "atEpochMillis": Self.nowMillis,
            "payload": [:],
            "message": error.localizedDescription
          ])
        }

        for record in AlarmPersistence.records()
        where record.fireAt <= Date() && !self.lastKnownAlarms.keys.contains(StableAlarmUUID.make(for: record.id)) {
          self.emit([
            "id": record.id,
            "kind": "fired",
            "reliability": "inferred",
            "atEpochMillis": Self.nowMillis,
            "payload": record.payload,
            "message": NSNull()
          ])
        }

        for await alarms in manager.alarmUpdates {
          guard !Task.isCancelled else { break }
          let current = Dictionary(uniqueKeysWithValues: alarms.map { ($0.id, $0) })
          for alarm in alarms where alarm.state == .alerting {
            let wasAlerting = self.lastKnownAlarms[alarm.id] == "alerting"
            if !wasAlerting {
              self.emitAlarmEvent(id: alarm.id, kind: "alerting", reliability: "confirmed")
            }
            self.lastKnownAlarms[alarm.id] = "alerting"
          }

          let disappeared = self.lastKnownAlarms.keys.filter { current[$0] == nil }
          for alarmID in disappeared {
            let logicalID = self.logicalID(for: alarmID)
            let record = AlarmPersistence.record(for: logicalID)
            let fired = record.map { $0.fireAt <= Date() } ?? false
            self.emitAlarmEvent(
              id: alarmID,
              kind: fired ? "fired" : "removed",
              reliability: fired ? "inferred" : "confirmed"
            )
            self.lastKnownAlarms.removeValue(forKey: alarmID)
          }
          for alarm in alarms where self.lastKnownAlarms[alarm.id] != "alerting" {
            self.lastKnownAlarms[alarm.id] = "scheduled"
          }
        }
      }
    }
    #endif
  }

  private func logicalID(for platformID: UUID) -> String {
    AlarmPersistence.records().first(where: {
      StableAlarmUUID.make(for: $0.id) == platformID
    })?.id ?? platformID.uuidString.lowercased()
  }

  private func emitAlarmEvent(id platformID: UUID, kind: String, reliability: String) {
    let logicalID = logicalID(for: platformID)
    let record = AlarmPersistence.record(for: logicalID)
    emit([
      "id": logicalID,
      "kind": kind,
      "reliability": reliability,
      "atEpochMillis": Self.nowMillis,
      "payload": record?.payload ?? [:],
      "message": NSNull()
    ])
  }

  private static var nowMillis: Int64 {
    Int64(Date().timeIntervalSince1970 * 1000)
  }
}

enum AlarmEventBroadcast {
  static let notificationName = Notification.Name("system_alarm.event_broadcast")

  static func emit(_ event: [String: Any]) {
    NotificationCenter.default.post(
      name: notificationName,
      object: nil,
      userInfo: ["event": event]
    )
  }
}
