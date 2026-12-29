import 'alarm_capabilities.dart';

/// 系统里当前存在的一条闹钟。
///
/// 这是"当前状态"，不是历史：一次性闹钟响铃 / 被停止后可能从系统侧消失，
/// 因此不能用它证明"曾经排过"或"响过"。
class ScheduledAlarm {
  const ScheduledAlarm({
    required this.id,
    required this.fireAt,
    required this.scheduler,
    required this.ringer,
    this.exact = false,
    this.systemVerified = false,
    this.payload = const <String, Object?>{},
    this.platformId,
  });

  final String id;
  final DateTime fireAt;
  final AlarmScheduler scheduler;
  final AlarmRinger ringer;
  final bool exact;

  /// 这条记录是否来自系统侧枚举。
  ///
  /// `false` 表示平台无法枚举（[AlarmCapabilities.canQuery] == false），
  /// 记录由 [AlarmStore] 重建——即"我们相信它存在"，而不是"系统确认它存在"。
  final bool systemVerified;

  /// 排程时传入的 [AlarmRequest.payload]，原样回传。
  final Map<String, Object?> payload;

  /// 平台侧身份，仅用于诊断。
  final String? platformId;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScheduledAlarm &&
          other.id == id &&
          other.fireAt == fireAt &&
          other.scheduler == scheduler &&
          other.ringer == ringer &&
          other.exact == exact &&
          other.systemVerified == systemVerified &&
          _mapEquals(other.payload, payload) &&
          other.platformId == platformId;

  @override
  int get hashCode => Object.hash(id, fireAt, scheduler, ringer, exact,
      systemVerified, _mapHash(payload), platformId);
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
