import 'dart:convert';
import '../Models/CourseGroup.dart';
import '../Models/CourseModel.dart';
import '../Models/Db/DbHelper.dart';
import 'CourseImportCodec.dart';

/// Accept both existing encodeURIComponent scripts and raw JSON results.
Map<String, dynamic> decodeOnlineImportResult(Object result) {
  dynamic value = result;
  for (var i = 0; i < 6 && value is String; i++) {
    final text = value.trim();
    try {
      value = jsonDecode(text);
    } on FormatException {
      final decoded = Uri.decodeComponent(text);
      if (decoded == text) rethrow;
      value = decoded;
    }
  }
  if (value is! Map ||
      value['name'] is! String ||
      (value['name'] as String).trim().isEmpty) {
    throw const FormatException('Expected a timetable with name and courses');
  }
  dynamic courses = value['courses'];
  for (var i = 0; i < 3 && courses is String; i++) {
    courses = jsonDecode(courses);
  }
  if (courses is! List || courses.any((c) => c is! Map)) {
    throw const FormatException('courses must be an array of course objects');
  }
  return {...Map<String, dynamic>.from(value), 'courses': courses};
}

Future<int> saveOnlineImport(
  Map<String, dynamic> data,
  Map config, {
  DbHelper? dbHelper,
}) async {
  // Normalize every row before creating anything, then commit as one operation.
  final rows =
      (data['courses'] as List)
          .map(
            (row) => CourseImportCodec.onlineCourseToDbMap(
              Map<String, dynamic>.from(row),
              tableId: 0,
            ),
          )
          .toList();
  // Extraction output wins over the static school config: manual semester
  // selection and per-term timetables only exist in the extracted payload.
  final classTimeList = data['class_time_list'] ?? config['class_time_list'];
  final termSpecific = data.containsKey('is_current_term');
  final semesterStartMonday =
      data['semester_start_monday'] ??
      (termSpecific ? null : config['semester_start_monday']);
  final metadata = <String, dynamic>{
    if (termSpecific &&
        (data['is_current_term'] != true || semesterStartMonday == null))
      'skip_global_week_correction': true,
    if (classTimeList != null) 'class_time_list': classTimeList,
    if (semesterStartMonday != null &&
        semesterStartMonday.toString().isNotEmpty)
      'semester_start_monday': semesterStartMonday,
  };
  final db = await (dbHelper ?? DbHelper()).open();
  return db.transaction((txn) async {
    final courses = rows.map(Course.fromMap).toList();
    final maximum = await txn.rawQuery(
      'SELECT MAX($columnCourseId) AS maxId FROM ${DbHelper.COURSE_TABLE_NAME}',
    );
    var nextCourseId = ((maximum.first['maxId'] as num?)?.toInt() ?? -1) + 1;
    // Batch inserts bypass CourseProvider.insert. Allocate local color IDs
    // per logical course, retaining the source IDs only for grouping meetings.
    for (final group in CourseGroup.collect(courses)) {
      for (final course in group) {
        course.courseId = nextCourseId;
      }
      nextCourseId++;
    }
    final id = await txn.insert(DbHelper.COURSETABLE_TABLE_NAME, {
      'name': data['name'].trim(),
      'data': metadata.isEmpty ? '' : jsonEncode(metadata),
    });
    final batch = txn.batch();
    for (final course in courses) {
      course.tableId = id;
      batch.insert(
        DbHelper.COURSE_TABLE_NAME,
        course.toMap()..remove(columnId),
      );
    }
    await batch.commit(noResult: true);
    return id;
  });
}
