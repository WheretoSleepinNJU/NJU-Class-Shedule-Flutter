/// 铃声来源。
class AlarmSound {
  /// 使用系统默认闹铃 / 通知音。
  const AlarmSound.systemDefault() : assetName = null;

  /// 使用宿主打包的音频资源。打包位置与格式限制见 `doc/host-integration.md`。
  const AlarmSound.asset(String name) : assetName = name;

  /// 资源名；`null` 表示系统默认。
  final String? assetName;

  bool get isSystemDefault => assetName == null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || other is AlarmSound && other.assetName == assetName;

  @override
  int get hashCode => assetName.hashCode;
}

/// 一条期望的闹钟。
///
/// 库是领域无关的：不理解 [payload] 的内容，只负责原样回传。
class AlarmRequest {
  const AlarmRequest({
    required this.id,
    required this.fireAt,
    required this.title,
    this.body,
    this.sound,
    this.snooze,
    this.fullScreen = false,
    this.payload = const <String, Object?>{},
  });

  /// 调用方给出的稳定逻辑 ID。建议可复现（例如业务键的哈希），
  /// 以便重装或本地数据重置后仍能对上系统里已有的闹钟。
  final String id;

  /// 绝对时刻。库不做时区语义：设备时区变化**不会**移动已排程闹钟，
  /// 调用方需要自行重算并重新 [SystemAlarm.sync]。
  final DateTime fireAt;

  final String title;
  final String? body;

  /// `null` 表示使用平台默认。
  final AlarmSound? sound;

  /// `null` 表示不提供 snooze。
  final Duration? snooze;

  /// Android 全屏意图（锁屏 / 熄屏时弹出响铃界面）。
  final bool fullScreen;

  /// 库不解释、不修改，原样在 [ScheduledAlarm] 与 [AlarmEvent] 中回传。
  final Map<String, Object?> payload;

  int get fireAtEpochMillis => fireAt.millisecondsSinceEpoch;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AlarmRequest &&
          other.id == id &&
          other.fireAt == fireAt &&
          other.title == title &&
          other.body == body &&
          other.sound == sound &&
          other.snooze == snooze &&
          other.fullScreen == fullScreen &&
          _mapEquals(other.payload, payload);

  @override
  int get hashCode => Object.hash(
        id,
        fireAt,
        title,
        body,
        sound,
        snooze,
        fullScreen,
        _mapHash(payload),
      );
}

bool _mapEquals(Map<String, Object?> a, Map<String, Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (final entry in a.entries) {
    if (!b.containsKey(entry.key) || b[entry.key] != entry.value) return false;
  }
  return true;
}

int _mapHash(Map<String, Object?> map) {
  var hash = 0;
  for (final entry in map.entries) {
    hash ^= Object.hash(entry.key, entry.value);
  }
  return hash;
}
