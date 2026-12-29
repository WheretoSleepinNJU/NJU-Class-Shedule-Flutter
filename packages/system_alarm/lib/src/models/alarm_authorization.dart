/// 需要用户或系统授权的能力种类。
enum AlarmAuthorizationKind {
  /// iOS 26+ AlarmKit 授权。
  alarmKit,

  /// Android `SCHEDULE_EXACT_ALARM` 特殊访问。
  exactAlarm,

  /// Android `USE_FULL_SCREEN_INTENT` 特殊访问。
  fullScreenIntent,

  /// 通知授权（iOS `UNUserNotificationCenter` / Android `POST_NOTIFICATIONS` /
  /// OHOS `notificationManager.requestEnableNotification`）。
  notifications,

  /// OHOS 代理提醒权益（AGC「开放能力管理」审批）。
  agentReminder,

  /// iOS Time Sensitive Notifications。
  timeSensitive,
}

/// 授权状态。
enum AlarmAuthorizationStatus {
  granted,
  denied,
  notDetermined,

  /// 运行时无法判断。OHOS 代理提醒权益属于此类：没有公开查询 API，
  /// 错误码 `1700002` 在"无权益 / 应用配额满 / 系统上限"之间无法区分。
  unknown,
}

/// 某一项授权的当前状态。
class AlarmAuthorization {
  const AlarmAuthorization({
    required this.kind,
    required this.status,
    this.canRequest = false,
    this.hasSettingsPage = false,
  });

  final AlarmAuthorizationKind kind;
  final AlarmAuthorizationStatus status;

  /// 能否在 App 内直接发起请求（否则只能跳系统设置）。
  final bool canRequest;

  /// 是否存在可跳转的系统设置页。
  final bool hasSettingsPage;

  bool get isGranted => status == AlarmAuthorizationStatus.granted;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AlarmAuthorization &&
          other.kind == kind &&
          other.status == status &&
          other.canRequest == canRequest &&
          other.hasSettingsPage == hasSettingsPage;

  @override
  int get hashCode => Object.hash(kind, status, canRequest, hasSettingsPage);
}
