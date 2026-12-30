import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:wheretosleepinnju/Models/CourseModel.dart';
import 'package:wheretosleepinnju/Utils/States/MainState.dart';
import 'package:wheretosleepinnju/Utils/WeekUtil.dart';
import 'package:wheretosleepinnju/core/widget_data/services/unified_data_service.dart';
import '../../Pages/CourseTable/force_zoom_test.dart'
    show TimetableDatabase, TimetableFactory;
import 'widget_refresh_order_test.dart' show RecordingBridge;

class _SemesterDatabase extends TimetableDatabase {
  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final id = whereArgs!.first as int;
    final now = DateTime.now();
    final monday = DateTime.utc(now.year, now.month, now.day - now.weekday + 1);
    final start = monday.add(Duration(days: id == 1 ? -98 : 84));
    if (table == 'CourseTable') {
      return [
        {
          'id': id,
          'name': '学期$id',
          'data': jsonEncode({
            'semester_start_monday': start.toIso8601String(),
          }),
        },
      ];
    }
    return [
      Course(
        id,
        '课程$id',
        '[1,15]',
        now.weekday,
        1,
        0,
        0,
        id: id,
        courseId: id,
      ).toMap(),
    ];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'refresh sends the selected calendar even while browsing week one',
    () async {
      final original = databaseFactoryOrNull;
      databaseFactory = TimetableFactory(_SemesterDatabase());
      addTearDown(() => databaseFactoryOrNull = original);
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => '/tmp/week-refresh',
      );
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.setMockInitialValues({'tableId': 1, 'weekIndex': 15});
      await WeekUtil.checkWeek(resetDisplayedWeek: true);
      final state = MainStateModel();
      final bridge = RecordingBridge();
      final service = UnifiedDataService(
        preferences: await SharedPreferences.getInstance(),
        bridge: bridge,
      );
      await state.changeTmpWeek(1);
      expect(await service.updateWidgetData(), isTrue);
      expect(bridge.lastSnapshot!.todayCourses.single.name, '课程1');
      await state.changeclassTable(2);
      expect(await state.getTmpWeek(), 1);
      expect(await service.updateWidgetData(), isTrue);
      final future = bridge.lastSnapshot!;
      expect(future.currentWeek, -11);
      expect(future.semesterCourses!.single.name, '课程2');
      expect(future.todayCourses, isEmpty);
      expect(future.tomorrowCourses, isEmpty);
      expect(future.weekCourseCount, 0);
      await state.changeclassTable(1);
      expect(await state.getTmpWeek(), 1);
      expect(await service.updateWidgetData(), isTrue);
      expect(bridge.lastSnapshot!.currentWeek, 15);
      expect(bridge.lastSnapshot!.todayCourses.single.name, '课程1');
    },
  );
}
