/// 领域无关的设备内闹钟 / 提醒排程。
///
/// 把排程交给系统，逐条上报实际达成、降级原因与前提约束。
/// 做不到、难做到、尚未验证的部分见 `doc/limitations.md`。
library;

export 'src/models/alarm_authorization.dart';
export 'src/models/alarm_capabilities.dart';
export 'src/models/alarm_constraint.dart';
export 'src/models/alarm_environment.dart';
export 'src/models/alarm_event.dart';
export 'src/models/alarm_options.dart';
export 'src/models/alarm_request.dart';
export 'src/models/schedule_result.dart';
export 'src/models/scheduled_alarm.dart';
export 'src/models/sync_report.dart';
export 'src/platform/alarm_platform.dart';
export 'src/platform/method_channel_alarm.dart';
export 'src/store/alarm_store.dart';
export 'src/store/in_memory_alarm_store.dart';
export 'src/store/shared_preferences_alarm_store.dart';
export 'src/system_alarm.dart';
