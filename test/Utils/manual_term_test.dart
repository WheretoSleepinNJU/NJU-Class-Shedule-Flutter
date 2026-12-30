import 'package:flutter_test/flutter_test.dart';
import 'package:wheretosleepinnju/Models/CourseModel.dart' show Course;
import 'package:wheretosleepinnju/Utils/WidgetHelper.dart';
import 'package:wheretosleepinnju/core/widget_data/services/course_selector.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wheretosleepinnju/Models/CourseTableModel.dart';
import 'package:wheretosleepinnju/Utils/OnlineImportService.dart';
import 'package:wheretosleepinnju/Utils/States/MainState.dart';
import 'package:wheretosleepinnju/Utils/WeekUtil.dart';
import 'import_colors_test.dart' show MemoryDatabase, MemoryDbHelper;

class SavedTables extends CourseTableProvider {
  SavedTables(this.memory);
  final MemoryDatabase memory;

  @override
  Future<CourseTable?> getCourseTable(int id) async =>
      CourseTable.fromMap(memory.tables.firstWhere((row) => row['id'] == id));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final config = {'semester_start_monday': '2026-09-21'};

  test('history retains its date without changing week 15 on return', () async {
    SharedPreferences.setMockInitialValues({'weekIndex': 15, 'tableId': 0});
    await WeekUtil.checkWeek(resetDisplayedWeek: true);
    final state = MainStateModel();
    final db = MemoryDatabase();
    final tables = SavedTables(db);
    final id = await saveOnlineImport(
      {
        'name': '历史学期',
        'courses': [],
        'is_current_term': false,
        'semester_start_monday': '2025-02-17',
      },
      config,
      dbHelper: MemoryDbHelper(db),
    );
    await state.changeclassTable(id);
    expect(await tables.getSemesterStartMonday(id), '2025-02-17');
    final calendar = await WeekUtil.read(
      provider: tables,
      now: DateTime(2026, 12, 30),
    );
    expect(calendar.displayed, 25);
    expect(calendar.start, DateTime.utc(2025, 2, 17));
    await state.changeclassTable(0);
    expect(await state.getClassTable(), 0);
    expect(await state.getWeek(), 15);
  });

  test(
    'missing calendar never inherits a static date, legacy imports still do',
    () async {
      final db = MemoryDatabase();
      final tables = SavedTables(db);
      for (final current in [false, true, null]) {
        final id = await saveOnlineImport(
          {
            'name': '学期',
            'courses': [],
            if (current != null) 'is_current_term': current,
          },
          config,
          dbHelper: MemoryDbHelper(db),
        );
        expect(
          await tables.getWeekAnchor(id),
          current == null ? '2026-09-21' : null,
        );
      }
    },
  );

  for (final flaggedCurrent in [false, true]) {
    test(
      'future import (current=$flaggedCurrent) keeps dates and isolated views',
      () async {
        final db = MemoryDatabase();
        final tables = SavedTables(db);
        final state = MainStateModel();
        Future<int> save(String? start) => saveOnlineImport(
          {
            'name': '测试学期',
            'courses': [],
            'is_current_term': flaggedCurrent,
            if (start != null) 'semester_start_monday': start,
          },
          config,
          dbHelper: MemoryDbHelper(db),
        );
        final current = await save('2026-09-21');
        final future = await save('2027-03-01');
        final missing = await save(null);
        SharedPreferences.setMockInitialValues({
          'tableId': current,
          'weekIndex': 4,
        });
        final today = DateTime.now();
        final day = DateTime.utc(today.year, today.month, today.day);
        final monday = day.subtract(Duration(days: day.weekday - 1));
        final now = DateTime.utc(2026, 12, 30);
        Future<TableWeek> read() => WeekUtil.read(provider: tables, now: now);
        expect((await read()).actual, 15);
        await state.changeclassTable(future);
        final upcoming = await read();
        expect(upcoming.displayed, 1);
        expect(upcoming.daysUntilStart, 61);
        expect(upcoming.displayedMonday, DateTime.utc(2027, 3, 1));
        final courses = [Course(future, '开学课', '[1]', 1, 1, 0, 0)];
        expect(selectWidgetCourses(courses, upcoming.actual), isEmpty);
        final eve = DateTime.utc(2027, 2, 28);
        final days = WidgetHelper.buildHarmonyDays(
          courses,
          eve,
          upcoming.numberAt(eve),
          [
            {'start': '08:00', 'end': '08:45'},
          ],
          [0xff000000],
        );
        expect(days[0]['courses'], isEmpty);
        expect(days[1]['courses'], hasLength(1));
        await state.changeclassTable(missing);
        expect((await read()).actual, 1);
        await state.changeWeek(7);
        expect(await state.getWeek(), 7);
        await state.changeclassTable(current);
        await state.changeTmpWeek(8);
        await state.changeclassTable(future);
        await state.changeTmpWeek(3);
        expect(
          (await WeekUtil.read(provider: tables)).displayedMonday,
          DateTime.utc(2027, 3, 15),
        );
        await state.changeclassTable(current);
        expect((await WeekUtil.read(provider: tables)).displayed, 8);
        await state.changeclassTable(missing);
        await WeekUtil.checkWeek(resetDisplayedWeek: true);
        expect(
          (await WeekUtil.read()).start,
          monday.subtract(const Duration(days: 42)),
        );
        await state.changeclassTable(future);
        expect((await read()).displayed, 1);
        await state.changeclassTable(current);
        expect((await read()).displayed, 15);
      },
    );
  }

  test('parser errors are rejected before saving', () {
    expect(
      () => decodeOnlineImportResult('{"error":"schedule_unavailable"}'),
      throwsFormatException,
    );
  });
}
