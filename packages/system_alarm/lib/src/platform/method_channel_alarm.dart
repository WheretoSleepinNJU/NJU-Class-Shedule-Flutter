import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/alarm_authorization.dart';
import '../models/alarm_capabilities.dart';
import '../models/alarm_constraint.dart';
import '../models/alarm_environment.dart';
import '../models/alarm_event.dart';
import '../models/alarm_options.dart';
import '../models/alarm_request.dart';
import '../models/schedule_result.dart';
import '../models/scheduled_alarm.dart';
import 'alarm_platform.dart';

/// MethodChannel/EventChannel implementation of [AlarmPlatform].
class MethodChannelAlarmPlatform extends AlarmPlatform {
  MethodChannelAlarmPlatform({
    MethodChannel? methodsChannel,
    EventChannel? eventsChannel,
    EventChannel? environmentChannel,
  }) : _methods = methodsChannel ?? const MethodChannel('system_alarm/methods'),
       _eventsChannel =
           eventsChannel ?? const EventChannel('system_alarm/events'),
       _environmentChannel =
           environmentChannel ?? const EventChannel('system_alarm/environment');

  final MethodChannel _methods;
  final EventChannel _eventsChannel;
  final EventChannel _environmentChannel;
  final Set<String> _seenEventKeys = <String>{};

  @override
  Future<void> configure(SystemAlarmOptions options) async {
    final value = await _methods.invokeMethod<Object?>(
      'configure',
      <String, Object?>{
        'ios': <String, Object?>{
          'widgetExtensionRegistered': options.ios.widgetExtensionRegistered,
        },
        'android': <String, Object?>{
          'showAsSystemNextAlarm': options.android.showAsSystemNextAlarm,
          if (options.android.requireExact) 'requireExact': true,
        },
        'ohos': <String, Object?>{
          'ringDurationSeconds': options.ohos.ringDurationSeconds,
          'customRingUri': options.ohos.customRingUri,
        },
      },
    );
    if (value != null) {
      throw const FormatException('configure must return null');
    }
  }

  late final Stream<AlarmEvent> _events =
      _eventsChannel
          .receiveBroadcastStream()
          .map<AlarmEvent>(_decodeEvent)
          .where(_isFirstEvent)
          .asBroadcastStream();

  late final Stream<AlarmEnvironmentKind> _environment = _environmentChannel
      .receiveBroadcastStream()
      .map((event) => _enumValue(AlarmEnvironmentKind.values, event));

  @override
  Future<AlarmCapabilities> capabilities() async {
    final map = _stringMap(
      await _methods.invokeMethod<Object?>('capabilities'),
    );
    return AlarmCapabilities(
      scheduler: _enumValue(AlarmScheduler.values, map['scheduler']),
      ringer: _enumValue(AlarmRinger.values, map['ringer']),
      canSnooze: _bool(map, 'canSnooze'),
      canCustomSound: _bool(map, 'canCustomSound'),
      canFullScreen: _bool(map, 'canFullScreen'),
      canQuery: _bool(map, 'canQuery'),
      canCancel: _bool(map, 'canCancel'),
      canDetectFired: _bool(map, 'canDetectFired'),
      maxScheduled: _nullableInt(map['maxScheduled']),
      maxSoundLength:
          _nullableInt(map['maxSoundLengthMillis']) == null
              ? null
              : Duration(
                milliseconds: _nullableInt(map['maxSoundLengthMillis'])!,
              ),
      requiresWidgetExtension: _bool(map, 'requiresWidgetExtension'),
      requiresHostEntitlement: _bool(map, 'requiresHostEntitlement'),
      canDetectSilentSwitch: _bool(map, 'canDetectSilentSwitch'),
      canDetectAlarmVolume: _bool(map, 'canDetectAlarmVolume'),
    );
  }

  @override
  Future<List<AlarmAuthorization>> authorizations() async {
    final value = await _methods.invokeMethod<Object?>('authorizations');
    if (value is! List) {
      throw const FormatException('authorizations must return a list');
    }
    return value
        .map((item) {
          final map = _stringMap(item);
          return AlarmAuthorization(
            kind: _enumValue(AlarmAuthorizationKind.values, map['kind']),
            status: _enumValue(AlarmAuthorizationStatus.values, map['status']),
            canRequest: _bool(map, 'canRequest'),
            hasSettingsPage: _bool(map, 'hasSettingsPage'),
          );
        })
        .toList(growable: false);
  }

  @override
  Future<AlarmAuthorization> requestAuthorization(
    AlarmAuthorizationKind kind,
  ) async {
    final map = _stringMap(
      await _methods.invokeMethod<Object?>(
        'requestAuthorization',
        <String, Object?>{'kind': kind.name},
      ),
    );
    return AlarmAuthorization(
      kind: _enumValue(AlarmAuthorizationKind.values, map['kind']),
      status: _enumValue(AlarmAuthorizationStatus.values, map['status']),
      canRequest: _bool(map, 'canRequest'),
      hasSettingsPage: _bool(map, 'hasSettingsPage'),
    );
  }

  @override
  Future<void> openSettings(AlarmAuthorizationKind kind) async {
    final value = await _methods.invokeMethod<Object?>(
      'openSettings',
      <String, Object?>{'kind': kind.name},
    );
    if (value != null) {
      throw const FormatException('openSettings must return null');
    }
  }

  @override
  Future<ScheduleResult> schedule(
    AlarmRequest request, {
    String? platformId,
  }) async {
    final value = await _methods.invokeMethod<Object?>(
      'schedule',
      <String, Object?>{
        'request': _encodeRequest(request),
        'platformId': platformId,
      },
    );
    return _decodeScheduleResult(value);
  }

  @override
  Future<bool> cancel(String id, {String? platformId}) async {
    final value = await _methods.invokeMethod<Object?>(
      'cancel',
      <String, Object?>{'id': id, 'platformId': platformId},
    );
    if (value is! bool) throw const FormatException('cancel must return bool');
    return value;
  }

  @override
  Future<List<ScheduledAlarm>> scheduled() async {
    final value = await _methods.invokeMethod<Object?>('scheduled');
    if (value is! List) {
      throw const FormatException('scheduled must return a list');
    }
    return value
        .map((item) {
          final map = _stringMap(item);
          return ScheduledAlarm(
            id: _string(map, 'id'),
            fireAt: _dateTime(map['fireAtEpochMillis']),
            scheduler: _enumValue(AlarmScheduler.values, map['scheduler']),
            ringer: _enumValue(AlarmRinger.values, map['ringer']),
            exact: _bool(map, 'exact'),
            systemVerified: _bool(map, 'systemVerified'),
            payload: _stringMap(map['payload']),
            platformId: _nullableString(map['platformId']),
          );
        })
        .toList(growable: false);
  }

  @override
  Stream<AlarmEvent> get events => _events;

  @override
  Stream<AlarmEnvironmentKind> get environment => _environment;

  bool _isFirstEvent(AlarmEvent event) {
    final key = jsonEncode(<Object?>[
      event.id,
      event.kind.name,
      event.at.millisecondsSinceEpoch,
    ]);
    return _seenEventKeys.add(key);
  }
}

Map<String, Object?> _encodeRequest(AlarmRequest request) => <String, Object?>{
  'id': request.id,
  'fireAtEpochMillis': request.fireAtEpochMillis,
  'title': request.title,
  'body': request.body,
  'soundAsset': request.sound?.assetName,
  'snoozeMillis': request.snooze?.inMilliseconds,
  'fullScreen': request.fullScreen,
  'payload': request.payload,
};

ScheduleResult _decodeScheduleResult(Object? value) {
  final map = _stringMap(value);
  final constraintValue = map['constraints'];
  if (constraintValue is! List) {
    throw const FormatException('schedule constraints must be a list');
  }
  final constraints = constraintValue
      .map((item) {
        final constraint = _stringMap(item);
        final detectable = _bool(constraint, 'detectable');
        final satisfied = constraint['satisfied'];
        if (satisfied != null && satisfied is! bool) {
          throw const FormatException(
            'constraint satisfied must be bool or null',
          );
        }
        return AlarmConstraintState(
          kind: _enumValue(AlarmConstraintKind.values, constraint['kind']),
          detectable: detectable,
          satisfied: satisfied as bool?,
          detail: _nullableString(constraint['detail']),
        );
      })
      .toList(growable: false);

  final scheduledAt = map['scheduledAtEpochMillis'];
  return ScheduleResult(
    id: _string(map, 'id'),
    outcome: _enumValue(ScheduleOutcome.values, map['outcome']),
    scheduler: _enumValue(AlarmScheduler.values, map['scheduler']),
    ringer: _enumValue(AlarmRinger.values, map['ringer']),
    scheduledAt: scheduledAt == null ? null : _dateTime(scheduledAt),
    exact: _bool(map, 'exact'),
    reason:
        map['reason'] == null
            ? null
            : _enumValue(AlarmDegradeReason.values, map['reason']),
    constraints: constraints,
    platformId: _nullableString(map['platformId']),
  );
}

AlarmEvent _decodeEvent(Object? value) {
  final map = _stringMap(value);
  return AlarmEvent(
    id: _string(map, 'id'),
    kind: _enumValue(AlarmEventKind.values, map['kind']),
    reliability: _enumValue(AlarmEventReliability.values, map['reliability']),
    at: _dateTime(map['atEpochMillis']),
    payload: _stringMap(map['payload']),
    message: _nullableString(map['message']),
  );
}

Map<String, Object?> _stringMap(Object? value) {
  if (value is! Map) throw const FormatException('Expected a map');
  final result = <String, Object?>{};
  for (final entry in value.entries) {
    if (entry.key is! String) {
      throw const FormatException('Map keys must be strings');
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
