/// OHOS 侧行为选项。
class OhosAlarmOptions {
  const OhosAlarmOptions({this.ringDurationSeconds = 0, this.customRingUri});

  /// 响铃时长（秒）。官方范围 0–1800。
  ///
  /// `0` 表示跟随系统通知铃声；`> 0` 表示响铃指定时长。
  /// **未验证**：静音模式下的实际发声行为、渠道设置影响都需真机确认。
  final int ringDurationSeconds;

  /// 自定义铃声的 rawfile URI；`null` 表示使用系统默认。
  ///
  /// `resource://RAWFILE/<file>` 是社区常用写法，**未经一手来源确认**，
  /// 需按目标 SDK / 真机验证。
  final String? customRingUri;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is OhosAlarmOptions &&
          other.ringDurationSeconds == ringDurationSeconds &&
          other.customRingUri == customRingUri;

  @override
  int get hashCode => Object.hash(ringDurationSeconds, customRingUri);
}

/// iOS 侧宿主集成选项。
class IosAlarmOptions {
  const IosAlarmOptions({this.widgetExtensionRegistered = false});

  /// 宿主是否已在 Widget Extension 中注册
  /// `ActivityConfiguration(for: AlarmAttributes<SystemAlarmMetadata>.self)`。
  ///
  /// 库无法探测这一点。未注册时，snooze / countdown 闹钟可能被系统提前 dismiss，
  /// 库会把结果标记为 `degraded(hostNotConfigured)`。
  final bool widgetExtensionRegistered;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is IosAlarmOptions &&
          other.widgetExtensionRegistered == widgetExtensionRegistered;

  @override
  int get hashCode => widgetExtensionRegistered.hashCode;
}

/// Android 侧行为选项。
class AndroidAlarmOptions {
  const AndroidAlarmOptions({
    this.showAsSystemNextAlarm = true,
    this.requireExact = false,
  });

  /// 是否使用 `setAlarmClock()`（系统会把它当作"下一闹钟"，通常在状态栏显示）。
  ///
  /// `false` 时退而使用 `setExactAndAllowWhileIdle()`：仍然可在 Doze 下投递，
  /// 但受每应用 idle 间隔限流，且不显示为系统下一闹钟。
  final bool showAsSystemNextAlarm;

  /// Reject missing exact access even during native boot recovery.
  final bool requireExact;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AndroidAlarmOptions &&
          other.showAsSystemNextAlarm == showAsSystemNextAlarm &&
          other.requireExact == requireExact;

  @override
  int get hashCode => Object.hash(showAsSystemNextAlarm, requireExact);
}

/// 传给 [SystemAlarm] 的平台行为选项。
///
/// 通过 `AlarmPlatform.configure` 下发给原生后端，**不要求宿主改 Info.plist /
/// manifest**。
class SystemAlarmOptions {
  const SystemAlarmOptions({
    this.ios = const IosAlarmOptions(),
    this.android = const AndroidAlarmOptions(),
    this.ohos = const OhosAlarmOptions(),
  });

  final IosAlarmOptions ios;
  final AndroidAlarmOptions android;
  final OhosAlarmOptions ohos;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SystemAlarmOptions &&
          other.ios == ios &&
          other.android == android &&
          other.ohos == ohos;

  @override
  int get hashCode => Object.hash(ios, android, ohos);
}
