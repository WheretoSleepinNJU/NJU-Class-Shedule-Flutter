import 'schedule_result.dart';

/// 一次 [SystemAlarm.sync] 的结果。
///
/// 单条失败不中止整批；每条的实际达成见 [results]。
class SyncReport {
  const SyncReport({
    required this.syncedAt,
    this.results = const <ScheduleResult>[],
    this.cancelled = const <String>[],
    this.orphaned = const <String>[],
    this.cancelFailed = const <String>[],
    this.scheduledCount = 0,
    this.capacity,
    this.coveredUntil,
  });

  final DateTime syncedAt;

  /// 与本次 desired 一一对应的结果。
  final List<ScheduleResult> results;

  /// 本次被取消的逻辑 ID（desired 中已不存在的旧闹钟）。
  final List<String> cancelled;

  /// 系统里有、desired 里没有、且已成功取消的逻辑 ID。
  final List<String> orphaned;

  /// 取消失败的逻辑 ID。不静默丢弃。
  final List<String> cancelFailed;

  /// 系统里当前存在的闹钟条数。
  final int scheduledCount;

  /// 平台已公布的排程上限；`null` 表示未公布。
  final int? capacity;

  /// 已排程闹钟中最晚的触发时刻；用于判断滚动窗口还能撑多久。
  final DateTime? coveredUntil;

  /// 结果中确实存在闹钟的条数。
  int get existingCount => results.where((r) => r.exists).length;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SyncReport &&
          other.syncedAt == syncedAt &&
          _listEquals(other.results, results) &&
          _listEquals(other.cancelled, cancelled) &&
          _listEquals(other.orphaned, orphaned) &&
          _listEquals(other.cancelFailed, cancelFailed) &&
          other.scheduledCount == scheduledCount &&
          other.capacity == capacity &&
          other.coveredUntil == coveredUntil;

  @override
  int get hashCode => Object.hash(
        syncedAt,
        Object.hashAll(results),
        Object.hashAll(cancelled),
        Object.hashAll(orphaned),
        Object.hashAll(cancelFailed),
        scheduledCount,
        capacity,
        coveredUntil,
      );
}

bool _listEquals(List<Object?> a, List<Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
