import Foundation
import UserNotifications

/// 让库自己的通知在 App 位于前台时也能出现。
///
/// 背景：`UNUserNotificationCenter` 在 App 处于前台时**默认丢弃**通知，
/// 既不弹横幅、也不进通知中心。对闹钟类场景这是致命的——用户正开着 App，
/// 闹钟到点却什么都不发生。只有实现了 `willPresent` 才会呈现。
///
/// 插件不能直接抢占宿主的 delegate，所以这里做一层代理：
/// - 只对 `sa_` 前缀（本库的）请求返回呈现选项；
/// - 其余请求与全部回调原样转发给宿主原有的 delegate。
final class NotificationDeliveryBridge: NSObject, UNUserNotificationCenterDelegate {
  static let shared = NotificationDeliveryBridge()

  /// 宿主原来的 delegate。`UNUserNotificationCenter.delegate` 是 weak，
  /// 这里也必须是 weak，避免改变宿主的生命周期语义。
  private weak var hostDelegate: UNUserNotificationCenterDelegate?

  static func install() {
    let center = UNUserNotificationCenter.current()
    if center.delegate === shared { return }
    // 记录宿主（或其它插件）已设置的 delegate 并接管；重复调用保持幂等。
    if center.delegate !== shared {
      shared.hostDelegate = center.delegate
    }
    center.delegate = shared
  }

  private static func belongsToLibrary(_ request: UNNotificationRequest) -> Bool {
    request.identifier.hasPrefix("sa_")
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if NotificationDeliveryBridge.belongsToLibrary(notification.request) {
      // 前台也照常呈现：横幅 + 通知中心 + 声音。
      completionHandler([.banner, .list, .sound])
      return
    }
    if let host = hostDelegate,
       host.responds(
        to: #selector(
          UNUserNotificationCenterDelegate.userNotificationCenter(
            _:willPresent:withCompletionHandler:)
        )
       ) {
      host.userNotificationCenter?(
        center,
        willPresent: notification,
        withCompletionHandler: completionHandler
      )
      return
    }
    completionHandler([])
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    if NotificationDeliveryBridge.belongsToLibrary(response.notification.request) {
      // 本库的响铃通知没有自定义动作需要处理（snooze/stop 由库的其它通道负责）。
      completionHandler()
      return
    }
    if let host = hostDelegate,
       host.responds(
        to: #selector(
          UNUserNotificationCenterDelegate.userNotificationCenter(
            _:didReceive:withCompletionHandler:)
        )
       ) {
      host.userNotificationCenter?(
        center,
        didReceive: response,
        withCompletionHandler: completionHandler
      )
      return
    }
    completionHandler()
  }
}
