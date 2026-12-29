import '../models/alarm_capabilities.dart';
import '../models/alarm_constraint.dart';
import '../models/schedule_result.dart';

/// `copyWith` 的 sentinel：区分"不传"与"显式设为 null"。
const Object _unset = Object();

/// 库自己持久化的一条记录。
///
/// 一条记录同时承担三个职责，**不要拆成多个可选接口**：
/// 1. 逻辑 ID ↔ 平台身份的映射；
/// 2. 请求快照——`sync()` 判断"这条是否未变化"所需的全部字段；
/// 3. 上次结果快照——未变化项如实回报 `degraded` / `reason` / `constraints`，
///    而不是退化成 `scheduled`。
///
/// 平台身份形态各不相同：
/// - iOS AlarmKit：由逻辑 ID 稳定派生的 UUID 字符串
/// - iOS 15–25 通知：`UNNotificationRequest.identifier`（`sa_<逻辑 ID>`）
/// - OHOS：`publishReminder()` 返回的系统分配 `reminderId`（十进制字符串）
/// - Android：`setAlarmClock()` 不返回 ID，身份是 PendingIntent 的
///   `action` + `data` URI + `requestCode`，这里存 `data` URI 字符串
class StoredAlarm {
  const StoredAlarm({
    required this.id,
    required this.fireAt,
    required this.scheduler,
    required this.ringer,
    required this.exact,
    required this.storedAt,
    required this.title,
    required this.lastOutcome,
    this.platformId,
    this.body,
    this.soundAsset,
    this.snoozeMillis,
    this.fullScreen = false,
    this.payload = const <String, Object?>{},
    this.lastReason,
    this.lastScheduledAt,
    this.lastConstraints = const <AlarmConstraintState>[],
  });

  final String id;
  final DateTime fireAt;
  final AlarmScheduler scheduler;
  final AlarmRinger ringer;
  final bool exact;

  /// 平台侧身份；尚未排程成功时为 null。
  final String? platformId;

  final Map<String, Object?> payload;

  /// 写入时间，仅用于诊断与陈旧判断。
  final DateTime storedAt;

  // —— 请求快照 ——

  final String title;
  final String? body;

  /// `null` 表示系统默认铃声。
  final String? soundAsset;

  /// `null` 表示不提供 snooze。
  final int? snoozeMillis;

  final bool fullScreen;

  // —— 上次结果快照 ——

  /// 上次 `schedule()` 的实际达成。**不要**默认成 `scheduled`。
  final ScheduleOutcome lastOutcome;

  final AlarmDegradeReason? lastReason;

  /// 平台实际生效时刻；可能与 [fireAt] 不同。
  final DateTime? lastScheduledAt;

  /// 上次可判断的前提条件。
  final List<AlarmConstraintState> lastConstraints;

  /// 这条记录对应的闹钟是否真的存在。
  bool get exists =>
      lastOutcome == ScheduleOutcome.scheduled ||
      lastOutcome == ScheduleOutcome.degraded;

  StoredAlarm copyWith({
    DateTime? fireAt,
    AlarmScheduler? scheduler,
    AlarmRinger? ringer,
    bool? exact,
    Map<String, Object?>? payload,
    DateTime? storedAt,
    String? title,
    bool? fullScreen,
    ScheduleOutcome? lastOutcome,
    List<AlarmConstraintState>? lastConstraints,
    // 可空字段用 sentinel，才能显式清空（设为 null）。
    Object? platformId = _unset,
    Object? body = _unset,
    Object? soundAsset = _unset,
    Object? snoozeMillis = _unset,
    Object? lastReason = _unset,
    Object? lastScheduledAt = _unset,
  }) {
    return StoredAlarm(
      id: id,
      fireAt: fireAt ?? this.fireAt,
      scheduler: scheduler ?? this.scheduler,
      ringer: ringer ?? this.ringer,
      exact: exact ?? this.exact,
      platformId: identical(platformId, _unset)
          ? this.platformId
          : platformId as String?,
      payload: payload ?? this.payload,
      storedAt: storedAt ?? this.storedAt,
      title: title ?? this.title,
      body: identical(body, _unset) ? this.body : body as String?,
      soundAsset: identical(soundAsset, _unset)
          ? this.soundAsset
          : soundAsset as String?,
      snoozeMillis: identical(snoozeMillis, _unset)
          ? this.snoozeMillis
          : snoozeMillis as int?,
      fullScreen: fullScreen ?? this.fullScreen,
      lastOutcome: lastOutcome ?? this.lastOutcome,
      lastReason: identical(lastReason, _unset)
          ? this.lastReason
          : lastReason as AlarmDegradeReason?,
      lastScheduledAt: identical(lastScheduledAt, _unset)
          ? this.lastScheduledAt
          : lastScheduledAt as DateTime?,
      lastConstraints: lastConstraints ?? this.lastConstraints,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StoredAlarm &&
          other.id == id &&
          other.fireAt == fireAt &&
          other.scheduler == scheduler &&
          other.ringer == ringer &&
          other.exact == exact &&
          other.platformId == platformId &&
          _mapEquals(other.payload, payload) &&
          other.storedAt == storedAt &&
          other.title == title &&
          other.body == body &&
          other.soundAsset == soundAsset &&
          other.snoozeMillis == snoozeMillis &&
          other.fullScreen == fullScreen &&
          other.lastOutcome == lastOutcome &&
          other.lastReason == lastReason &&
          other.lastScheduledAt == lastScheduledAt &&
          _listEquals(other.lastConstraints, lastConstraints);

  @override
  int get hashCode => Object.hash(
        id,
        fireAt,
        scheduler,
        ringer,
        exact,
        platformId,
        _mapHash(payload),
        storedAt,
        title,
        body,
        soundAsset,
        snoozeMillis,
        fullScreen,
        lastOutcome,
        lastReason,
        lastScheduledAt,
        Object.hashAll(lastConstraints),
      );
}

/// 逻辑 ID ↔ 平台身份的持久化存储。
///
/// 由调用方注入，便于测试替身与自定义后端（sqflite 等）。
/// 实现必须保证：写入先于平台排程成功返回，且取消平台闹钟后再删除记录。
abstract class AlarmStore {
  const AlarmStore();

  Future<void> put(StoredAlarm record);

  Future<StoredAlarm?> get(String id);

  Future<Map<String, StoredAlarm>> readAll();

  Future<void> remove(String id);

  Future<void> clear();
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

bool _listEquals(List<Object?> a, List<Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
