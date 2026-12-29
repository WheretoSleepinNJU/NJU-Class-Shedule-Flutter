// system_alarm 最小验证台。
//
// 只做三件事：
// 1. 选一个绝对时刻（+10s / +30s / +1m / +5m 或系统时间选择器）；
// 2. 调库的每一个方法；
// 3. 把**每次调用的完整返回值**按 JSON 原样打出来，事件流与环境流也进来。
//
// 这里不写业务，不做美化，只求"看到接口到底返回了什么"。
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:system_alarm/system_alarm.dart';

void main() {
  runApp(const MvpApp());
}

class MvpApp extends StatefulWidget {
  const MvpApp({super.key});

  @override
  State<MvpApp> createState() => _MvpAppState();
}

class _MvpAppState extends State<MvpApp> {
  late final SystemAlarm _alarm;
  final List<_Entry> _entries = <_Entry>[];

  StreamSubscription<AlarmEvent>? _eventSub;
  StreamSubscription<AlarmEnvironmentKind>? _envSub;

  DateTime _fireAt = DateTime.now().add(const Duration(seconds: 10));
  String _requestId = 'mvp-1';
  int _counter = 0;
  bool _busy = false;
  bool _withSnooze = true;

  static const JsonEncoder _json = JsonEncoder.withIndent('  ');

  /// 自动走查开关，全部走 `--dart-define`。
  ///
  /// 注意：iOS 上 Dart 侧**读不到**进程环境变量（`Platform.environment` 为空），
  /// 所以不能用 `SIMCTL_CHILD_*` 控制 Dart 行为；`simctl` 手动启动时改用
  /// `xcodebuild DART_DEFINES=...` 重新构建。
  static const bool _autoRunEnabled = bool.fromEnvironment('MVP_AUTORUN');
  static const bool _requestAuthInAutoRun =
      bool.fromEnvironment('MVP_REQUEST_AUTH');
  static const bool _keepAlarmInAutoRun =
      bool.fromEnvironment('MVP_KEEP_ALARM');

  void _autoRunRecord(String line) {
    // iOS 上 Dart 的 print 会进系统日志（`log show --predicate 'process == "Runner"'`
    // 可读），Android 进 logcat；不额外落盘。
    debugPrint(line);
  }

  @override
  void initState() {
    super.initState();
    _alarm = SystemAlarm(store: SharedPreferencesAlarmStore());
    _eventSub = _alarm.events.listen((event) {
      _push('event', dumpEvent(event));
    });
    _envSub = _alarm.environment.listen((kind) {
      _push('environment', <String, Object?>{'kind': kind.name});
    });
    _push('app', <String, Object?>{
      'ready': true,
      'platform': defaultTargetPlatform.name,
      'note': '每次调用都会打印完整返回值',
    });
    if (_autoRunEnabled) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _autoRun());
    }
  }

  /// 无 GUI 时的自动走查：只按顺序调接口，把结果原样打到日志。
  /// 不判断成功失败，不重试，不做任何"美化"。
  Future<void> _autoRun() async {
    Future<void> step(
      String label,
      Future<Map<String, Object?>> Function() action,
    ) async {
      Map<String, Object?> body;
      try {
        body = <String, Object?>{'ok': true, 'result': await action()};
      } catch (error) {
        body = <String, Object?>{
          'ok': false,
          'error': <String, Object?>{
            'type': error.runtimeType.toString(),
            'message': '$error',
          },
        };
      }
      _push(label, body);
      _autoRunRecord('=== MVP $label ===\n${_json.convert(body)}\n=== end $label ===');
    }

    // 前面的交互式授权可能耗掉几秒，这里重设一个足够远的绝对时刻，
    // 避免"请求时间已过"掩盖真正的排程结果。
    _fireAt = DateTime.now()
        .add(Duration(seconds: _keepAlarmInAutoRun ? 30 : 90));

    await step('capabilities',
        () async => dumpCapabilities(await _alarm.capabilities()));
    await step(
      'authorizations',
      () async => <String, Object?>{
        'items':
            (await _alarm.authorizations()).map(dumpAuthorization).toList(),
      },
    );
    if (_requestAuthInAutoRun) {
      await step(
        'requestAuthorization(notifications)',
        () async => dumpAuthorization(await _alarm
            .requestAuthorization(AlarmAuthorizationKind.notifications)
            .timeout(const Duration(seconds: 6), onTimeout: () {
          throw StateError('requestAuthorization 未在 6s 内返回（交互式弹窗未处理）');
        })),
      );
    } else {
      await step(
        'requestAuthorization(notifications)',
        () async => <String, Object?>{
          'skipped': true,
          'reason': '未启用 MVP_REQUEST_AUTH；无 GUI 环境下弹窗无法应答',
        },
      );
    }
    final request = _request();
    await step(
      'schedule',
      () async => <String, Object?>{
        'request': dumpRequest(request),
        'result': dumpResult(await _alarm.schedule(request)),
      },
    );
    await step(
      'scheduled',
      () async => <String, Object?>{
        'items': (await _alarm.scheduled()).map(dumpScheduled).toList(),
      },
    );
    await step('coverage', () async => dumpReport(await _alarm.coverage()));
    if (_keepAlarmInAutoRun) {
      // 等闹钟真正过点，再看系统侧还剩什么：一次性通知触发后应从 pending 消失。
      final wait = _fireAt.difference(DateTime.now()) +
          const Duration(seconds: 15);
      if (!wait.isNegative) {
        await Future<void>.delayed(wait);
      }
      await step(
        'scheduled(after fireTime)',
        () async => <String, Object?>{
          'now': DateTime.now().toIso8601String(),
          'fireAt': _fireAt.toIso8601String(),
          'items': (await _alarm.scheduled()).map(dumpScheduled).toList(),
        },
      );
      await step(
          'coverage(after fireTime)',
          () async => dumpReport(await _alarm.coverage()));
    }
    await step(
      'sync(cancel all)',
      () async => dumpReport(await _alarm.sync(const <AlarmRequest>[])),
    );
    await step(
      'scheduled(after cancel)',
      () async => <String, Object?>{
        'items': (await _alarm.scheduled()).map(dumpScheduled).toList(),
      },
    );
    _push('app', <String, Object?>{'autorun': 'done'});
    _autoRunRecord('=== MVP autorun done ===');
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _envSub?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------- logging

  void _push(String source, Object? body) {
    final entry = _Entry(source: source, at: DateTime.now(), body: body);
    if (!mounted) {
      _entries.insert(0, entry);
      return;
    }
    setState(() => _entries.insert(0, entry));
  }

  Future<void> _run(
    String label,
    Future<Map<String, Object?>> Function() action,
  ) async {
    setState(() => _busy = true);
    try {
      final result = await action();
      _push(label, <String, Object?>{'ok': true, 'result': result});
    } catch (error, stack) {
      _push(label, <String, Object?>{
        'ok': false,
        'error': <String, Object?>{
          'type': error.runtimeType.toString(),
          'message': '$error',
          'stack': stack
              .toString()
              .split('\n')
              .take(8)
              .join('\n'),
        },
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ------------------------------------------------------------------ time

  void _bump(Duration delta) {
    setState(() => _fireAt = DateTime.now().add(delta));
  }

  Future<void> _pickClockTime() async {
    final now = DateTime.now();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_fireAt),
    );
    if (picked == null) return;
    var candidate = DateTime(
      now.year,
      now.month,
      now.day,
      picked.hour,
      picked.minute,
    );
    if (!candidate.isAfter(now)) {
      candidate = candidate.add(const Duration(days: 1));
    }
    setState(() => _fireAt = candidate);
  }

  AlarmRequest _request({Duration? snooze = const Duration(minutes: 1)}) {
    return AlarmRequest(
      id: _requestId,
      fireAt: _fireAt,
      title: 'MVP 闹钟 #$_counter',
      body: 'system_alarm 最小验证',
      sound: const AlarmSound.systemDefault(),
      snooze: _withSnooze ? (snooze ?? const Duration(minutes: 1)) : null,
      fullScreen: true,
      payload: <String, Object?>{'counter': _counter},
    );
  }

  // ------------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
        useMaterial3: true,
      ),
      home: Scaffold(
        appBar: AppBar(
          title: const Text('system_alarm MVP'),
          actions: <Widget>[
            IconButton(
              tooltip: '清空日志',
              onPressed: _entries.isEmpty
                  ? null
                  : () => setState(_entries.clear),
              icon: const Icon(Icons.delete_outline),
            ),
          ],
        ),
        body: SafeArea(
          child: CustomScrollView(
            slivers: <Widget>[
              SliverToBoxAdapter(child: _timeCard(context)),
              SliverToBoxAdapter(child: _actionCard(context)),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(
                    children: <Widget>[
                      Text('返回值 / 事件流',
                          style: Theme.of(context).textTheme.titleSmall),
                      const Spacer(),
                      Text('${_entries.length} 条',
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
              ),
              SliverList.separated(
                itemCount: _entries.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _logCard(context, _entries[index]),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 32)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _timeCard(BuildContext context) {
    final remaining = _fireAt.difference(DateTime.now());
    final style = Theme.of(context).textTheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(Icons.alarm, color: Theme.of(context).colorScheme.primary),
                const SizedBox(width: 8),
                Text('触发时刻（绝对）', style: style.titleSmall),
                const Spacer(),
                Text(
                  remaining.isNegative
                      ? '已过期 ${(-remaining).inSeconds}s'
                      : '还有 ${_fmtRemaining(remaining)}',
                  style: style.bodySmall,
                ),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: _busy ? null : _pickClockTime,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: <Widget>[
                    Text(_fmtDateTime(_fireAt), style: style.headlineSmall),
                    const SizedBox(width: 8),
                    const Icon(Icons.edit_calendar, size: 18),
                  ],
                ),
              ),
            ),
            Text(
              'epochMillis ${_fireAt.millisecondsSinceEpoch} · '
              'UTC ${_fireAt.toUtc().toIso8601String()}',
              style: style.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: <Widget>[
                for (final entry in <String, Duration>{
                  '+10s': const Duration(seconds: 10),
                  '+30s': const Duration(seconds: 30),
                  '+1m': const Duration(minutes: 1),
                  '+5m': const Duration(minutes: 5),
                  '+1h': const Duration(hours: 1),
                }.entries)
                  ActionChip(
                    label: Text(entry.key),
                    onPressed: _busy ? null : () => _bump(entry.value),
                  ),
                ActionChip(
                  avatar: const Icon(Icons.schedule, size: 16),
                  label: const Text('选具体时间'),
                  onPressed: _busy ? null : _pickClockTime,
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Expanded(
                  child: TextFormField(
                    initialValue: _requestId,
                    decoration: const InputDecoration(
                      labelText: '逻辑 ID（同 ID 重复排程 = 更新）',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (value) => _requestId = value.trim(),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('payload #$_counter'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _actionCard(BuildContext context) {
    Widget button(String label, Future<void> Function() onPressed) {
      return FilledButton.tonal(
        onPressed: _busy ? null : () {
          _counter++;
          onPressed();
        },
        child: Text(label),
      );
    }

    return Card(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('调用接口（每次都会打印完整返回值）',
                style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                button('capabilities()', () async {
                  await _run('capabilities',
                      () async => dumpCapabilities(await _alarm.capabilities()));
                }),
                button('authorizations()', () async {
                  await _run(
                    'authorizations',
                    () async => <String, Object?>{
                      'items': (await _alarm.authorizations())
                          .map(dumpAuthorization)
                          .toList(),
                    },
                  );
                }),
                // 授权类型随平台/系统版本不同（iOS 26 是 alarmKit，iOS 18 是
                // notifications），所以按 authorizations() 报告的类型逐个请求，
                // 避免在验证台上点错 kind 得到参数错误。
                button('requestAuthorization(按报告类型)', () async {
                  await _run('requestAuthorization', () async {
                    final declared = await _alarm.authorizations();
                    final results = <String, Object?>{};
                    for (final authorization in declared) {
                      if (!authorization.canRequest) {
                        results[authorization.kind.name] = <String, Object?>{
                          'skipped': true,
                          'status': authorization.status.name,
                          'reason': 'canRequest=false，只能去设置页',
                        };
                        continue;
                      }
                      try {
                        results[authorization.kind.name] = dumpAuthorization(
                          await _alarm.requestAuthorization(authorization.kind),
                        );
                      } catch (error) {
                        results[authorization.kind.name] = <String, Object?>{
                          'failed': error.runtimeType.toString(),
                          'message': '$error',
                        };
                      }
                    }
                    return results;
                  });
                }),
                button('openSettings(第一个类型)', () async {
                  await _run('openSettings', () async {
                    final declared = await _alarm.authorizations();
                    if (declared.isEmpty) {
                      return <String, Object?>{'opened': false, 'reason': '无授权类型'};
                    }
                    final kind = declared.first.kind;
                    await _alarm.openSettings(kind);
                    return <String, Object?>{
                      'opened': true,
                      'kind': kind.name,
                    };
                  });
                }),
                button('schedule(request)', () async {
                  final request = _request();
                  await _run(
                    'schedule',
                    () async => <String, Object?>{
                      'request': dumpRequest(request),
                      'result': dumpResult(await _alarm.schedule(request)),
                    },
                  );
                }),
                button('sync([request])', () async {
                  final request = _request();
                  await _run(
                    'sync',
                    () async => <String, Object?>{
                      'desired': <Object?>[dumpRequest(request)],
                      'report': dumpReport(await _alarm.sync(<AlarmRequest>[request])),
                    },
                  );
                }),
                button('sync([]) 取消全部', () async {
                  await _run(
                    'sync(cancel)',
                    () async => dumpReport(await _alarm.sync(const <AlarmRequest>[])),
                  );
                }),
                button('scheduled()', () async {
                  await _run(
                    'scheduled',
                    () async => <String, Object?>{
                      'items': (await _alarm.scheduled())
                          .map(dumpScheduled)
                          .toList(),
                    },
                  );
                }),
                button('coverage()', () async {
                  await _run('coverage',
                      () async => dumpReport(await _alarm.coverage()));
                }),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                Switch(
                  value: _withSnooze,
                  onChanged: _busy
                      ? null
                      : (value) => setState(() => _withSnooze = value),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    _withSnooze
                        ? 'snooze = 1m（iOS AlarmKit 需要 Widget Extension，未配时会是 hostNotConfigured）'
                        : 'snooze = null（iOS AlarmKit 只看排程本身）',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            Text(
              '当前请求：id=$_requestId · fireAt=${_fmtDateTime(_fireAt)} · '
              'fullScreen=true · payload={counter: $_counter}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _logCard(BuildContext context, _Entry entry) {
    final body = entry.body;
    final failed = body is Map<String, Object?> && body['ok'] == false;
    final color = failed
        ? Colors.red.shade700
        : switch (entry.source) {
            'event' => Colors.blue.shade700,
            'environment' => Colors.purple.shade700,
            'app' => Colors.grey.shade700,
            _ => Colors.green.shade800,
          };
    final text = _json.convert(body);
    return Container(
      decoration: BoxDecoration(
        border: Border(left: BorderSide(color: color, width: 3)),
        color: color.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(4),
      ),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                entry.source,
                style: TextStyle(
                  color: color,
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                ),
              ),
              const Spacer(),
              Text(
                _fmtTime(entry.at),
                style: Theme.of(context).textTheme.labelSmall,
              ),
              const SizedBox(width: 8),
              SizedBox(
                height: 24,
                width: 24,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 16,
                  tooltip: '复制 JSON',
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: text));
                    ScaffoldMessenger.of(context)
                      ..hideCurrentSnackBar()
                      ..showSnackBar(
                        SnackBar(
                          duration: const Duration(seconds: 1),
                          content: Text('已复制 ${text.length} 字符'),
                        ),
                      );
                  },
                  icon: const Icon(Icons.copy_all),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            text,
            style: const TextStyle(
              fontFamily: 'Menlo',
              fontFamilyFallback: <String>['monospace', 'Courier'],
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }
}

// -------------------------------------------------------------------- dump

Map<String, Object?> dumpCapabilities(AlarmCapabilities c) => <String, Object?>{
      'scheduler': c.scheduler.name,
      'ringer': c.ringer.name,
      'canSnooze': c.canSnooze,
      'canCustomSound': c.canCustomSound,
      'canFullScreen': c.canFullScreen,
      'canQuery': c.canQuery,
      'canCancel': c.canCancel,
      'canDetectFired': c.canDetectFired,
      'maxScheduled': c.maxScheduled,
      'maxSoundLengthMillis': c.maxSoundLength?.inMilliseconds,
      'requiresWidgetExtension': c.requiresWidgetExtension,
      'requiresHostEntitlement': c.requiresHostEntitlement,
      'canDetectSilentSwitch': c.canDetectSilentSwitch,
      'canDetectAlarmVolume': c.canDetectAlarmVolume,
    };

Map<String, Object?> dumpAuthorization(AlarmAuthorization a) =>
    <String, Object?>{
      'kind': a.kind.name,
      'status': a.status.name,
      'canRequest': a.canRequest,
      'hasSettingsPage': a.hasSettingsPage,
    };

Map<String, Object?> dumpRequest(AlarmRequest r) => <String, Object?>{
      'id': r.id,
      'fireAt': r.fireAt.toIso8601String(),
      'fireAtEpochMillis': r.fireAtEpochMillis,
      'title': r.title,
      'body': r.body,
      'sound': r.sound?.assetName ?? '<system default>',
      'snoozeMillis': r.snooze?.inMilliseconds,
      'fullScreen': r.fullScreen,
      'payload': r.payload,
    };

Map<String, Object?> dumpResult(ScheduleResult r) => <String, Object?>{
      'id': r.id,
      'outcome': r.outcome.name,
      'scheduler': r.scheduler.name,
      'ringer': r.ringer.name,
      'scheduledAt': r.scheduledAt?.toIso8601String(),
      'exact': r.exact,
      'reason': r.reason?.name,
      'platformId': r.platformId,
      'constraints': r.constraints
          .map((AlarmConstraintState c) => <String, Object?>{
                'kind': c.kind.name,
                'detectable': c.detectable,
                'satisfied': c.satisfied,
                'detail': c.detail,
              })
          .toList(),
    };

Map<String, Object?> dumpReport(SyncReport r) => <String, Object?>{
      'syncedAt': r.syncedAt.toIso8601String(),
      'results': r.results.map(dumpResult).toList(),
      'cancelled': r.cancelled,
      'orphaned': r.orphaned,
      'cancelFailed': r.cancelFailed,
      'scheduledCount': r.scheduledCount,
      'capacity': r.capacity,
      'coveredUntil': r.coveredUntil?.toIso8601String(),
    };

Map<String, Object?> dumpScheduled(ScheduledAlarm a) => <String, Object?>{
      'id': a.id,
      'fireAt': a.fireAt.toIso8601String(),
      'fireAtEpochMillis': a.fireAt.millisecondsSinceEpoch,
      'scheduler': a.scheduler.name,
      'ringer': a.ringer.name,
      'exact': a.exact,
      'systemVerified': a.systemVerified,
      'platformId': a.platformId,
      'payload': a.payload,
    };

Map<String, Object?> dumpEvent(AlarmEvent e) => <String, Object?>{
      'id': e.id,
      'kind': e.kind.name,
      'reliability': e.reliability.name,
      'at': e.at.toIso8601String(),
      'message': e.message,
      'payload': e.payload,
    };

// -------------------------------------------------------------------- misc

String _fmtTime(DateTime t) =>
    '${_p(t.hour)}:${_p(t.minute)}:${_p(t.second)}.${_p3(t.millisecond)}';

String _fmtDateTime(DateTime t) =>
    '${t.year}-${_p(t.month)}-${_p(t.day)} ${_fmtTime(t)}';

String _fmtRemaining(Duration d) {
  if (d.inMinutes >= 1) return '${d.inMinutes}m${d.inSeconds % 60}s';
  return '${d.inSeconds}s';
}

String _p(int v) => v.toString().padLeft(2, '0');

String _p3(int v) => v.toString().padLeft(3, '0');

class _Entry {
  _Entry({required this.source, required this.at, required this.body});

  final String source;
  final DateTime at;
  final Object? body;
}
