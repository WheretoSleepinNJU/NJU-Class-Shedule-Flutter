import 'dart:convert';
import '../../../Resources/Config.dart';
import '../../../Models/CourseModel.dart';

/// Select from the source timetable, before UI overlap groups mix active and
/// hidden courses. Empty weeks mean no scheduled occurrence.
List<Course> selectWidgetCourses(List<Course> courses, int week, {int? day}) {
  if (week < 1 || week > Config.MAX_WEEKS) return [];
  final selected = courses.where((course) {
    final weekday = course.weekTime ?? 0;
    if (weekday < 1 || weekday > 7 || (day != null && weekday != day)) {
      return false;
    }
    final weeks = jsonDecode(course.weeks ?? '[]') as List;
    return weeks.contains(week);
  }).toList();
  selected.sort((a, b) => (a.startTime ?? 0).compareTo(b.startTime ?? 0));
  return selected;
}
