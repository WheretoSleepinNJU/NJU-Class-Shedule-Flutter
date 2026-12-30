import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wheretosleepinnju/Utils/WeekUtil.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String monday({int offset = 0}) {
    final today = DateTime.now();
    return DateTime(today.year, today.month, today.day)
        .subtract(Duration(days: today.weekday - 1 - offset * 7))
        .toIso8601String()
        .split('T')
        .first;
  }

  for (final old in [-2, 0, 6, 25]) {
    test('migration advances $old across Monday and bounds the view', () async {
      SharedPreferences.setMockInitialValues({
        'lastWeekMonday': monday(offset: -1),
        'weekIndex': old,
        'tmpWeekIndex': 8,
      });
      await WeekUtil.checkWeek(resetDisplayedWeek: true);
      final calendar = await WeekUtil.read();
      expect(calendar.actual, old + 1);
      expect(calendar.displayed, (old + 1).clamp(1, 25));
      expect(calendar.start.weekday, 1);
      await WeekUtil.browse(12);
      await WeekUtil.checkWeek();
      expect((await WeekUtil.read()).displayed, 12);
      expect(
        (await WeekUtil.read(now: DateTime.parse(monday(offset: 1)))).displayed,
        (old + 2).clamp(1, 25),
      );
      await WeekUtil.checkWeek(resetDisplayedWeek: true);
      expect((await WeekUtil.read()).displayed, calendar.displayed);
    });
  }
  test('broken legacy date preserves calibrated week', () async {
    SharedPreferences.setMockInitialValues({
      'lastWeekMonday': 'invalid',
      'weekIndex': 9,
    });
    await WeekUtil.checkWeek(resetDisplayedWeek: true);
    expect((await WeekUtil.read()).actual, 9);
  });
}
