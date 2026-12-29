import 'models/alarm_authorization.dart';
import 'models/alarm_capabilities.dart';
import 'models/alarm_environment.dart';
import 'models/alarm_event.dart';
import 'models/alarm_options.dart';
import 'models/alarm_request.dart';
import 'models/schedule_result.dart';
import 'models/scheduled_alarm.dart';
import 'models/sync_report.dart';
import 'platform/alarm_platform.dart';
import 'platform/method_channel_alarm.dart';
import 'store/alarm_store.dart';
import 'sync/sync_engine.dart';
import 'system_alarm.dart';

/// Default [SystemAlarm] implementation.
class SystemAlarmImpl implements SystemAlarm {
  SystemAlarmImpl({
    required this.store,
    this.options = const SystemAlarmOptions(),
    this.platform,
  });

  final AlarmStore store;
  final SystemAlarmOptions options;
  final AlarmPlatform? platform;

  AlarmPlatform get _platform => platform ?? _defaultPlatform;
  static final AlarmPlatform _defaultPlatform = MethodChannelAlarmPlatform();
  Future<void>? _configuration;

  Future<void> _ensureConfigured() =>
      _configuration ??= _platform.configure(options);

  @override
  Future<AlarmCapabilities> capabilities() async {
    await _ensureConfigured();
    return _platform.capabilities();
  }

  @override
  Future<List<AlarmAuthorization>> authorizations() async {
    await _ensureConfigured();
    return _platform.authorizations();
  }

  @override
  Future<AlarmAuthorization> requestAuthorization(
    AlarmAuthorizationKind kind,
  ) async {
    await _ensureConfigured();
    return _platform.requestAuthorization(kind);
  }

  @override
  Future<void> openSettings(AlarmAuthorizationKind kind) async {
    await _ensureConfigured();
    await _platform.openSettings(kind);
  }

  @override
  Future<ScheduleResult> schedule(AlarmRequest request) async {
    await _ensureConfigured();
    if (request.id.isEmpty) {
      return _invalidResult(request.id, AlarmDegradeReason.invalidRequest);
    }
    if (!request.fireAt.isAfter(DateTime.now())) {
      return _invalidResult(request.id, AlarmDegradeReason.inThePast);
    }

    final oldRecord = await store.get(request.id);
    final result = await _platform.schedule(
      request,
      platformId: oldRecord?.platformId,
    );
    if (!result.exists) {
      await store.remove(request.id);
      return result;
    }

    await store.put(
      StoredAlarm(
        id: request.id,
        fireAt: request.fireAt,
        scheduler: result.scheduler,
        ringer: result.ringer,
        exact: result.exact,
        platformId: result.platformId,
        payload: request.payload,
        storedAt: DateTime.now().toUtc(),
        title: request.title,
        body: request.body,
        soundAsset: request.sound?.assetName,
        snoozeMillis: request.snooze?.inMilliseconds,
        fullScreen: request.fullScreen,
        lastOutcome: result.outcome,
        lastReason: result.reason,
        lastScheduledAt: result.scheduledAt,
        lastConstraints: result.constraints,
      ),
    );
    return result;
  }

  @override
  Future<SyncReport> sync(List<AlarmRequest> desired) async {
    await _ensureConfigured();
    return SyncEngine(platform: _platform, store: store).sync(desired);
  }

  @override
  Future<List<ScheduledAlarm>> scheduled() async {
    await _ensureConfigured();
    final caps = await _platform.capabilities();
    if (caps.canQuery) return _platform.scheduled();
    return _storedAlarms();
  }

  @override
  Future<SyncReport> coverage() async {
    await _ensureConfigured();
    final caps = await _platform.capabilities();
    final current =
        caps.canQuery ? await _platform.scheduled() : await _storedAlarms();
    DateTime? coveredUntil;
    for (final alarm in current) {
      if (coveredUntil == null || alarm.fireAt.isAfter(coveredUntil)) {
        coveredUntil = alarm.fireAt;
      }
    }
    return SyncReport(
      syncedAt: DateTime.now().toUtc(),
      scheduledCount: current.length,
      capacity: caps.maxScheduled,
      coveredUntil: coveredUntil,
    );
  }

  @override
  Stream<AlarmEvent> get events => _configuredEvents();

  @override
  Stream<AlarmEnvironmentKind> get environment => _configuredEnvironment();

  Stream<AlarmEvent> _configuredEvents() async* {
    await _ensureConfigured();
    yield* _platform.events;
  }

  Stream<AlarmEnvironmentKind> _configuredEnvironment() async* {
    await _ensureConfigured();
    yield* _platform.environment;
  }

  Future<List<ScheduledAlarm>> _storedAlarms() async {
    final records = await store.readAll();
    return <ScheduledAlarm>[
      for (final record in records.values)
        if (record.exists)
          ScheduledAlarm(
            id: record.id,
            fireAt: record.fireAt,
            scheduler: record.scheduler,
            ringer: record.ringer,
            exact: record.exact,
            systemVerified: false,
            payload: record.payload,
            platformId: record.platformId,
          ),
    ];
  }

  ScheduleResult _invalidResult(String id, AlarmDegradeReason reason) =>
      ScheduleResult(
        id: id,
        outcome: ScheduleOutcome.notScheduled,
        scheduler: AlarmScheduler.system,
        ringer: AlarmRinger.system,
        reason: reason,
      );
}
