import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:system_alarm/system_alarm.dart';

import '../../Models/CourseModel.dart';
import '../../Models/CourseTableModel.dart';
import 'morning_plan.dart';

/// Sole owner of the plugin's desired set. An absent preference means off.
/// Zero is a durable cancellation request until the whole set is gone.
class MorningAlarms extends ChangeNotifier {
  static final instance = MorningAlarms._();
  MorningAlarms._();

  static bool get supported =>
      !kIsWeb &&
      (Platform.isAndroid ||
          Platform.isIOS ||
          Platform.operatingSystem == 'ohos');
  static const _key = 'morningAlarm.leadMinutes';
  final _alarm = SystemAlarm(
    store: SharedPreferencesAlarmStore(),
    options: const SystemAlarmOptions(
      android: AndroidAlarmOptions(requireExact: true),
      ohos: OhosAlarmOptions(ringDurationSeconds: 60),
    ),
  );
  Future<void> _queue = Future.value();

  int? lead;
  bool notificationOnly = false;
  bool canQuery = false;
  List<AlarmRequest> upcoming = const [];
  DateTime? plannedThrough;
  String? error;
  bool get enabled => lead != null && lead! > 0;

  Future<void> refresh() => _enqueue();
  Future<void> save(int minutes) => _enqueue(change: minutes);
  Future<void> inspect() => _enqueue(inspect: true);

  // Serialize preference writes and native diffs, including resume during
  // authorization. A failed operation must not poison subsequent requests.
  Future<void> _enqueue({int? change, bool inspect = false}) {
    if (!supported) return Future.value();
    return _queue = _queue.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        lead = prefs.getInt(_key);
        final minutes = change ?? lead;
        if (minutes == null && !inspect) return;
        error = null;
        upcoming = const [];
        plannedThrough = null;
        if (minutes != 0) {
          final caps = await _alarm.capabilities();
          notificationOnly = caps.ringer == AlarmRinger.notification;
          canQuery = caps.canQuery;
        }
        if (minutes == null) return;
        final now = DateTime.now();
        final requests =
            minutes == 0
                ? <AlarmRequest>[]
                : await _readPlan(prefs, minutes, now);
        if (minutes != 0 && (requests.isNotEmpty || change != null)) {
          await _authorize(interactive: change != null);
        }
        if (change != null) {
          if (!await prefs.setInt(_key, change)) throw StateError('无法保存闹钟设置');
          lead = change;
        }
        final report = await _alarm.sync(requests);
        if (report.cancelFailed.isNotEmpty) {
          throw StateError('有 ${report.cancelFailed.length} 个旧闹钟未成功取消，可能仍会响铃');
        }
        for (final result in report.results) {
          if (result.outcome == ScheduleOutcome.scheduled) continue;
          if (notificationOnly &&
              result.exists &&
              result.reason == AlarmDegradeReason.notificationOnly) {
            continue;
          }
          final reason = switch (result.reason) {
            AlarmDegradeReason.authorizationDenied => '系统授权不足',
            AlarmDegradeReason.capacityReached => '已达系统闹钟上限',
            AlarmDegradeReason.capacityOrEntitlementUnknown => '代理提醒未获授权或配额已满',
            AlarmDegradeReason.inThePast => '起床时间已过',
            _ => '系统未接受该提醒',
          };
          throw StateError(
            '${result.id.substring("morning-".length)}：$reason，请检查后重新保存',
          );
        }
        if (minutes == 0) {
          if (!await prefs.remove(_key)) throw StateError('无法保存关闭状态');
          lead = null;
        }
        if (minutes > 0) {
          plannedThrough = DateTime(
            now.year,
            now.month,
            now.day + planningDays - 1,
          );
        }
        upcoming = requests;
      } catch (e, stack) {
        debugPrint('MorningAlarms: $e\n$stack');
        error = switch (e) {
          StateError() => e.message,
          FormatException() => '课表格式错误：${e.message}',
          _ => '无法同步早课闹钟，请检查课表与系统权限（${e.runtimeType}）',
        };
      } finally {
        notifyListeners();
      }
    });
  }

  Future<List<AlarmRequest>> _readPlan(
    SharedPreferences prefs,
    int minutes,
    DateTime now,
  ) async {
    final id = prefs.getInt('tableId');
    final monday = prefs.getString('lastWeekMonday');
    final week = prefs.getInt('weekIndex');
    if (id == null || monday == null || week == null) {
      throw StateError('请先选择课表并设置当前教学周');
    }
    final table = await CourseTableProvider().getCourseTable(id);
    if (table == null) throw StateError('当前课表不存在，请重新选择');
    final rows = await CourseProvider().getAllCourses(id);
    return morningPlan(
      now: now,
      monday: DateTime.parse(monday),
      anchorWeek: week,
      lead: minutes,
      tableData: table.data,
      courses: rows.map((row) => Course.fromMap(row)),
    );
  }

  Future<void> _authorize({required bool interactive}) async {
    final permissions = await _alarm.authorizations();
    for (var permission in permissions) {
      final label = switch (permission.kind) {
        AlarmAuthorizationKind.alarmKit => '闹钟',
        AlarmAuthorizationKind.exactAlarm => '闹钟和提醒（精确闹钟）',
        AlarmAuthorizationKind.notifications => '通知',
        _ => null,
      };
      if (label == null || permission.isGranted) continue;
      if (interactive) {
        if (permission.canRequest) {
          permission = await _alarm.requestAuthorization(permission.kind);
        } else if (permission.hasSettingsPage) {
          await _alarm.openSettings(permission.kind);
        }
      }
      if (!permission.isGranted) {
        throw StateError('请在系统设置中允许「$label」，返回后再点保存');
      }
    }
  }
}
