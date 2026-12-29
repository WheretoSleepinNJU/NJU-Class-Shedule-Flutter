import 'dart:convert';

import 'package:system_alarm/system_alarm.dart';

import '../../Models/CourseModel.dart';
import '../../Resources/Constant.dart';

const planningDays = 14;
const leadOptions = [15, 30, 45, 60, 75, 90, 120];

/// The week anchor matches the visible timetable, including manual corrections.
/// Use calendar dates for teaching days and local instants only for ringing.
List<AlarmRequest> morningPlan({
  required DateTime now,
  required DateTime monday,
  required int anchorWeek,
  required int lead,
  required String? tableData,
  required Iterable<Course> courses,
}) {
  if (!leadOptions.contains(lead) || monday.weekday != DateTime.monday) {
    throw const FormatException('请检查提前时间和教学周起始日期');
  }
  final metadata =
      tableData == null || tableData.isEmpty
          ? <String, dynamic>{}
          : jsonDecode(tableData) as Map<String, dynamic>;
  // A table without a custom timetable uses the app's standard periods.
  final periods =
      metadata.containsKey('class_time_list')
          ? metadata['class_time_list'] as List
          : Constant.CLASS_TIME_LIST;
  final first = <DateTime, DateTime>{};
  final today = DateTime.utc(now.year, now.month, now.day);
  final anchor = DateTime.utc(monday.year, monday.month, monday.day);
  final end = today.add(const Duration(days: planningDays));
  for (final course in courses) {
    final day = course.weekTime;
    if (day == 0) continue; // 未排时间的课程
    final weeks = jsonDecode(course.weeks!) as List;
    if (weeks.isEmpty) continue;
    final period = course.startTime;
    if (day == null ||
        day < 1 ||
        day > 7 ||
        period == null ||
        period < 1 ||
        period > periods.length) {
      throw FormatException('请检查「${course.name}」的星期和节次');
    }
    final time = periods[period - 1]['start'] as String;
    if (!RegExp(r'^([01]?\d|2[0-3]):[0-5]\d$').hasMatch(time)) {
      throw FormatException('第 $period 节开始时间无效');
    }
    final parts = time.split(':').map(int.parse).toList();
    final hour = parts.first;
    if (hour >= 12) continue;
    for (final value in weeks) {
      final week = int.parse(value.toString());
      if (week <= 0) throw FormatException('「${course.name}」的周次无效');
      final offset = (week - anchorWeek) * 7 + day - 1;
      final date = anchor.add(Duration(days: offset));
      if (date.isBefore(today) || !date.isBefore(end)) continue;
      final start = DateTime(date.year, date.month, date.day, hour, parts.last);
      if (start.hour != hour || start.minute != parts.last) {
        throw FormatException('本地时间 $time 不存在');
      }
      if (!first.containsKey(date) || start.isBefore(first[date]!)) {
        first[date] = start;
      }
    }
  }

  // Pick the first class BEFORE filtering past wakes. Never ring twice today.
  final requests = <AlarmRequest>[];
  for (final date in first.keys.toList()..sort()) {
    final start = first[date]!;
    final wake = start.subtract(Duration(minutes: lead));
    if (!wake.isAfter(now)) continue;
    requests.add(
      AlarmRequest(
        id: 'morning-${date.toIso8601String().split('T').first}',
        fireAt: wake,
        title: '早课起床',
        body: '今天第一节课 ${start.toString().substring(11, 16)} 开始',
      ),
    );
  }
  return requests;
}
