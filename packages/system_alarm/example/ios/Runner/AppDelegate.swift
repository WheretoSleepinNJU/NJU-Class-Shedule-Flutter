import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)
    requestProvisionalNotificationsIfRequested()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  /// 验证台专用：`SIMCTL_CHILD_MVP_PROVISIONAL=1` 下用 provisional 授权，
  /// 这样无需点击系统弹窗也能验证通知能否真正被系统保留并投递。
  /// provisional 是"安静通知"（不进横幅、直接进通知中心），只影响验证台，
  /// 库本身仍走正式授权流程。
  private func requestProvisionalNotificationsIfRequested() {
    guard ProcessInfo.processInfo.environment["MVP_PROVISIONAL"] == "1" else { return }
    UNUserNotificationCenter.current().requestAuthorization(
      options: [.provisional, .alert, .sound, .badge]
    ) { _, error in
      if let error {
        NSLog("[MVP] provisional authorization failed: \(error.localizedDescription)")
      } else {
        NSLog("[MVP] provisional authorization requested")
      }
    }
  }
}
