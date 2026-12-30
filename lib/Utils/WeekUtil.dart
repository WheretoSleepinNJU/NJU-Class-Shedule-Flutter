import 'package:shared_preferences/shared_preferences.dart';
import '../Models/CourseTableModel.dart';
import '../Resources/Config.dart';

// UTC represents local calendar fields here. A DST transition cannot shorten a week.
DateTime _day(DateTime d) => DateTime.utc(d.year, d.month, d.day);
DateTime _monday(DateTime d) => _day(d).subtract(Duration(days: d.weekday - 1));

class TableWeek {
  TableWeek(this.start, this.today, int? browsing) {
    displayed = (browsing ?? actual).clamp(1, Config.MAX_WEEKS);
  }

  final DateTime start;
  final DateTime today;
  late final int displayed;
  int numberAt(DateTime date) =>
      1 + _monday(date).difference(start).inDays ~/ 7;
  // Keep the signed offset for native timelines, including Sunday before week 1.
  int get actual => numberAt(today);
  int get daysUntilStart => start.difference(today).inDays;
  DateTime get displayedMonday =>
      start.add(Duration(days: 7 * (displayed - 1)));
}

class WeekUtil {
  static final _views = <int, ({DateTime monday, int week})>{};

  static DateTime? parseStart(String? value) {
    final date = DateTime.tryParse(value ?? '');
    if (date == null || date.year < 1900 || date.year > 2200) return null;
    return _monday(date);
  }

  static Future<TableWeek> read({
    int? tableId,
    DateTime? now,
    CourseTableProvider? provider,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final selected = prefs.getInt('tableId') ?? 0;
    final id = tableId ?? selected;
    final today = _day(now ?? DateTime.now());
    final monday = _monday(today);
    final key = 'weekStart.$id';
    var start = parseStart(prefs.getString(key));
    if (start == null && id > 0) {
      start = parseStart(
        await (provider ?? CourseTableProvider()).getSemesterStartMonday(id),
      );
    }

    // Only the selected table at upgrade owns the legacy calibration.
    if (id == selected && !prefs.containsKey('weekMigrationDone')) {
      final old = prefs.getInt('weekIndex');
      if (start == null && old != null) {
        final base = parseStart(prefs.getString('lastWeekMonday')) ?? monday;
        start = base.subtract(Duration(days: 7 * (old - 1)));
        await prefs.setString(key, start.toIso8601String());
      }
      await prefs.setBool('weekMigrationDone', true);
    }
    if (start == null) {
      start = monday;
      await prefs.setString(key, start.toIso8601String());
    }
    final view = _views[id];
    return TableWeek(start, today, view?.monday == monday ? view?.week : null);
  }

  static Future<void> checkWeek({bool resetDisplayedWeek = false}) async {
    if (resetDisplayedWeek) _views.clear();
    await read();
  }

  static Future<void> browse(int week, {int? tableId}) async {
    final prefs = await SharedPreferences.getInstance();
    final id = tableId ?? prefs.getInt('tableId') ?? 0;
    _views[id] = (monday: _monday(DateTime.now()), week: week);
  }

  static Future<void> setNowWeek(int week) async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt('tableId') ?? 0;
    await setStart(
      id,
      _monday(DateTime.now()).subtract(Duration(days: 7 * (week - 1))),
    );
  }

  static Future<void> setStart(int id, DateTime start) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('weekStart.$id', _monday(start).toIso8601String());
    _views.remove(id);
  }

  static Future<int> getWeekNumOfDay(DateTime date) async =>
      (await read()).numberAt(date);
}
