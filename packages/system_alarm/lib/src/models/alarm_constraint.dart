/// "响不响得起来"的前提条件，与"谁负责响"（[AlarmRinger]）正交。
enum AlarmConstraintKind {
  /// 硬件静音开关（iOS 不可探测）。
  silentSwitch,

  /// 勿扰 / 专注模式。
  dnd,

  /// 闹铃音量。
  alarmVolume,

  /// 通知渠道被用户静音。
  channelMuted,

  /// 电池优化 / 后台冻结 / force-stop。
  batteryRestricted,

  /// 宿主是否已完成本后端要求的集成（如 iOS 在 Widget Extension 注册
  /// Alarm `ActivityConfiguration`）。
  ///
  /// 与 [AlarmCapabilities.requiresWidgetExtension] /
  /// [AlarmCapabilities.requiresHostEntitlement] 分工：那两个是**静态能力**
  /// （这个后端是否需要宿主配合），本项是**当前是否已满足**。
  hostConfigured,

  /// 已排程闹钟是否跟随设备时区。库只接受绝对时刻，因此恒为 false。
  timeZoneFollow,
}

/// 某一项前提条件的当前状态。
///
/// 库只给结构化事实，不产出面向用户的文案；措辞由调用方决定。
class AlarmConstraintState {
  const AlarmConstraintState({
    required this.kind,
    required this.detectable,
    this.satisfied,
    this.detail,
  });

  final AlarmConstraintKind kind;

  /// 能否在运行时判断"当前是否满足"。
  final bool detectable;

  /// `detectable == false` 时必须为 null。
  final bool? satisfied;

  /// 原始诊断信息，不含面向用户的措辞。
  final String? detail;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AlarmConstraintState &&
          other.kind == kind &&
          other.detectable == detectable &&
          other.satisfied == satisfied &&
          other.detail == detail;

  @override
  int get hashCode => Object.hash(kind, detectable, satisfied, detail);
}
