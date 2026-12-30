import 'dart:convert';
import 'dart:io';
import 'WeekUtil.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:wheretosleepinnju/Utils/ColorUtil.dart';
import '../core/widget_data/utils/widget_refresh_helper.dart';
import '../Models/CourseModel.dart';
import '../Models/CourseTableModel.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/widget_data/services/course_selector.dart';

class WidgetHelper {
  static const MethodChannel _channel = MethodChannel(
    'wheretosleepinnju/widget',
  );

  static Future<void> refreshWidget(int tableId) async {
    try {
      if (WidgetRefreshHelper.isSupportedPlatform) {
        await WidgetRefreshHelper.manualRefresh();
        return;
      }
      if (Platform.operatingSystem != 'ohos') return;
      CourseTableProvider tableProvider = CourseTableProvider();
      List<Map> classTimeList = await tableProvider.getClassTimeList(tableId);

      CourseProvider courseProvider = CourseProvider();
      List rawList = await courseProvider.getAllCourses(tableId);
      List<Course> allCourses = rawList.map((e) => Course.fromMap(e)).toList();

      final now = DateTime.now();
      final prefs = await SharedPreferences.getInstance();
      final currentWeek =
          (await WeekUtil.read(tableId: tableId, now: now)).actual;
      final todayWeekday = now.weekday;
      final todayCourses = selectWidgetCourses(
        allCourses,
        currentWeek,
        day: todayWeekday,
      );

      String dateStr = _getWeekdayStr(todayWeekday);

      List colorPool = await ColorPool.getColorPool();

      final table = await tableProvider.getCourseTable(tableId);
      if (prefs.getInt('tableId') != tableId) return;
      await _updateHarmonyWidget(
        todayCourses,
        dateStr,
        classTimeList,
        colorPool,
        extra: {
          'scheduleName': table?.name ?? '',
          'week': currentWeek,
          'dateKey': _dateKey(now),
          'tomorrowPreviewHour':
              prefs.getInt('widgetTomorrowPreviewHour') ?? 21,
          'days': buildHarmonyDays(
            allCourses,
            now,
            currentWeek,
            classTimeList,
            colorPool,
          ),
        },
      );
    } catch (e) {
      debugPrint("Flutter: Error refreshing widget: $e");
    }
  }

  static Future<void> _updateHarmonyWidget(
    List<Course> courses,
    String dateStr,
    List<Map> classTimeList,
    List colorPool, {
    Map<String, dynamic> extra = const {},
  }) async {
    try {
      debugPrint(
        "Flutter[Harmony]: Preparing data for ${courses.length} courses...",
      );

      final widgetData = buildHarmonyWidgetData(
        courses,
        dateStr,
        classTimeList,
        colorPool,
      );

      await _channel.invokeMethod(
        'updateWidget',
        jsonEncode({...widgetData, ...extra}),
      );
      debugPrint("Flutter[Harmony]: Widget update sent! Weekday: $dateStr");
    } catch (e) {
      debugPrint("Flutter[Harmony]: Failed to send widget data: $e");
    }
  }

  static Map<String, dynamic> buildHarmonyWidgetData(
    List<Course> courses,
    String dateStr,
    List<Map> classTimeList,
    List colorPool,
  ) {
    final List<Map<String, dynamic>> courseListJson =
        courses.map((course) {
          String startStr = _convertNodeToTime(
            course.startTime!,
            classTimeList,
          );
          String endStr = _convertNodeToTime(
            course.startTime! + course.timeCount!,
            classTimeList,
            isEnd: true,
          );

          String? calculatedColor = course.getColor(colorPool);

          // 再进行格式化 (处理 Hex 格式)
          String fixedColor = _fixColorHex(calculatedColor);

          return {
            "name": course.name ?? "未知课程",
            "classroom": course.classroom ?? "",
            "color": fixedColor,
            "startTimeStr": startStr,
            "endTimeStr": endStr,
            "startNode": course.startTime,
            "step": (course.timeCount ?? 0) + 1,
          };
        }).toList();

    return {"date": dateStr, "courses": courseListJson};
  }

  static String _dateKey(DateTime day) =>
      '${day.year}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  static List<Map<String, dynamic>> buildHarmonyDays(
    List<Course> allCourses,
    DateTime now,
    int currentWeek,
    List<Map> times,
    List colors,
  ) => List.generate(8, (offset) {
    final day = DateTime(now.year, now.month, now.day + offset);
    final week = currentWeek + (now.weekday - 1 + offset) ~/ 7;
    final courses = selectWidgetCourses(allCourses, week, day: day.weekday);
    return {
      ...buildHarmonyWidgetData(
        courses,
        _getWeekdayStr(day.weekday),
        times,
        colors,
      ),
      'dateKey': _dateKey(day),
      'week': week,
    };
  });

  static String _convertNodeToTime(
    int node,
    List<Map> classTimeList, {
    bool isEnd = false,
  }) {
    int index = node - 1;
    if (index < 0 || index >= classTimeList.length) {
      return "00:00";
    }

    Map timeItem = classTimeList[index];
    if (isEnd) {
      return timeItem["end"] ?? timeItem["endTime"] ?? "00:00";
    } else {
      return timeItem["start"] ?? timeItem["startTime"] ?? "00:00";
    }
  }

  static String _fixColorHex(dynamic colorRaw) {
    if (colorRaw == null) return "#FF9800";
    if (colorRaw is String) {
      return colorRaw.startsWith("#") ? colorRaw : "#$colorRaw";
    }
    // 如果 color 是 int (例如 0xFF0000FF)，转为 Hex String
    if (colorRaw is int) {
      return '#${colorRaw.toRadixString(16).padLeft(8, '0').substring(2)}';
    }
    return "#2196F3";
  }

  static String _getWeekdayStr(int day) {
    const days = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];
    if (day >= 1 && day <= 7) return days[day - 1];
    return "今日";
  }

  static Future<void> runMockTest() async {
    debugPrint("Flutter: Starting Mock Test...");

    List<Map<String, String>> mockTimeList = [
      {"start": "08:00", "end": "08:50"}, // Node 1
      {"start": "09:00", "end": "09:50"}, // Node 2
      {"start": "10:10", "end": "11:00"}, // Node 3
      {"start": "11:10", "end": "12:00"}, // Node 4
      {"start": "14:00", "end": "14:50"}, // Node 5
      {"start": "15:00", "end": "15:50"}, // Node 6
      {"start": "16:10", "end": "17:00"}, // Node 7
      {"start": "17:10", "end": "18:00"}, // Node 8
      {"start": "18:30", "end": "19:20"}, // Node 9
      {"start": "19:30", "end": "20:20"}, // Node 10
      {"start": "20:30", "end": "21:20"}, // Node 11
      {"start": "21:30", "end": "22:20"}, // Node 12
    ];

    int todayWeekday = DateTime.now().weekday;

    List<Course> mockCourses = [
      // 课程 A: 早上的课 (8:00 - 9:50)
      Course(
        0,
        // tableId
        "高等数学 (Mock)",
        // name
        "[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16]",
        // weeks
        todayWeekday,
        // weekTime (强制今天)
        1,
        // startTime (第1节)
        2,
        // timeCount (2节课)
        0,
        // importType
        classroom: "仙I-101",
        color: "#FF5722", // 橙色
      ),

      // 课程 B: 下午的课 (14:00 - 15:50)
      Course(
        0,
        "Flutter 跨端开发",
        "[1,2,3]",
        todayWeekday,
        5,
        // startTime (第5节)
        2,
        // timeCount
        0,
        classroom: "费曼咖啡厅",
        color: "#2196F3", // 蓝色
      ),

      // 课程 C: 晚上的课 (18:30 - 21:20)
      Course(
        0,
        "鸿蒙原生应用",
        "[1,2,3]",
        todayWeekday,
        9,
        // startTime (第9节)
        3,
        // timeCount
        0,
        classroom: "计算机楼 202",
        color: "#9C27B0", // 紫色
      ),
    ];

    // 3. 直接调用发送逻辑
    debugPrint(
      "Flutter: Sending ${mockCourses.length} mock courses to Native...",
    );
    String dateStr = _getWeekdayStr(todayWeekday) + " (测试)";

    if (WidgetRefreshHelper.isSupportedPlatform) {
      await WidgetRefreshHelper.manualRefresh();
    } else if (Platform.operatingSystem == 'ohos') {
      List colorPool = await ColorPool.getColorPool();
      await _updateHarmonyWidget(mockCourses, dateStr, mockTimeList, colorPool);
    } else {
      debugPrint("This platform didn't support widget");
    }
  }
}
