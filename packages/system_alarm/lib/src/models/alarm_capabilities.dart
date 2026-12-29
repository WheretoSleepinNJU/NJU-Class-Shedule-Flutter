/// 谁持有排程。
enum AlarmScheduler {
  /// 系统 daemon / 系统服务持有排程，App 不需要常驻。
  system,

  /// App 自己持有排程（需要进程或一次性前台服务）。
  app,
}

/// 谁负责响铃。
enum AlarmRinger {
  /// 系统响铃（可穿透静音 / 专注，取决于平台）。
  system,

  /// App 播放音频（需要一次性前台服务等）。
  app,

  /// 只是通知，是否出声取决于系统与用户设置。
  notification,
}

/// 某个平台后端的静态能力。
///
/// 只描述"这个后端能做什么"，不描述"用户现在是否授权"（见
/// [AlarmAuthorization]）或"当前设备条件是否满足"（见 [AlarmConstraintState]）。
class AlarmCapabilities {
  const AlarmCapabilities({
    required this.scheduler,
    required this.ringer,
    required this.canSnooze,
    required this.canCustomSound,
    required this.canFullScreen,
    required this.canQuery,
    required this.canCancel,
    required this.canDetectFired,
    this.maxScheduled,
    this.maxSoundLength,
    this.requiresWidgetExtension = false,
    this.requiresHostEntitlement = false,
    this.canDetectSilentSwitch = false,
    this.canDetectAlarmVolume = false,
  });

  final AlarmScheduler scheduler;
  final AlarmRinger ringer;

  /// 是否支持 snooze（次按钮 + 再次响铃）。
  final bool canSnooze;

  /// 是否支持自定义铃声。
  final bool canCustomSound;

  /// 是否支持全屏意图 / 锁屏唤醒界面。
  final bool canFullScreen;

  /// 能否枚举"当前已排程"的闹钟。
  final bool canQuery;

  /// 能否按 ID 取消。
  final bool canCancel;

  /// 能否可靠得知"响过"。false 表示只能推断或完全不可知。
  final bool canDetectFired;

  /// 平台已公布的排程上限；`null` 表示官方未公布或不可靠。
  final int? maxScheduled;

  /// 平台已公布的铃声时长上限；`null` 表示官方未公布。
  final Duration? maxSoundLength;

  /// 是否要求宿主注册 Widget Extension 才能使用 snooze（iOS AlarmKit）。
  final bool requiresWidgetExtension;

  /// 是否要求宿主持有额外 entitlement（如 iOS Time Sensitive Notifications）。
  final bool requiresHostEntitlement;

  /// 能否探测硬件静音开关状态。已知所有平台都是 false。
  final bool canDetectSilentSwitch;

  /// 能否探测闹铃音量是否可闻。
  final bool canDetectAlarmVolume;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AlarmCapabilities &&
          other.scheduler == scheduler &&
          other.ringer == ringer &&
          other.canSnooze == canSnooze &&
          other.canCustomSound == canCustomSound &&
          other.canFullScreen == canFullScreen &&
          other.canQuery == canQuery &&
          other.canCancel == canCancel &&
          other.canDetectFired == canDetectFired &&
          other.maxScheduled == maxScheduled &&
          other.maxSoundLength == maxSoundLength &&
          other.requiresWidgetExtension == requiresWidgetExtension &&
          other.requiresHostEntitlement == requiresHostEntitlement &&
          other.canDetectSilentSwitch == canDetectSilentSwitch &&
          other.canDetectAlarmVolume == canDetectAlarmVolume;

  @override
  int get hashCode => Object.hash(
        scheduler,
        ringer,
        canSnooze,
        canCustomSound,
        canFullScreen,
        canQuery,
        canCancel,
        canDetectFired,
        maxScheduled,
        maxSoundLength,
        requiresWidgetExtension,
        requiresHostEntitlement,
        canDetectSilentSwitch,
        canDetectAlarmVolume,
      );
}
