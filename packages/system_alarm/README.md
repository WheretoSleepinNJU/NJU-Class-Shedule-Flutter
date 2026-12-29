# `system_alarm`

`system_alarm` 是领域无关、完全在设备内运行且不依赖服务端的闹钟 / 提醒排程 API。

> **当前状态：** Dart 核心（`SystemAlarmImpl`、`sync` 引擎、`InMemoryAlarmStore` / `SharedPreferencesAlarmStore`）与 iOS / Android / OHOS 三端原生实现均已提供，包内有单元测试覆盖 sync 语义。
> **但三端都没有经过编译与真机验证**：本机无 iOS 设备、无 adb 设备、OHOS 无签名 profile。平台行为一律停在「未验证」档，详见 [`doc/verification.md`](doc/verification.md) 与 [`doc/limitations.md`](doc/limitations.md)。不要把下面的用法当作"已验证可用"。

## 快速开始

在仓库根目录的 `pubspec.yaml` 中添加 path 依赖：

```yaml
dependencies:
  system_alarm:
    path: packages/system_alarm
```

`AlarmStore` 由宿主注入。包内提供两种实现：

- `InMemoryAlarmStore` —— 演示与测试用，进程重启后映射丢失。
- `SharedPreferencesAlarmStore` —— 生产用，持久化逻辑 ID ↔ 平台身份、请求快照与上次结果快照。

也可以自己实现 `AlarmStore`（例如用 sqflite）；只实现这五个方法就够，**不需要**任何额外接口。

```dart
import 'package:system_alarm/system_alarm.dart';

Future<void> scheduleExample() async {
  final alarm = SystemAlarm(
    store: SharedPreferencesAlarmStore(),
    options: const SystemAlarmOptions(
      ios: IosAlarmOptions(widgetExtensionRegistered: true),
      android: AndroidAlarmOptions(showAsSystemNextAlarm: true),
      ohos: OhosAlarmOptions(ringDurationSeconds: 30),
    ),
  );

  final report = await alarm.sync([
    AlarmRequest(
      id: 'my-reminder', // 调用方提供并保持稳定
      fireAt: DateTime.now().add(const Duration(minutes: 5)), // 绝对时刻
      title: '提醒',
      body: '查看今天的安排',
    ),
  ]);

  for (final result in report.results) {
    // 按 outcome / reason 展示真实结果，不要把请求成功当作排程成功。
    print('${result.id}: ${result.outcome} (${result.reason})');
  }
}
```

`sync()` 按调用方提供的期望列表增量新增、更新和取消提醒；它不负责决定业务提醒，也不扩展重复规则。设备时区变化不会移动已排程的绝对时刻，宿主需要据 `environment` 变化重算并再次调用 `sync()`。

## 重要语义

- **库不保证闹钟一定响。** 系统授权、静音 / 勿扰、后台限制、厂商策略和设备状态都可能影响结果或呈现。
- 每条结果有四态：`scheduled`（按请求语义存在）、`degraded`（存在但行为降级）、`notScheduled`（不存在）和 `unsupported`（平台不支持）。只有前两态的 `exists` 为 `true`。
- 事件可靠性是 `confirmed`、`inferred` 或 `bestEffort`。没有收到事件不代表没有响；事件流不能用作业务账本。
- 授权状态 `unknown` 表示运行时无法判断，不等于已拒绝或已授权。OHOS 代理提醒权益就是此类情况。

## 宿主接入

三端分别需要宿主配置，完成依赖接入不代表平台权限或提醒能力已就绪：

- **iOS：** 配置非空 `NSAlarmKitUsageDescription`；若使用 snooze，把库提供的 Live Activity 源文件加入 Widget Extension target；按需申请 Time Sensitive Notifications entitlement。
- **Android：** 合并精确闹钟、通知、重启和前台服务权限；在前台引导用户授予精确闹钟访问，并在恢复前台时复查。
- **OHOS：** 声明代理提醒权限，并向 AGC 申请「开放能力管理」中的代理提醒能力；审批与签名配置需要宿主处理。

逐项配置与当前仓库宿主现状见 [`doc/host-integration.md`](doc/host-integration.md)，平台行为摘要见 [`doc/platforms.md`](doc/platforms.md)，验收矩阵见 [`doc/verification.md`](doc/verification.md)。能力边界与未验证事项见 [`doc/limitations.md`](doc/limitations.md)。
