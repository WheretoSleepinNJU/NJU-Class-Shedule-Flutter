import 'alarm_store.dart';

/// A lightweight [AlarmStore] for tests and ephemeral use.
class InMemoryAlarmStore extends AlarmStore {
  final Map<String, StoredAlarm> _records = <String, StoredAlarm>{};

  @override
  Future<void> put(StoredAlarm record) async {
    _records[record.id] = record;
  }

  @override
  Future<StoredAlarm?> get(String id) async => _records[id];

  @override
  Future<Map<String, StoredAlarm>> readAll() async =>
      Map<String, StoredAlarm>.unmodifiable(_records);

  @override
  Future<void> remove(String id) async {
    _records.remove(id);
  }

  @override
  Future<void> clear() async {
    _records.clear();
  }
}
