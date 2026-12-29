import Flutter
import Foundation
import UIKit
import UserNotifications

private let methodsChannelName = "system_alarm/methods"
private let eventsChannelName = "system_alarm/events"
private let environmentChannelName = "system_alarm/environment"

public final class SystemAlarmPlugin: NSObject, FlutterPlugin {
  private var methodChannel: FlutterMethodChannel?
  private var eventChannel: FlutterEventChannel?
  private var environmentChannel: FlutterEventChannel?
  private let eventStream = AlarmEventStream()
  private let environmentStream = AlarmEnvironmentStream()
  // Safe default until Dart configures the host's Widget Extension state.
  private var widgetExtensionRegistered = false

  public static func register(with registrar: FlutterPluginRegistrar) {
    let instance = SystemAlarmPlugin()
    let methods = FlutterMethodChannel(
      name: methodsChannelName,
      binaryMessenger: registrar.messenger()
    )
    let events = FlutterEventChannel(
      name: eventsChannelName,
      binaryMessenger: registrar.messenger()
    )
    let environment = FlutterEventChannel(
      name: environmentChannelName,
      binaryMessenger: registrar.messenger()
    )

    instance.methodChannel = methods
    instance.eventChannel = events
    instance.environmentChannel = environment
    registrar.addMethodCallDelegate(instance, channel: methods)
    events.setStreamHandler(instance.eventStream)
    environment.setStreamHandler(instance.environmentStream)
    // 前台也需要呈现本库的通知，否则 App 打开时闹钟到点不会有任何反应。
    NotificationDeliveryBridge.install()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "configure":
      guard let options = call.arguments as? [String: Any],
            let iosOptions = options["ios"] as? [String: Any],
            let registered = iosOptions["widgetExtensionRegistered"] as? Bool else {
        result(argumentError("configure requires ios.widgetExtensionRegistered as a bool"))
        return
      }
      // Reassigning the same value is intentionally idempotent; later configure
      // calls replace the previous host declaration for subsequent operations.
      widgetExtensionRegistered = registered
      result(nil)
    case "capabilities":
      result(capabilitiesMap())
    case "authorizations":
      Task {
        let values = await authorizationMaps()
        DispatchQueue.main.async { result(values) }
      }
    case "requestAuthorization":
      guard let arguments = call.arguments as? [String: Any],
            let rawKind = arguments["kind"] as? String else {
        result(argumentError("requestAuthorization requires a string kind"))
        return
      }
      requestAuthorization(kind: rawKind, result: result)
    case "openSettings":
      guard let arguments = call.arguments as? [String: Any],
            let rawKind = arguments["kind"] as? String else {
        result(argumentError("openSettings requires a string kind"))
        return
      }
      openSettings(kind: rawKind, result: result)
    case "schedule":
      guard let arguments = call.arguments as? [String: Any],
            let request = arguments["request"] as? [String: Any] else {
        result(argumentError("schedule requires a request map"))
        return
      }
      let platformId = arguments["platformId"] as? String
      Task {
        do {
          let value = try await schedule(request: request, platformId: platformId)
          DispatchQueue.main.async { result(value) }
        } catch let error as SystemAlarmPluginError {
          DispatchQueue.main.async {
            result(FlutterError(code: error.code, message: error.message, details: error.details))
          }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(
              code: "PLATFORM_ERROR",
              message: error.localizedDescription,
              details: ["operation": "schedule"]
            ))
          }
        }
      }
    case "cancel":
      guard let arguments = call.arguments as? [String: Any],
            let id = arguments["id"] as? String else {
        result(argumentError("cancel requires a string id"))
        return
      }
      let platformId = arguments["platformId"] as? String
      Task {
        let cancelled = await cancel(id: id, platformId: platformId)
        DispatchQueue.main.async { result(cancelled) }
      }
    case "scheduled":
      Task {
        do {
          let alarms = try await scheduled()
          DispatchQueue.main.async { result(alarms) }
        } catch {
          DispatchQueue.main.async {
            result(FlutterError(
              code: "PLATFORM_ERROR",
              message: error.localizedDescription,
              details: ["operation": "scheduled"]
            ))
          }
        }
      }
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

// MARK: - Platform method dispatch

private extension SystemAlarmPlugin {
  func schedule(
    request rawRequest: [String: Any],
    platformId: String?
  ) async throws -> [String: Any] {
    guard let request = AlarmRequestValue(map: rawRequest) else {
      let snoozeRequested = rawRequest["snoozeMillis"].map { !($0 is NSNull) } ?? false
      return resultMap(
        id: rawRequest["id"] as? String ?? "",
        outcome: "notScheduled",
        reason: "invalidRequest",
        constraints: hostConfiguredConstraint(snoozeRequested: snoozeRequested)
      )
    }
    guard request.fireAt.timeIntervalSinceNow > 0 else {
      return resultMap(
        id: request.id,
        outcome: "notScheduled",
        reason: "inThePast",
        constraints: hostConfiguredConstraint(snoozeRequested: request.snoozeMillis != nil)
      )
    }

    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      guard hasAlarmKitUsageDescription else {
        throw SystemAlarmPluginError(
          code: "MISSING_USAGE_DESCRIPTION",
          message: "NSAlarmKitUsageDescription must be a non-empty host Info.plist value.",
          details: ["requiredKey": "NSAlarmKitUsageDescription"]
        )
      }
      return await AlarmKitBackend.schedule(
        request,
        platformId: platformId,
        widgetExtensionRegistered: widgetExtensionRegistered
      )
    }
    #endif

    return await NotificationBackend.schedule(
      request,
      widgetExtensionRegistered: widgetExtensionRegistered
    )
  }

  func cancel(id: String, platformId: String?) async -> Bool {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      let alarmID = platformId.flatMap(UUID.init(uuidString:))
        ?? StableAlarmUUID.make(for: id)
      return await AlarmKitBackend.cancel(logicalID: id, platformID: alarmID)
    }
    #endif
    return await NotificationBackend.cancel(logicalID: id, platformID: platformId)
  }

  func scheduled() async throws -> [[String: Any]] {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      return try AlarmKitBackend.scheduled()
    }
    #endif
    return await NotificationBackend.scheduled()
  }

  var hasAlarmKitUsageDescription: Bool {
    guard let value = Bundle.main.object(forInfoDictionaryKey: "NSAlarmKitUsageDescription") as? String else {
      return false
    }
    return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }

}

// MARK: - Capabilities and authorization

private extension SystemAlarmPlugin {
  func capabilitiesMap() -> [String: Any] {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      return [
        "scheduler": "system",
        "ringer": "system",
        "canSnooze": true,
        "canCustomSound": true,
        "canFullScreen": true,
        "canQuery": true,
        "canCancel": true,
        "canDetectFired": false,
        "maxScheduled": NSNull(),
        "maxSoundLengthMillis": NSNull(),
        "requiresWidgetExtension": true,
        "requiresHostEntitlement": false,
        "canDetectSilentSwitch": false,
        "canDetectAlarmVolume": false
      ]
    }
    #endif

    return [
      "scheduler": "system",
      "ringer": "notification",
      "canSnooze": false,
      "canCustomSound": true,
      "canFullScreen": false,
      "canQuery": true,
      "canCancel": true,
      "canDetectFired": false,
      "maxScheduled": 64,
      "maxSoundLengthMillis": 29_999,
      "requiresWidgetExtension": false,
      "requiresHostEntitlement": true,
      "canDetectSilentSwitch": false,
      "canDetectAlarmVolume": false
    ]
  }

  func authorizationMaps() async -> [[String: Any]] {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      return [AlarmKitBackend.authorizationMap()]
    }
    #endif
    return await NotificationBackend.authorizationMaps()
  }

  func hostConfiguredConstraint(snoozeRequested: Bool) -> [[String: Any]] {
    guard snoozeRequested else { return [] }
    return [[
      "kind": "hostConfigured",
      "detectable": true,
      "satisfied": widgetExtensionRegistered,
      "detail": NSNull()
    ]]
  }

  func requestAuthorization(kind: String, result: @escaping FlutterResult) {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *), kind == "alarmKit" {
      guard hasAlarmKitUsageDescription else {
        result(FlutterError(
          code: "MISSING_USAGE_DESCRIPTION",
          message: "NSAlarmKitUsageDescription must be a non-empty host Info.plist value.",
          details: ["requiredKey": "NSAlarmKitUsageDescription"]
        ))
        return
      }
      Task {
        let authorization = await AlarmKitBackend.requestAuthorization()
        DispatchQueue.main.async { result(authorization) }
      }
      return
    }
    #endif

    guard kind == "notifications" || kind == "timeSensitive" else {
      result(argumentError("Unsupported iOS authorization kind: \(kind)"))
      return
    }
    NotificationBackend.requestAuthorization(kind: kind) { authorization in
      result(authorization)
    }
  }

  func openSettings(kind: String, result: @escaping FlutterResult) {
    guard ["alarmKit", "notifications", "timeSensitive"].contains(kind) else {
      result(argumentError("Unsupported iOS authorization kind: \(kind)"))
      return
    }
    DispatchQueue.main.async {
      guard let url = URL(string: UIApplication.openSettingsURLString) else {
        result(FlutterError(code: "SETTINGS_UNAVAILABLE", message: "Settings URL is unavailable.", details: nil))
        return
      }
      UIApplication.shared.open(url, options: [:]) { opened in
        if opened {
          result(nil)
        } else {
          result(FlutterError(code: "SETTINGS_UNAVAILABLE", message: "Could not open application settings.", details: nil))
        }
      }
    }
  }
}

private func resultMap(
  id: String,
  outcome: String,
  reason: String? = nil,
  platformId: String? = nil,
  scheduledAt: Date? = nil,
  ringer: String = "system",
  exact: Bool = false,
  constraints: [[String: Any]] = []
) -> [String: Any] {
  [
    "id": id,
    "outcome": outcome,
    "scheduler": "system",
    "ringer": ringer,
    "scheduledAtEpochMillis": scheduledAt.map { Int64($0.timeIntervalSince1970 * 1000) } as Any? ?? NSNull(),
    "exact": exact,
    "reason": reason as Any? ?? NSNull(),
    "constraints": constraints,
    "platformId": platformId as Any? ?? NSNull()
  ]
}

private func argumentError(_ message: String) -> FlutterError {
  FlutterError(code: "INVALID_ARGUMENT", message: message, details: nil)
}

private struct SystemAlarmPluginError: Error {
  let code: String
  let message: String
  let details: [String: String]

  init(code: String, message: String, details: [String: String]) {
    self.code = code
    self.message = message
    self.details = details
  }
}

struct AlarmRequestValue {
  let id: String
  let fireAt: Date
  let title: String
  let body: String?
  let soundAsset: String?
  let snoozeMillis: Int64?
  let fullScreen: Bool
  let payload: [String: Any]

  init?(map: [String: Any]) {
    guard let id = map["id"] as? String, !id.isEmpty,
          let epochMillis = (map["fireAtEpochMillis"] as? NSNumber)?.int64Value,
          let title = map["title"] as? String,
          let fullScreen = map["fullScreen"] as? Bool,
          let payload = map["payload"] as? [String: Any] else {
      return nil
    }
    if let value = map["body"], !(value is NSNull), !(value is String) { return nil }
    if let value = map["soundAsset"], !(value is NSNull), !(value is String) { return nil }
    let body = map["body"] as? String
    let soundAsset = map["soundAsset"] as? String
    let snoozeMillis: Int64?
    if let rawSnooze = map["snoozeMillis"], !(rawSnooze is NSNull) {
      guard let number = rawSnooze as? NSNumber else { return nil }
      snoozeMillis = number.int64Value
    } else {
      snoozeMillis = nil
    }
    guard Self.isCodecValue(payload),
          snoozeMillis.map({ $0 > 0 }) ?? true else {
      return nil
    }

    self.id = id
    self.fireAt = Date(timeIntervalSince1970: Double(epochMillis) / 1000)
    self.title = title
    self.body = body
    self.soundAsset = soundAsset
    self.snoozeMillis = snoozeMillis
    self.fullScreen = fullScreen
    self.payload = payload
  }

  private static func isCodecValue(_ value: Any) -> Bool {
    if value is NSNull || value is String || value is NSNumber { return true }
    if let array = value as? [Any] { return array.allSatisfy(isCodecValue) }
    if let dictionary = value as? [String: Any] {
      return dictionary.values.allSatisfy(isCodecValue)
    }
    return false
  }
}
