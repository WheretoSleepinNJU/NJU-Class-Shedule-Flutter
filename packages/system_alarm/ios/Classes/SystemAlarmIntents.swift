import AppIntents
import Foundation

@available(iOS 26.0, *)
struct SystemAlarmStopIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Stop alarm"
  static var openAppWhenRun = false

  @Parameter(title: "Alarm ID")
  var logicalID: String

  init() {}

  init(logicalID: String) {
    self.logicalID = logicalID
  }

  func perform() async throws -> some IntentResult {
    try AlarmPersistence.appendIntentEvent(id: logicalID, kind: "stopped")
    return .result()
  }
}

@available(iOS 26.0, *)
struct SystemAlarmSnoozeIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Snooze alarm"
  static var openAppWhenRun = false

  @Parameter(title: "Alarm ID")
  var logicalID: String

  init() {}

  init(logicalID: String) {
    self.logicalID = logicalID
  }

  func perform() async throws -> some IntentResult {
    try AlarmPersistence.appendIntentEvent(id: logicalID, kind: "snoozed")
    return .result()
  }
}
