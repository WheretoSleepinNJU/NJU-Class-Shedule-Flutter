import 'package:flutter_test/flutter_test.dart';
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
    final anchor = await tables.getWeekAnchor(await state.getClassTable());
    if (anchor != null) await WeekUtil.initWeek(anchor, 1);
    await state.changeclassTable(0);
    expect(await state.getClassTable(), 0);
    expect((await SharedPreferences.getInstance()).getInt('weekIndex'), 15);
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

  test('parser errors are rejected before saving', () {
    expect(
      () => decodeOnlineImportResult('{"error":"schedule_unavailable"}'),
      throwsFormatException,
    );
  });
}
