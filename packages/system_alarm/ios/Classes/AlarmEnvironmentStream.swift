import Flutter
import Foundation
import UIKit
import UserNotifications
#if canImport(AlarmKit)
import AlarmKit
#endif

/// Bridges UIKit/UserNotifications callbacks into the Flutter event channel.
///
/// All mutable state is only touched from the main thread: Flutter invokes the
/// stream handler on the main thread, and every observer above hops to `.main`.
/// The unchecked conformance records that invariant for the SDK's `@Sendable`
/// closures instead of failing to compile against it.
final class AlarmEnvironmentStream: NSObject, FlutterStreamHandler, @unchecked Sendable {
  private var sink: FlutterEventSink?
  private var observers: [NSObjectProtocol] = []
  private var lastPermissionSnapshot: String?
  private var authorizationUpdatesTask: Task<Void, Never>?

  func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    sink = events
    observe(name: .NSSystemTimeZoneDidChange, kind: "timeZoneChanged")
    observe(name: UIApplication.significantTimeChangeNotification, kind: "timeChanged")
    checkPermissionSnapshot(emitChanges: false)
    startAlarmKitAuthorizationUpdates()
    observers.append(
      NotificationCenter.default.addObserver(
        forName: UIApplication.didBecomeActiveNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.checkPermissionSnapshot(emitChanges: true)
      }
    )
    return nil
  }

  func onCancel(withArguments arguments: Any?) -> FlutterError? {
    sink = nil
    authorizationUpdatesTask?.cancel()
    authorizationUpdatesTask = nil
    observers.forEach { NotificationCenter.default.removeObserver($0) }
    observers.removeAll()
    return nil
  }

  private func observe(name: Notification.Name, kind: String) {
    observers.append(
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
        self?.sink?(kind)
      }
    )
  }

  private func checkPermissionSnapshot(emitChanges: Bool) {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      let snapshot = "alarmKit:\(AlarmKitBackend.authorizationMap()["status"] as? String ?? "unknown")"
      updatePermissionSnapshot(snapshot, emitChanges: emitChanges)
      return
    }
    #endif
    UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
      let status: String
      switch settings.authorizationStatus {
      case .authorized, .provisional, .ephemeral: status = "granted"
      case .denied: status = "denied"
      case .notDetermined: status = "notDetermined"
      @unknown default: status = "unknown"
      }
      DispatchQueue.main.async {
        self?.updatePermissionSnapshot("notifications:\(status)", emitChanges: emitChanges)
      }
    }
  }

  private func startAlarmKitAuthorizationUpdates() {
    #if canImport(AlarmKit)
    if #available(iOS 26.0, *) {
      authorizationUpdatesTask?.cancel()
      authorizationUpdatesTask = Task { [weak self] in
        let manager = AlarmManager.shared
        for await state in manager.authorizationUpdates {
          guard !Task.isCancelled else { break }
          let value: String
          switch state {
          case .authorized: value = "granted"
          case .denied: value = "denied"
          case .notDetermined: value = "notDetermined"
          @unknown default: value = "unknown"
          }
          DispatchQueue.main.async {
            self?.updatePermissionSnapshot("alarmKit:\(value)", emitChanges: true)
          }
        }
      }
    }
    #endif
  }

  private func updatePermissionSnapshot(_ snapshot: String, emitChanges: Bool) {
    defer { lastPermissionSnapshot = snapshot }
    guard emitChanges, let previous = lastPermissionSnapshot, previous != snapshot else { return }
    let wasGranted = previous.hasSuffix(":granted")
    let isGranted = snapshot.hasSuffix(":granted")
    sink?(isGranted && !wasGranted ? "permissionGranted" : "permissionRevokedSuspected")
  }
}
