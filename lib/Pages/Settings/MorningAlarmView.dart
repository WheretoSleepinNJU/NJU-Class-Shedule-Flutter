import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/alarm/morning_alarms.dart';
import '../../core/alarm/morning_plan.dart';

class MorningAlarmView extends StatefulWidget {
  const MorningAlarmView({super.key});

  @override
  State<MorningAlarmView> createState() => _MorningAlarmViewState();
}

class _MorningAlarmViewState extends State<MorningAlarmView> {
  final alarms = MorningAlarms.instance;
  bool busy = true;
  bool enabled = false;
  int minutes = 60;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await alarms.inspect();
    if (!mounted) return;
    setState(() {
      enabled = alarms.enabled;
      if (leadOptions.contains(alarms.lead)) minutes = alarms.lead!;
      busy = false;
    });
  }

  Future<void> _save() async {
    setState(() => busy = true);
    await alarms.save(enabled ? minutes : 0);
    if (!mounted) return;
    setState(() => busy = false);
    if (alarms.error == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(enabled ? '已同步早课提醒' : '已取消早课提醒')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('早课起床提醒')),
      body: SafeArea(
        child: ListenableBuilder(
          listenable: alarms,
          builder:
              (context, _) => ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                children: [
                  SwitchListTile.adaptive(
                    contentPadding: EdgeInsets.zero,
                    title: Text(alarms.notificationOnly ? '早课通知' : '起床闹钟'),
                    subtitle: const Text('跟随当前课表，周末也生效。中午 12 点前没有课就不提醒。'),
                    value: enabled,
                    onChanged: busy ? null : (v) => setState(() => enabled = v),
                  ),
                  if (alarms.notificationOnly)
                    Text(
                      '当前系统仅支持通知，静音或专注模式下可能不会响铃。',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (enabled)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('比第一节早课提前'),
                      trailing: DropdownButton<int>(
                        value: minutes,
                        items: [
                          for (final m in leadOptions)
                            DropdownMenuItem(value: m, child: Text('$m 分钟')),
                        ],
                        onChanged:
                            busy ? null : (v) => setState(() => minutes = v!),
                      ),
                    ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: busy ? null : _save,
                    child: Text(
                      busy
                          ? '同步中…'
                          : enabled
                          ? '保存并同步'
                          : '保存并关闭',
                    ),
                  ),
                  if (alarms.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        alarms.error!,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  const SizedBox(height: 24),
                  Text(
                    alarms.plannedThrough == null
                        ? '未来的早课提醒'
                        : '提醒计划至 ${DateFormat("M月d日").format(alarms.plannedThrough!)}',
                    style: theme.textTheme.titleMedium,
                  ),
                  if (!alarms.canQuery && alarms.upcoming.isNotEmpty)
                    const Text('下方为本机提交的计划，系统不提供闹钟列表核对。'),
                  const SizedBox(height: 8),
                  const Text(
                    '每次安排含今天在内的 $planningDays 天。请定期打开课表补充提醒，跨时区后也请重新打开。',
                  ),
                  if (!busy && alarms.error == null && alarms.upcoming.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(alarms.enabled ? '这段时间没有待提醒的早课' : '当前未开启'),
                    ),
                  for (final alarm in alarms.upcoming)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        DateFormat('M月d日').format(alarm.fireAt) +
                            '  周${"一二三四五六日"[alarm.fireAt.weekday - 1]}',
                      ),
                      subtitle: Text(alarm.body!),
                      trailing: Text(
                        DateFormat('HH:mm').format(alarm.fireAt),
                        style: theme.textTheme.titleLarge,
                      ),
                    ),
                ],
              ),
        ),
      ),
    );
  }
}
