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
import 'store/alarm_store.dart';
import 'system_alarm_impl.dart';

/// 领域无关的设备内闹钟排程。
///
/// 核心约定：
/// - **只认绝对时刻**：不做时区语义，设备时区变化不会移动已排程闹钟。
/// - **ID 由调用方给**：库负责逻辑 ID ↔ 平台身份的映射与持久化。
/// - **结果四态**：绝不把"没排上"包装成"已排程"。
/// - **不产出文案**：只上报结构化事实，措辞由调用方决定。
/// - **事件不可靠**：没收到事件 ≠ 没响。
abstract class SystemAlarm {
  /// [platform] 仅用于测试注入；生产环境留空。
  factory SystemAlarm({
    required AlarmStore store,
    SystemAlarmOptions options = const SystemAlarmOptions(),
    AlarmPlatform? platform,
  }) =>
      SystemAlarmImpl(store: store, options: options, platform: platform);

  /// 平台后端的静态能力。
  Future<AlarmCapabilities> capabilities();

  /// 当前各项授权状态。
  Future<List<AlarmAuthorization>> authorizations();

  /// 发起授权请求（可能只是打开系统设置页）。
  Future<AlarmAuthorization> requestAuthorization(AlarmAuthorizationKind kind);

  /// 跳转到对应授权的系统设置页。
  Future<void> openSettings(AlarmAuthorizationKind kind);

  /// 排程或更新一条闹钟。
  Future<ScheduleResult> schedule(AlarmRequest request);

  /// 把系统状态对齐到 [desired]：只新增 / 更新 / 取消变化项，不清空重建。
  /// 单条失败不中止整批。孤儿（系统有、desired 无）主动取消。
  Future<SyncReport> sync(List<AlarmRequest> desired);

  /// 系统里当前存在的闹钟（当前状态，不是历史）。
  Future<List<ScheduledAlarm>> scheduled();

  /// 只读的覆盖报告：当前条数、容量、最晚触发时刻。
  Future<SyncReport> coverage();

  /// 来自平台的事件流，带可靠性分级。
  Stream<AlarmEvent> get events;

  /// 平台环境变化（时区、时间、重启、授权等）。
  Stream<AlarmEnvironmentKind> get environment;
}
