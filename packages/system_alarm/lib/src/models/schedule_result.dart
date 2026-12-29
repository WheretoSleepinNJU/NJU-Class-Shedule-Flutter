import 'alarm_capabilities.dart';
import 'alarm_constraint.dart';

/// 单条排程的实际达成。
enum ScheduleOutcome {
  /// 系统里确实存在这条闹钟，且按请求语义工作。
  scheduled,

  /// 系统里存在这条闹钟，但行为被削弱（如退化为近似触发、仅通知）。
  degraded,

  /// 系统里**没有**这条闹钟。
  notScheduled,

  /// 当前平台 / 系统版本不支持。
  unsupported,
}

/// 降级或失败的原因。
enum AlarmDegradeReason {
  /// Android 无精确闹钟权限，退化为近似触发。
  inexactFallback,

  /// 达到平台排程上限（iOS `maximumLimitReached` / OHOS 配额）。
  capacityReached,

  /// OHOS `1700002`：无法区分"无权益 / 应用配额满 / 系统上限"。
  capacityOrEntitlementUnknown,

  /// 授权被拒。
  authorizationDenied,

  /// 只能以通知形式投递（iOS 15–25：静音模式下不响）。
  notificationOnly,

  /// 自定义铃声不可用，已退回系统默认。
  soundFallback,

  /// 宿主未完成必要配置（如 iOS 未注册 Alarm `ActivityConfiguration`）。
  hostNotConfigured,

  /// 请求本身无效（空 ID、非法字段）。
  invalidRequest,

  /// 触发时刻已经过去。
  inThePast,

  /// 平台返回了未归类的错误。
  platformError,
}

/// 一条排程的结果。**绝不把失败包装成 [ScheduleOutcome.scheduled]。**
class ScheduleResult {
  const ScheduleResult({
    required this.id,
    required this.outcome,
    required this.scheduler,
    required this.ringer,
    this.scheduledAt,
    this.exact = false,
    this.reason,
    this.constraints = const <AlarmConstraintState>[],
    this.platformId,
  });

  final String id;
  final ScheduleOutcome outcome;
  final AlarmScheduler scheduler;
  final AlarmRinger ringer;

  /// 实际生效时刻；`outcome` 为 notScheduled / unsupported 时为 null。
  final DateTime? scheduledAt;

  /// 是否精确触发（Android 退化为近似时为 false）。
  final bool exact;

  final AlarmDegradeReason? reason;

  /// 当前可判断的前提条件。
  final List<AlarmConstraintState> constraints;

  /// 平台侧身份，仅用于诊断。
  final String? platformId;

  /// 系统里是否真的存在这条闹钟。
  bool get exists =>
      outcome == ScheduleOutcome.scheduled || outcome == ScheduleOutcome.degraded;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ScheduleResult &&
          other.id == id &&
          other.outcome == outcome &&
          other.scheduler == scheduler &&
          other.ringer == ringer &&
          other.scheduledAt == scheduledAt &&
          other.exact == exact &&
          other.reason == reason &&
          _listEquals(other.constraints, constraints) &&
          other.platformId == platformId;

  @override
  int get hashCode => Object.hash(
        id,
        outcome,
        scheduler,
        ringer,
        scheduledAt,
        exact,
        reason,
        Object.hashAll(constraints),
        platformId,
      );
}

bool _listEquals(List<Object?> a, List<Object?> b) {
  if (identical(a, b)) return true;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
