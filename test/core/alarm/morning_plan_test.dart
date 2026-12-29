import 'package:flutter_test/flutter_test.dart';
import 'package:wheretosleepinnju/Models/CourseModel.dart';
import 'package:wheretosleepinnju/core/alarm/morning_plan.dart';

void main() {
  test('按周次、作息和当天首课规划，已错过的早八不改响早十', () {
    Course meeting(int day, int period, String weeks) =>
        Course(1, '课程', weeks, day, period, 0, 0);
    final plan = morningPlan(
      now: DateTime(2026, 12, 28, 7, 10),
      monday: DateTime(2026, 12, 21),
      anchorWeek: 15,
      lead: 60,
      tableData:
          '{"class_time_list":[{"start":"08:00"},{"start":"10:15"},{"start":"12:00"}]}',
      courses: [
        meeting(1, 2, '[16,17,18]'),
        meeting(1, 1, '[16]'),
        meeting(2, 3, '[16]'),
        meeting(6, 2, '[16]'),
        meeting(6, 1, '[16]'),
        meeting(7, 2, '[17]'),
        meeting(0, 0, '[]'),
      ],
    );
    expect(plan.map((r) => r.fireAt), [
      DateTime(2027, 1, 2, 7),
      DateTime(2027, 1, 4, 9, 15),
      DateTime(2027, 1, 10, 9, 15),
    ]);
  });
}
