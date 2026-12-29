/// 事件种类。
enum AlarmEventKind {
  scheduled,
  cancelled,

  /// 正在响铃。
  alerting,

  /// 用户停止。
  stopped,

  /// 用户 snooze。
  snoozed,

  /// 触发过。**注意**：[AlarmEventReliability.confirmed] 在多数平台拿不到。
  fired,

  /// 从系统侧消失（可能是响过、过期或被系统清理）。
  removed,

  error,
}

/// 事件可靠程度。
enum AlarmEventReliability {
  /// 系统明确回报。
  confirmed,

  /// 由状态变化推断（例如 iOS AlarmKit 一次性闹钟从 `alarms` 中消失）。
  inferred,

  /// 尽力而为（例如 `stopIntent` 可能不被调用）。
  bestEffort,
}

/// 来自平台侧的事件。
///
/// **没收到事件 ≠ 没响。** 调用方不应把事件流当作业务账本。
class AlarmEvent {
  const AlarmEvent({
    required this.id,
    required this.kind,
    required this.reliability,
    required this.at,
    this.payload = const <String, Object?>{},
    this.message,
  });

  final String id;
  final AlarmEventKind kind;
  final AlarmEventReliability reliability;
  final DateTime at;

  /// 排程时传入的 [AlarmRequest.payload]，原样回传。
  final Map<String, Object?> payload;

  /// 平台原始信息（错误文本等），不含面向用户的措辞。
  final String? message;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AlarmEvent &&
          other.id == id &&
          other.kind == kind &&
          other.reliability == reliability &&
          other.at == at &&
          _mapEquals(other.payload, payload) &&
          other.message == message;

  @override
  int get hashCode =>
      Object.hash(id, kind, reliability, at, _mapHash(payload), message);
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
