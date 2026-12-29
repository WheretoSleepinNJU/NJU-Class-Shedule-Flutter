import '../models/alarm_capabilities.dart';
import '../models/alarm_request.dart';
import '../models/schedule_result.dart';
import '../models/scheduled_alarm.dart';
import '../models/sync_report.dart';
import '../platform/alarm_platform.dart';
import '../store/alarm_store.dart';

/// Applies the architecture contract's incremental desired-state diff.
class SyncEngine {
  const SyncEngine({required this.platform, required this.store});

  final AlarmPlatform platform;
  final AlarmStore store;

  Future<SyncReport> sync(List<AlarmRequest> desired) async {
    final caps = await platform.capabilities();
    final stored = await store.readAll();
    final initialSystem =
        caps.canQuery ? await platform.scheduled() : const <ScheduledAlarm>[];
    final systemById = <String, ScheduledAlarm>{
      for (final alarm in initialSystem) alarm.id: alarm,
    };
    final desiredById = <String, AlarmRequest>{
      for (final request in desired) request.id: request,
    };
    final resultById = <String, ScheduleResult>{};
    final cancelled = <String>[];
    final orphaned = <String>[];
    final cancelFailed = <String>[];
    final effectiveSystem = Map<String, ScheduledAlarm>.from(systemById);

    final now = DateTime.now();
    final validRequests = <AlarmRequest>[];
    for (final request in desiredById.values) {
      if (request.id.isEmpty) {
        resultById[request.id] = _notScheduled(
          request.id,
          caps,
          AlarmDegradeReason.invalidRequest,
        );
      } else if (!request.fireAt.isAfter(now)) {
        resultById[request.id] = _notScheduled(
          request.id,
          caps,
          AlarmDegradeReason.inThePast,
        );
      } else {
        validRequests.add(request);
      }
    }

    final retainedRequests = <AlarmRequest>[];
    final capacityPrunedIds = <String>{};
    final maxScheduled = caps.maxScheduled;
    if (maxScheduled == null || validRequests.length <= maxScheduled) {
      retainedRequests.addAll(validRequests);
    } else {
      final ordered = List<AlarmRequest>.of(validRequests)..sort(_requestOrder);
      retainedRequests.addAll(ordered.take(maxScheduled));
      final retainedIds = retainedRequests.map((request) => request.id).toSet();
      for (final request in validRequests) {
        if (!retainedIds.contains(request.id)) {
          capacityPrunedIds.add(request.id);
          resultById[request.id] = _notScheduled(
            request.id,
            caps,
            AlarmDegradeReason.capacityReached,
          );
        }
      }
    }

    // Cancel entries that no longer belong to the desired state, as well as
    // enumerable system entries whose local identity mapping was lost.
    final idsToCancel = <String, bool>{};
    for (final id in stored.keys) {
      if (!desiredById.containsKey(id) || capacityPrunedIds.contains(id)) {
        idsToCancel[id] = false;
      }
    }
    if (caps.canQuery) {
      for (final id in systemById.keys) {
        if (!stored.containsKey(id)) idsToCancel[id] = true;
      }
    }

    for (final entry in idsToCancel.entries) {
      final id = entry.key;
      final isOrphan = entry.value;
      final platformId = stored[id]?.platformId ?? systemById[id]?.platformId;
      try {
        final didCancel = await platform.cancel(id, platformId: platformId);
        if (didCancel) {
          await store.remove(id);
          effectiveSystem.remove(id);
          if (isOrphan) {
            orphaned.add(id);
          } else {
            cancelled.add(id);
          }
        } else {
          cancelFailed.add(id);
        }
      } catch (_) {
        cancelFailed.add(id);
      }
    }

    retainedRequests.sort(_requestOrder);
    for (final request in retainedRequests) {
      final oldRecord = stored[request.id];
      final systemExists =
          caps.canQuery
              ? systemById.containsKey(request.id)
              : oldRecord?.exists ?? false;
      final unchanged =
          oldRecord != null &&
          oldRecord.exists &&
          systemExists &&
          _requestMatchesStored(request, oldRecord);
      if (unchanged) {
        resultById[request.id] = _resultFromStored(request.id, oldRecord);
        continue;
      }

      try {
        final result = await platform.schedule(
          request,
          platformId: oldRecord?.platformId,
        );
        resultById[request.id] = result;
        if (result.exists) {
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
          effectiveSystem[request.id] = ScheduledAlarm(
            id: request.id,
            fireAt: result.scheduledAt ?? request.fireAt,
            scheduler: result.scheduler,
            ringer: result.ringer,
            exact: result.exact,
            systemVerified: caps.canQuery,
            payload: request.payload,
            platformId: result.platformId,
          );
        } else {
          await store.remove(request.id);
          effectiveSystem.remove(request.id);
        }
      } catch (_) {
        await store.remove(request.id);
        effectiveSystem.remove(request.id);
        resultById[request.id] = _notScheduled(
          request.id,
          caps,
          AlarmDegradeReason.platformError,
        );
      }
    }

    // Keep reports aligned with caller ordering while collapsing duplicate IDs
    // consistently with desiredById (the last request for an ID wins).
    final results = <ScheduleResult>[
      for (final id in desiredById.keys)
        resultById[id] ??
            _notScheduled(id, caps, AlarmDegradeReason.platformError),
    ];
    final knownRecords = await store.readAll();
    final existingRecords = knownRecords.values.where(
      (record) => record.exists,
    );
    final coveredUntil =
        caps.canQuery
            ? _latestFireAt(effectiveSystem.values.map((item) => item.fireAt))
            : _latestFireAt(existingRecords.map((item) => item.fireAt));

    return SyncReport(
      syncedAt: DateTime.now().toUtc(),
      results: results,
      cancelled: cancelled,
      orphaned: orphaned,
      cancelFailed: cancelFailed,
      scheduledCount:
          caps.canQuery ? effectiveSystem.length : existingRecords.length,
      capacity: caps.maxScheduled,
      coveredUntil: coveredUntil,
    );
  }
}

int _requestOrder(AlarmRequest a, AlarmRequest b) {
  final timeOrder = a.fireAt.compareTo(b.fireAt);
  return timeOrder != 0 ? timeOrder : a.id.compareTo(b.id);
}

bool _requestMatchesStored(AlarmRequest request, StoredAlarm stored) =>
    stored.fireAt.millisecondsSinceEpoch == request.fireAtEpochMillis &&
    stored.title == request.title &&
    stored.body == request.body &&
    stored.soundAsset == request.sound?.assetName &&
    stored.snoozeMillis == request.snooze?.inMilliseconds &&
    stored.fullScreen == request.fullScreen &&
    _deepEquals(stored.payload, request.payload);

ScheduleResult _resultFromStored(String id, StoredAlarm stored) =>
    ScheduleResult(
      id: id,
      outcome: stored.lastOutcome,
      scheduler: stored.scheduler,
      ringer: stored.ringer,
      scheduledAt: stored.lastScheduledAt,
      exact: stored.exact,
      reason: stored.lastReason,
      constraints: stored.lastConstraints,
      platformId: stored.platformId,
    );

ScheduleResult _notScheduled(
  String id,
  AlarmCapabilities caps,
  AlarmDegradeReason reason,
) => ScheduleResult(
  id: id,
  outcome: ScheduleOutcome.notScheduled,
  scheduler: caps.scheduler,
  ringer: caps.ringer,
  reason: reason,
);

DateTime? _latestFireAt(Iterable<DateTime> values) {
  DateTime? latest;
  for (final value in values) {
    if (latest == null || value.isAfter(latest)) latest = value;
  }
  return latest;
}

bool _deepEquals(Object? left, Object? right) {
  if (identical(left, right)) return true;
  if (left is Map && right is Map) {
    if (left.length != right.length) return false;
    for (final entry in left.entries) {
      if (!right.containsKey(entry.key) ||
          !_deepEquals(entry.value, right[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (left is List && right is List) {
    if (left.length != right.length) return false;
    for (var index = 0; index < left.length; index++) {
      if (!_deepEquals(left[index], right[index])) return false;
    }
    return true;
  }
  return left == right;
}
