import '../models/alarm_authorization.dart';
import '../models/alarm_capabilities.dart';
import '../models/alarm_environment.dart';
import '../models/alarm_event.dart';
import '../models/alarm_options.dart';
import '../models/alarm_request.dart';
import '../models/schedule_result.dart';
import '../models/scheduled_alarm.dart';

/// 平台后端的低层接口。
///
/// [SystemAlarm] 在它之上叠加 store、diff 与对账。测试时注入假实现即可
/// 完全脱离设备验证 [SystemAlarm] 的行为。
abstract class AlarmPlatform {
  const AlarmPlatform();

  /// 下发平台行为选项。必须在任何其他调用之前完成，且可重复调用（幂等）。
  ///
  /// 这是选项到达原生的**唯一**途径：不要要求宿主改 Info.plist / manifest。
  Future<void> configure(SystemAlarmOptions options);

  Future<AlarmCapabilities> capabilities();

  Future<List<AlarmAuthorization>> authorizations();

  /// 发起授权请求。只应打开系统设置页或系统弹窗，不得伪装成"已授权"。
  Future<AlarmAuthorization> requestAuthorization(AlarmAuthorizationKind kind);

  /// 跳转到对应授权的系统设置页。
  Future<void> openSettings(AlarmAuthorizationKind kind);

  /// 排程或更新一条闹钟。
  ///
  /// [platformId] 为 store 中已记录的平台身份（更新时传入）；为 null 表示新建。
  /// 实现不得在平台侧真正排程失败时返回 `scheduled`。
  Future<ScheduleResult> schedule(AlarmRequest request, {String? platformId});

  /// 取消一条闹钟。返回平台侧是否确认已取消。
  Future<bool> cancel(String id, {String? platformId});

  /// 枚举系统里当前存在的闹钟。无法枚举的平台返回空列表并把
  /// [AlarmCapabilities.canQuery] 置为 false。
  Future<List<ScheduledAlarm>> scheduled();

  Stream<AlarmEvent> get events;

  Stream<AlarmEnvironmentKind> get environment;
}
