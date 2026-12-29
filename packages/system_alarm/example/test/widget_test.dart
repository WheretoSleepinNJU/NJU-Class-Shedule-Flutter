// MVP 页面只做展示，能在这里测的是"返回值没被丢字段"。
// 平台调用与响铃必须真机 / 模拟器跑 example app 观察。
import 'package:flutter_test/flutter_test.dart';
import 'package:system_alarm/system_alarm.dart';
import 'package:system_alarm_example/main.dart';

void main() {
  test('dumpRequest keeps the absolute time and payload', () {
    final fireAt = DateTime.utc(2026, 12, 8, 12, 34, 56, 789);
    final dump = dumpRequest(
      AlarmRequest(
        id: 'mvp-1',
        fireAt: fireAt,
        title: 't',
        body: 'b',
        sound: const AlarmSound.systemDefault(),
        snooze: const Duration(minutes: 1),
        fullScreen: true,
        payload: const <String, Object?>{'counter': 3},
      ),
    );

    expect(dump['id'], 'mvp-1');
    expect(dump['fireAtEpochMillis'], fireAt.millisecondsSinceEpoch);
    expect(dump['payload'], <String, Object?>{'counter': 3});
    expect(dump['snoozeMillis'], 60000);
  });

  test('dumpResult exposes outcome, reason and constraints', () {
    final dump = dumpResult(
      ScheduleResult(
        id: 'mvp-1',
        outcome: ScheduleOutcome.degraded,
        scheduler: AlarmScheduler.system,
        ringer: AlarmRinger.notification,
        scheduledAt: DateTime.utc(2026, 12, 8),
        exact: false,
        reason: AlarmDegradeReason.inexactFallback,
        constraints: const <AlarmConstraintState>[
          AlarmConstraintState(
            kind: AlarmConstraintKind.dnd,
            detectable: false,
            satisfied: null,
            detail: 'not observable',
          ),
        ],
        platformId: '42',
      ),
    );

    expect(dump['outcome'], 'degraded');
    expect(dump['reason'], 'inexactFallback');
    expect(dump['exact'], isFalse);
    expect(dump['platformId'], '42');
    expect((dump['constraints']! as List<Object?>).length, 1);
  });
}
