import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/alarm_capabilities.dart';
import '../models/alarm_constraint.dart';
import '../models/schedule_result.dart';
import 'alarm_store.dart';

/// Persistent [AlarmStore] backed by a namespaced SharedPreferences JSON value.
class SharedPreferencesAlarmStore extends AlarmStore {
  SharedPreferencesAlarmStore({
    SharedPreferences? preferences,
    this.storageKey = 'system_alarm.store.v1',
  }) : _preferences = preferences;

  final SharedPreferences? _preferences;
  final String storageKey;
  Future<SharedPreferences>? _preferencesFuture;

  Future<SharedPreferences> get _prefs =>
      _preferencesFuture ??=
          _preferences == null
              ? SharedPreferences.getInstance()
              : Future<SharedPreferences>.value(_preferences);

  Future<Map<String, Object?>> _readRecords() async {
    final raw = (await _prefs).getString(storageKey);
    if (raw == null || raw.isEmpty) return <String, Object?>{};

    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Alarm store document must be a map');
    }

    // Accept the earlier envelope shape but do not consult its optional
    // metadata: the complete snapshot now belongs to each StoredAlarm.
    final records =
        decoded.containsKey('records') ? decoded['records'] : decoded;
    return _stringMap(records);
  }

  Future<void> _writeRecords(Map<String, Object?> records) async {
    final success = await (await _prefs).setString(
      storageKey,
      jsonEncode(<String, Object?>{'records': records}),
    );
    if (!success) {
      throw StateError('SharedPreferences rejected write to $storageKey');
    }
  }

  @override
  Future<void> put(StoredAlarm record) async {
    final records = await _readRecords();
    records[record.id] = _encodeRecord(record);
    await _writeRecords(records);
  }

  @override
  Future<StoredAlarm?> get(String id) async {
    final records = await _readRecords();
    final encoded = records[id];
    if (encoded == null) return null;
    try {
      return _decodeRecord(id, encoded);
    } catch (_) {
      records.remove(id);
      await _writeRecords(records);
      return null;
    }
  }

  @override
  Future<Map<String, StoredAlarm>> readAll() async {
    final records = await _readRecords();
    final decoded = <String, StoredAlarm>{};
    var discardedInvalidRecord = false;
    for (final entry in List<MapEntry<String, Object?>>.of(records.entries)) {
      try {
        decoded[entry.key] = _decodeRecord(entry.key, entry.value);
      } catch (_) {
        records.remove(entry.key);
        discardedInvalidRecord = true;
      }
    }
    if (discardedInvalidRecord) await _writeRecords(records);
    return decoded;
  }

  @override
  Future<void> remove(String id) async {
    final records =
        await _readRecords()
          ..remove(id);
    await _writeRecords(records);
  }

  @override
  Future<void> clear() async {
    await _writeRecords(<String, Object?>{});
  }
}

Map<String, Object?> _encodeRecord(StoredAlarm record) => <String, Object?>{
  'fireAtEpochMillis': record.fireAt.millisecondsSinceEpoch,
  'scheduler': record.scheduler.name,
  'ringer': record.ringer.name,
  'exact': record.exact,
  'platformId': record.platformId,
  'payload': record.payload,
  'storedAtEpochMillis': record.storedAt.millisecondsSinceEpoch,
  'title': record.title,
  'body': record.body,
  'soundAsset': record.soundAsset,
  'snoozeMillis': record.snoozeMillis,
  'fullScreen': record.fullScreen,
  'lastOutcome': record.lastOutcome.name,
  'lastReason': record.lastReason?.name,
  'lastScheduledAtEpochMillis': record.lastScheduledAt?.millisecondsSinceEpoch,
  'lastConstraints': <Map<String, Object?>>[
    for (final constraint in record.lastConstraints)
      <String, Object?>{
        'kind': constraint.kind.name,
        'detectable': constraint.detectable,
        'satisfied': constraint.satisfied,
        'detail': constraint.detail,
      },
  ],
};

StoredAlarm _decodeRecord(String id, Object? value) {
  final map = _stringMap(value);
  final constraints = map['lastConstraints'];
  if (constraints is! List) {
    throw const FormatException('Stored alarm constraints must be a list');
  }

  return StoredAlarm(
    id: id,
    fireAt: _dateTime(map['fireAtEpochMillis']),
    scheduler: _enumValue(AlarmScheduler.values, map['scheduler']),
    ringer: _enumValue(AlarmRinger.values, map['ringer']),
    exact: _bool(map, 'exact'),
    platformId: _nullableString(map['platformId']),
    payload: _stringMap(map['payload']),
    storedAt: _dateTime(map['storedAtEpochMillis']),
    title: _string(map, 'title'),
    body: _nullableString(map['body']),
    soundAsset: _nullableString(map['soundAsset']),
    snoozeMillis: _nullableInt(map['snoozeMillis']),
    fullScreen: _bool(map, 'fullScreen'),
    lastOutcome: _enumValue(ScheduleOutcome.values, map['lastOutcome']),
    lastReason:
        map['lastReason'] == null
            ? null
            : _enumValue(AlarmDegradeReason.values, map['lastReason']),
    lastScheduledAt:
        map['lastScheduledAtEpochMillis'] == null
            ? null
            : _dateTime(map['lastScheduledAtEpochMillis']),
    lastConstraints: constraints
        .map((value) {
          final item = _stringMap(value);
          return AlarmConstraintState(
            kind: _enumValue(AlarmConstraintKind.values, item['kind']),
            detectable: _bool(item, 'detectable'),
            satisfied: _nullableBool(item['satisfied']),
            detail: _nullableString(item['detail']),
          );
        })
        .toList(growable: false),
  );
}

Map<String, Object?> _stringMap(Object? value) {
  if (value is! Map) {
    throw const FormatException('Expected a map in alarm store document');
  }
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw const FormatException('Alarm store map keys must be strings');
    }
    result[entry.key as String] = entry.value;
  }
  return result;
}

String _string(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is String) return value;
  throw FormatException('$key must be a string');
}

String? _nullableString(Object? value) {
  if (value == null || value is String) return value as String?;
  throw const FormatException('Expected a string or null');
}

bool _bool(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is bool) return value;
  throw FormatException('$key must be a bool');
}

bool? _nullableBool(Object? value) {
  if (value == null || value is bool) return value as bool?;
  throw const FormatException('Expected a bool or null');
}

int? _nullableInt(Object? value) {
  if (value == null || value is int) return value as int?;
  throw const FormatException('Expected an integer or null');
}

DateTime _dateTime(Object? value) {
  if (value is! int) {
    throw const FormatException('Epoch timestamp must be an integer');
  }
  return DateTime.fromMillisecondsSinceEpoch(value, isUtc: true);
}

T _enumValue<T extends Enum>(List<T> values, Object? value) {
  if (value is String) {
    for (final item in values) {
      if (item.name == value) return item;
    }
  }
  throw FormatException('Unknown enum value: $value');
}
