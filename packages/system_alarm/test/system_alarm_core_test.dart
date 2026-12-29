import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:system_alarm/system_alarm.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('sync engine', () {
    test(
      'configures once before platform calls and stream subscriptions',
      () async {
        final platform = FakeAlarmPlatform();
        const options = SystemAlarmOptions(
          ios: IosAlarmOptions(widgetExtensionRegistered: true),
          android: AndroidAlarmOptions(showAsSystemNextAlarm: false),
          ohos: OhosAlarmOptions(
            ringDurationSeconds: 45,
            customRingUri: 'resource://RAWFILE/bell',
          ),
        );
        final alarm = SystemAlarm(
          store: InMemoryAlarmStore(),
          platform: platform,
          options: options,
        );

        final eventsSubscription = alarm.events.listen((_) {});
        final environmentSubscription = alarm.environment.listen((_) {});
        await Future<void>.delayed(Duration.zero);
        await alarm.sync(<AlarmRequest>[]);
        await alarm.sync(<AlarmRequest>[]);

        expect(platform.platformCalls.first, 'configure');
        expect(platform.configuredOptions, options);
        expect(
          platform.platformCalls.indexOf('configure'),
          lessThan(platform.platformCalls.indexOf('events')),
        );
        expect(
          platform.platformCalls.indexOf('configure'),
          lessThan(platform.platformCalls.indexOf('environment')),
        );
        expect(
          platform.platformCalls.indexOf('configure'),
          lessThan(platform.platformCalls.indexOf('capabilities')),
        );
        expect(
          platform.platformCalls.where((method) => method == 'configure'),
          hasLength(1),
        );

        await eventsSubscription.cancel();
        await environmentSubscription.cancel();
      },
    );

    test('is idempotent across repeated sync calls', () async {
      final platform = FakeAlarmPlatform();
      final store = InMemoryAlarmStore();
      final alarm = SystemAlarm(store: store, platform: platform);
      final request = requestFor('one');

      final first = await alarm.sync(<AlarmRequest>[request]);
      final scheduleCount = platform.scheduleCalls.length;
      final second = await alarm.sync(<AlarmRequest>[request]);

      expect(first.results.single.exists, isTrue);
      expect(second.results.single.exists, isTrue);
      expect(platform.scheduleCalls, hasLength(scheduleCount));
      expect(platform.scheduleCalls, hasLength(1));
      expect(platform.cancelCalls, isEmpty);
    });

    test(
      'custom AlarmStore needs no extra interface for idempotent sync',
      () async {
        final platform = FakeAlarmPlatform();
        final store = MinimalAlarmStore();
        final alarm = SystemAlarm(store: store, platform: platform);
        final request = requestFor('custom-store');

        final first = await alarm.sync(<AlarmRequest>[request]);
        final second = await alarm.sync(<AlarmRequest>[request]);

        expect(first.results.single.exists, isTrue);
        expect(second.results.single.exists, isTrue);
        expect(platform.scheduleCalls, hasLength(1));
        expect(platform.cancelCalls, isEmpty);
      },
    );

    test('degraded outcome and reason survive an unchanged sync', () async {
      final platform =
          FakeAlarmPlatform()
            ..scheduleOutcome = ScheduleOutcome.degraded
            ..scheduleReason = AlarmDegradeReason.inexactFallback;
      final alarm = SystemAlarm(
        store: InMemoryAlarmStore(),
        platform: platform,
      );
      final request = requestFor('degraded');

      final first = await alarm.sync(<AlarmRequest>[request]);
      final second = await alarm.sync(<AlarmRequest>[request]);

      expect(first.results.single.outcome, ScheduleOutcome.degraded);
      expect(second.results.single.outcome, ScheduleOutcome.degraded);
      expect(second.results.single.reason, AlarmDegradeReason.inexactFallback);
      expect(platform.scheduleCalls, hasLength(1));
    });

    test('changes to each request option trigger a new schedule', () async {
      final platform = FakeAlarmPlatform();
      final alarm = SystemAlarm(
        store: InMemoryAlarmStore(),
        platform: platform,
      );
      final base = requestFor('options');
      await alarm.sync(<AlarmRequest>[base]);
      final variants = <AlarmRequest>[
        AlarmRequest(
          id: base.id,
          fireAt: base.fireAt,
          title: 'Changed title',
          body: base.body,
          payload: base.payload,
        ),
        AlarmRequest(
          id: base.id,
          fireAt: base.fireAt,
          title: base.title,
          body: 'Changed body',
          payload: base.payload,
        ),
        AlarmRequest(
          id: base.id,
          fireAt: base.fireAt,
          title: base.title,
          body: base.body,
          sound: const AlarmSound.asset('bell'),
          payload: base.payload,
        ),
        AlarmRequest(
          id: base.id,
          fireAt: base.fireAt,
          title: base.title,
          body: base.body,
          snooze: const Duration(minutes: 5),
          payload: base.payload,
        ),
        AlarmRequest(
          id: base.id,
          fireAt: base.fireAt,
          title: base.title,
          body: base.body,
          fullScreen: true,
          payload: base.payload,
        ),
      ];

      for (final variant in variants) {
        await alarm.sync(<AlarmRequest>[variant]);
      }

      expect(platform.scheduleCalls, hasLength(variants.length + 1));
    });

    test('adds, removes, and updates fireAt and payload changes', () async {
      final platform = FakeAlarmPlatform();
      final store = InMemoryAlarmStore();
      final alarm = SystemAlarm(store: store, platform: platform);
      final first = requestFor('one');
      await alarm.sync(<AlarmRequest>[first]);

      await alarm.sync(<AlarmRequest>[]);
      expect(platform.cancelCalls, contains('one'));
      expect(await store.get('one'), isNull);

      await alarm.sync(<AlarmRequest>[first]);
      final changedTime = requestFor(
        'one',
        fireAt: first.fireAt.add(const Duration(minutes: 1)),
      );
      await alarm.sync(<AlarmRequest>[changedTime]);
      final changedPayload = requestFor(
        'one',
        fireAt: changedTime.fireAt,
        payload: const <String, Object?>{'version': 2},
      );
      await alarm.sync(<AlarmRequest>[changedPayload]);

      expect(platform.scheduleCalls, hasLength(4));
      expect(platform.scheduleCalls[2].fireAt, changedTime.fireAt);
      expect(platform.scheduleCalls[3].payload, changedPayload.payload);
    });

    test('cleans enumerable orphans and records failed cancellation', () async {
      final platform =
          FakeAlarmPlatform()..initialSystem.add(systemAlarmFor('orphan'));
      final alarm = SystemAlarm(
        store: InMemoryAlarmStore(),
        platform: platform,
      );

      final report = await alarm.sync(<AlarmRequest>[]);
      expect(report.orphaned, <String>['orphan']);
      expect(platform.cancelCalls, <String>['orphan']);
      expect(platform.systemAlarms, isEmpty);

      final store = InMemoryAlarmStore();
      await store.put(storedAlarmFor('old'));
      final failingPlatform = FakeAlarmPlatform()..cancelFailures.add('old');
      final failingAlarm = SystemAlarm(store: store, platform: failingPlatform);
      final failed = await failingAlarm.sync(<AlarmRequest>[]);
      expect(failed.cancelFailed, <String>['old']);
      expect(failed.cancelled, isEmpty);
      expect(await store.get('old'), isNotNull);
    });

    test(
      'lost store mapping cancels the orphan then fully re-schedules',
      () async {
        final platform =
            FakeAlarmPlatform()..initialSystem.add(systemAlarmFor('mapped'));
        final alarm = SystemAlarm(
          store: InMemoryAlarmStore(),
          platform: platform,
        );
        final request = requestFor('mapped');

        final report = await alarm.sync(<AlarmRequest>[request]);
        expect(report.orphaned, <String>['mapped']);
        expect(platform.cancelCalls, <String>['mapped']);
        expect(platform.scheduleCalls, hasLength(1));
        expect((await alarm.scheduled()).single.systemVerified, isTrue);
      },
    );

    test('trims requests to capacity in fireAt order', () async {
      final platform =
          FakeAlarmPlatform()
            ..capabilitiesValue = capabilities(maxScheduled: 2);
      final alarm = SystemAlarm(
        store: InMemoryAlarmStore(),
        platform: platform,
      );
      final late = requestFor('late', fireAt: futureAt(3));
      final early = requestFor('early', fireAt: futureAt(1));
      final middle = requestFor('middle', fireAt: futureAt(2));

      final report = await alarm.sync(<AlarmRequest>[late, early, middle]);
      expect(platform.scheduleCalls.map((item) => item.id), <String>[
        'early',
        'middle',
      ]);
      expect(
        report.results.singleWhere((result) => result.id == 'late').reason,
        AlarmDegradeReason.capacityReached,
      );
      expect(report.scheduledCount, 2);
      expect(report.capacity, 2);
    });

    test(
      'cancels a previously stored alarm that is now capacity-pruned',
      () async {
        final platform =
            FakeAlarmPlatform()
              ..capabilitiesValue = capabilities(maxScheduled: 1)
              ..initialSystem.add(systemAlarmFor('later'));
        final store = InMemoryAlarmStore();
        await store.put(storedAlarmFor('later'));
        final alarm = SystemAlarm(store: store, platform: platform);

        final report = await alarm.sync(<AlarmRequest>[
          requestFor('later', fireAt: futureAt(2)),
          requestFor('earlier', fireAt: futureAt(1)),
        ]);

        expect(report.cancelled, <String>['later']);
        expect(report.cancelFailed, isEmpty);
        expect(await store.get('later'), isNull);
        expect(platform.scheduleCalls.map((item) => item.id), <String>[
          'earlier',
        ]);
      },
    );

    test('does not persist a platform notScheduled result', () async {
      final platform =
          FakeAlarmPlatform()..scheduleOutcome = ScheduleOutcome.notScheduled;
      final store = InMemoryAlarmStore();
      final alarm = SystemAlarm(store: store, platform: platform);

      final report = await alarm.sync(<AlarmRequest>[requestFor('rejected')]);
      expect(report.results.single.exists, isFalse);
      expect(await store.get('rejected'), isNull);
      expect(await alarm.scheduled(), isEmpty);
    });

    test('past and empty IDs never reach schedule or cancel', () async {
      final platform = FakeAlarmPlatform();
      final alarm = SystemAlarm(
        store: InMemoryAlarmStore(),
        platform: platform,
      );

      final report = await alarm.sync(<AlarmRequest>[
        requestFor(
          'past',
          fireAt: DateTime.now().subtract(const Duration(minutes: 1)),
        ),
        requestFor(''),
      ]);
      expect(
        report.results.map((result) => result.reason),
        <AlarmDegradeReason?>[
          AlarmDegradeReason.inThePast,
          AlarmDegradeReason.invalidRequest,
        ],
      );
      expect(platform.scheduleCalls, isEmpty);
      expect(platform.cancelCalls, isEmpty);

      final directPast = await alarm.schedule(
        requestFor(
          'direct-past',
          fireAt: DateTime.now().subtract(const Duration(seconds: 1)),
        ),
      );
      expect(directPast.reason, AlarmDegradeReason.inThePast);
      final directEmpty = await alarm.schedule(requestFor(''));
      expect(directEmpty.reason, AlarmDegradeReason.invalidRequest);
      expect(platform.scheduleCalls, isEmpty);
    });

    test('coverage is read-only', () async {
      final platform = FakeAlarmPlatform();
      final store = InMemoryAlarmStore();
      final alarm = SystemAlarm(store: store, platform: platform);
      final request = requestFor('one');
      await alarm.sync(<AlarmRequest>[request]);
      final beforeRecords = await store.readAll();
      final scheduleCount = platform.scheduleCalls.length;
      final cancelCount = platform.cancelCalls.length;

      final report = await alarm.coverage();
      expect(report.scheduledCount, 1);
      expect(report.coveredUntil, request.fireAt);
      expect(await store.readAll(), beforeRecords);
      expect(platform.scheduleCalls, hasLength(scheduleCount));
      expect(platform.cancelCalls, hasLength(cancelCount));
    });

    test(
      'scheduled falls back to store without claiming system verification',
      () async {
        final platform =
            FakeAlarmPlatform()
              ..capabilitiesValue = capabilities(canQuery: false);
        final alarm = SystemAlarm(
          store: InMemoryAlarmStore(),
          platform: platform,
        );
        final request = requestFor('store-only');
        await alarm.sync(<AlarmRequest>[request]);

        final current = await alarm.scheduled();
        expect(current, hasLength(1));
        expect(current.single.id, 'store-only');
        expect(current.single.fireAt, request.fireAt);
        expect(current.single.systemVerified, isFalse);
      },
    );

    test(
      'absolute fireAt is unchanged by a timezone environment event',
      () async {
        final platform = FakeAlarmPlatform();
        final alarm = SystemAlarm(
          store: InMemoryAlarmStore(),
          platform: platform,
        );
        final request = requestFor('absolute');
        await alarm.sync(<AlarmRequest>[request]);
        final epochMillis =
            (await alarm.scheduled()).single.fireAt.millisecondsSinceEpoch;

        platform.environmentController.add(
          AlarmEnvironmentKind.timeZoneChanged,
        );
        await Future<void>.delayed(Duration.zero);
        final afterChange = (await alarm.scheduled()).single.fireAt;

        expect(afterChange.millisecondsSinceEpoch, epochMillis);
        expect(epochMillis, request.fireAt.millisecondsSinceEpoch);
      },
    );
  });

  test('in-memory and shared-preferences stores round-trip records', () async {
    final record = storedAlarmFor(
      'stored',
      payload: const <String, Object?>{
        'nested': <Object?>[1, true],
      },
      lastOutcome: ScheduleOutcome.degraded,
      lastReason: AlarmDegradeReason.inexactFallback,
      lastScheduledAt: DateTime.fromMillisecondsSinceEpoch(4567, isUtc: true),
      lastConstraints: const <AlarmConstraintState>[
        AlarmConstraintState(kind: AlarmConstraintKind.dnd, detectable: false),
      ],
    );
    final memory = InMemoryAlarmStore();
    await memory.put(record);
    expect(await memory.get('stored'), record);
    expect(await memory.readAll(), <String, StoredAlarm>{'stored': record});
    await memory.remove('stored');
    expect(await memory.get('stored'), isNull);
    await memory.put(record);
    await memory.clear();
    expect(await memory.readAll(), isEmpty);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final persistent = SharedPreferencesAlarmStore(storageKey: 'alarms-test');
    await persistent.put(record);
    final restored = (await persistent.get('stored'))!;
    expect(restored.id, record.id);
    expect(
      restored.fireAt.millisecondsSinceEpoch,
      record.fireAt.millisecondsSinceEpoch,
    );
    expect(restored.payload, equals(record.payload));
    expect(restored.title, record.title);
    expect(restored.body, record.body);
    expect(restored.soundAsset, record.soundAsset);
    expect(restored.snoozeMillis, record.snoozeMillis);
    expect(restored.fullScreen, record.fullScreen);
    expect(restored.lastOutcome, ScheduleOutcome.degraded);
    expect(restored.lastReason, AlarmDegradeReason.inexactFallback);
    expect(restored.lastScheduledAt, record.lastScheduledAt);
    expect(restored.lastConstraints, record.lastConstraints);
    expect((await persistent.readAll()).keys, <String>['stored']);
    await persistent.remove('stored');
    expect(await persistent.get('stored'), isNull);
    await persistent.put(record);
    await persistent.clear();
    expect(await persistent.readAll(), isEmpty);
  });

  test(
    'shared-preferences migration discards old records and sync re-schedules',
    () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      const storageKey = 'migration-test';
      final preferences = await SharedPreferences.getInstance();
      final store = SharedPreferencesAlarmStore(
        preferences: preferences,
        storageKey: storageKey,
      );
      await store.put(storedAlarmFor('healthy'));
      await store.put(storedAlarmFor('legacy'));

      final document =
          jsonDecode(preferences.getString(storageKey)!)
              as Map<String, dynamic>;
      final records = Map<String, dynamic>.from(
        document['records'] as Map<dynamic, dynamic>,
      );
      final legacyRecord = Map<String, dynamic>.from(
        records['legacy'] as Map<dynamic, dynamic>,
      )..remove('lastOutcome');
      records['legacy'] = legacyRecord;
      document['records'] = records;
      await preferences.setString(storageKey, jsonEncode(document));

      expect((await store.readAll()).keys, <String>['healthy']);
      final repairedDocument =
          jsonDecode(preferences.getString(storageKey)!)
              as Map<String, dynamic>;
      expect(
        (repairedDocument['records'] as Map<dynamic, dynamic>).containsKey(
          'legacy',
        ),
        isFalse,
      );
      expect(
        (repairedDocument['records'] as Map<dynamic, dynamic>).containsKey(
          'healthy',
        ),
        isTrue,
      );

      final platform = FakeAlarmPlatform();
      final alarm = SystemAlarm(store: store, platform: platform);
      final report = await alarm.sync(<AlarmRequest>[requestFor('legacy')]);

      expect(report.results.single.exists, isTrue);
      expect(platform.scheduleCalls.map((request) => request.id), <String>[
        'legacy',
      ]);
      expect((await store.readAll()).keys, <String>['legacy']);
    },
  );

  test(
    'method channel uses the contract map and deduplicates replayed events',
    () async {
      const methods = MethodChannel('test/system_alarm/methods');
      const events = EventChannel('test/system_alarm/events');
      const environment = EventChannel('test/system_alarm/environment');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final methodCalls = <MethodCall>[];
      messenger.setMockMethodCallHandler(methods, (call) async {
        methodCalls.add(call);
        if (call.method == 'schedule') {
          return <String, Object?>{
            'id': 'channel-alarm',
            'outcome': 'scheduled',
            'scheduler': 'system',
            'ringer': 'system',
            'scheduledAtEpochMillis': 1234,
            'exact': true,
            'reason': null,
            'constraints': <Object?>[],
            'platformId': 'native-id',
          };
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('test/system_alarm/events'),
        (call) async => null,
      );
      final platform = MethodChannelAlarmPlatform(
        methodsChannel: methods,
        eventsChannel: events,
        environmentChannel: environment,
      );
      final request = AlarmRequest(
        id: 'channel-alarm',
        fireAt: DateTime.fromMillisecondsSinceEpoch(1234, isUtc: true),
        title: 'Title',
        body: 'Body',
        sound: const AlarmSound.asset('bell'),
        snooze: const Duration(minutes: 5),
        fullScreen: true,
        payload: const <String, Object?>{'key': 'value'},
      );
      const options = SystemAlarmOptions(
        ios: IosAlarmOptions(widgetExtensionRegistered: true),
        android: AndroidAlarmOptions(showAsSystemNextAlarm: false),
        ohos: OhosAlarmOptions(
          ringDurationSeconds: 30,
          customRingUri: 'resource://RAWFILE/custom',
        ),
      );
      await platform.configure(options);
      final result = await platform.schedule(request, platformId: 'old-id');
      expect(result.platformId, 'native-id');
      expect(methodCalls.map((call) => call.method), <String>[
        'configure',
        'schedule',
      ]);
      final configuration =
          methodCalls.first.arguments as Map<Object?, Object?>;
      expect(configuration, <String, Object?>{
        'ios': <String, Object?>{'widgetExtensionRegistered': true},
        'android': <String, Object?>{'showAsSystemNextAlarm': false},
        'ohos': <String, Object?>{
          'ringDurationSeconds': 30,
          'customRingUri': 'resource://RAWFILE/custom',
        },
      });
      final arguments = methodCalls[1].arguments as Map<Object?, Object?>;
      expect(arguments.keys.toSet(), <String>{'request', 'platformId'});
      expect(arguments['platformId'], 'old-id');
      expect(arguments['request'], <String, Object?>{
        'id': 'channel-alarm',
        'fireAtEpochMillis': 1234,
        'title': 'Title',
        'body': 'Body',
        'soundAsset': 'bell',
        'snoozeMillis': 300000,
        'fullScreen': true,
        'payload': <String, Object?>{'key': 'value'},
      });

      final received = <AlarmEvent>[];
      final subscription = platform.events.listen(received.add);
      await Future<void>.delayed(Duration.zero);
      const eventCodec = StandardMethodCodec();
      final event = <String, Object?>{
        'id': 'channel-alarm',
        'kind': 'fired',
        'reliability': 'inferred',
        'atEpochMillis': 5678,
        'payload': <String, Object?>{'key': 'value'},
        'message': null,
      };
      await messenger.handlePlatformMessage(
        events.name,
        eventCodec.encodeSuccessEnvelope(event),
        (_) {},
      );
      await messenger.handlePlatformMessage(
        events.name,
        eventCodec.encodeSuccessEnvelope(event),
        (_) {},
      );
      await Future<void>.delayed(Duration.zero);
      expect(received, hasLength(1));
      expect(received.single.kind, AlarmEventKind.fired);
      await subscription.cancel();
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel('test/system_alarm/events'),
        null,
      );
    },
  );
}

class FakeAlarmPlatform extends AlarmPlatform {
  AlarmCapabilities capabilitiesValue = defaultCapabilities();
  ScheduleOutcome scheduleOutcome = ScheduleOutcome.scheduled;
  AlarmDegradeReason? scheduleReason;
  SystemAlarmOptions? configuredOptions;
  final List<String> platformCalls = <String>[];
  final List<AlarmRequest> scheduleCalls = <AlarmRequest>[];
  final List<String> cancelCalls = <String>[];
  final Set<String> cancelFailures = <String>{};
  final List<ScheduledAlarm> initialSystem = <ScheduledAlarm>[];
  final Map<String, ScheduledAlarm> systemAlarms = <String, ScheduledAlarm>{};
  final StreamController<AlarmEnvironmentKind> environmentController =
      StreamController<AlarmEnvironmentKind>.broadcast();

  @override
  Future<void> configure(SystemAlarmOptions options) async {
    platformCalls.add('configure');
    configuredOptions = options;
  }

  @override
  Future<AlarmCapabilities> capabilities() async {
    platformCalls.add('capabilities');
    return capabilitiesValue;
  }

  @override
  Future<List<AlarmAuthorization>> authorizations() async {
    platformCalls.add('authorizations');
    return const <AlarmAuthorization>[];
  }

  @override
  Future<AlarmAuthorization> requestAuthorization(
    AlarmAuthorizationKind kind,
  ) async {
    platformCalls.add('requestAuthorization');
    return AlarmAuthorization(
      kind: kind,
      status: AlarmAuthorizationStatus.unknown,
    );
  }

  @override
  Future<void> openSettings(AlarmAuthorizationKind kind) async {
    platformCalls.add('openSettings');
  }

  @override
  Future<ScheduleResult> schedule(
    AlarmRequest request, {
    String? platformId,
  }) async {
    platformCalls.add('schedule');
    scheduleCalls.add(request);
    final exists =
        scheduleOutcome == ScheduleOutcome.scheduled ||
        scheduleOutcome == ScheduleOutcome.degraded;
    final result = ScheduleResult(
      id: request.id,
      outcome: scheduleOutcome,
      scheduler: capabilitiesValue.scheduler,
      ringer: capabilitiesValue.ringer,
      scheduledAt: exists ? request.fireAt : null,
      exact: true,
      reason:
          scheduleReason ??
          (scheduleOutcome == ScheduleOutcome.notScheduled
              ? AlarmDegradeReason.platformError
              : null),
      platformId: exists ? (platformId ?? 'platform-${request.id}') : null,
    );
    if (exists) {
      systemAlarms[request.id] = ScheduledAlarm(
        id: request.id,
        fireAt: request.fireAt,
        scheduler: result.scheduler,
        ringer: result.ringer,
        exact: result.exact,
        systemVerified: true,
        payload: request.payload,
        platformId: result.platformId,
      );
    } else {
      systemAlarms.remove(request.id);
    }
    return result;
  }

  @override
  Future<bool> cancel(String id, {String? platformId}) async {
    platformCalls.add('cancel');
    cancelCalls.add(id);
    if (cancelFailures.contains(id)) return false;
    systemAlarms.remove(id);
    return true;
  }

  @override
  Future<List<ScheduledAlarm>> scheduled() async {
    platformCalls.add('scheduled');
    for (final item in initialSystem) {
      systemAlarms.putIfAbsent(item.id, () => item);
    }
    return systemAlarms.values.toList(growable: false);
  }

  @override
  Stream<AlarmEvent> get events {
    platformCalls.add('events');
    return const Stream<AlarmEvent>.empty();
  }

  @override
  Stream<AlarmEnvironmentKind> get environment {
    platformCalls.add('environment');
    return environmentController.stream;
  }
}

class MinimalAlarmStore extends AlarmStore {
  final Map<String, StoredAlarm> _records = <String, StoredAlarm>{};

  @override
  Future<void> put(StoredAlarm record) async {
    _records[record.id] = record;
  }

  @override
  Future<StoredAlarm?> get(String id) async => _records[id];

  @override
  Future<Map<String, StoredAlarm>> readAll() async =>
      Map<String, StoredAlarm>.of(_records);

  @override
  Future<void> remove(String id) async {
    _records.remove(id);
  }

  @override
  Future<void> clear() async {
    _records.clear();
  }
}

AlarmCapabilities capabilities({int? maxScheduled, bool canQuery = true}) =>
    AlarmCapabilities(
      scheduler: AlarmScheduler.system,
      ringer: AlarmRinger.system,
      canSnooze: true,
      canCustomSound: true,
      canFullScreen: true,
      canQuery: canQuery,
      canCancel: true,
      canDetectFired: true,
      maxScheduled: maxScheduled,
    );

AlarmCapabilities defaultCapabilities() => capabilities();

DateTime futureAt(int minutes) => DateTime.fromMillisecondsSinceEpoch(
  DateTime.now().add(Duration(minutes: minutes + 30)).millisecondsSinceEpoch,
);

AlarmRequest requestFor(
  String id, {
  DateTime? fireAt,
  Map<String, Object?> payload = const <String, Object?>{'version': 1},
}) => AlarmRequest(
  id: id,
  fireAt: fireAt ?? futureAt(10),
  title: 'Alarm $id',
  body: 'Body',
  payload: payload,
);

StoredAlarm storedAlarmFor(
  String id, {
  Map<String, Object?> payload = const <String, Object?>{},
  ScheduleOutcome lastOutcome = ScheduleOutcome.scheduled,
  AlarmDegradeReason? lastReason,
  DateTime? lastScheduledAt,
  List<AlarmConstraintState> lastConstraints = const <AlarmConstraintState>[],
}) => StoredAlarm(
  id: id,
  fireAt: futureAt(10),
  scheduler: AlarmScheduler.system,
  ringer: AlarmRinger.system,
  exact: true,
  platformId: 'platform-$id',
  payload: payload,
  storedAt: DateTime.fromMillisecondsSinceEpoch(1234, isUtc: true),
  title: 'Alarm $id',
  body: 'Body',
  lastOutcome: lastOutcome,
  lastReason: lastReason,
  lastScheduledAt: lastScheduledAt ?? futureAt(10),
  lastConstraints: lastConstraints,
);

ScheduledAlarm systemAlarmFor(String id) => ScheduledAlarm(
  id: id,
  fireAt: futureAt(10),
  scheduler: AlarmScheduler.system,
  ringer: AlarmRinger.system,
  systemVerified: true,
  platformId: 'native-$id',
);
