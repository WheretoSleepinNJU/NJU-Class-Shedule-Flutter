# `system_alarm` 宿主集成清单

本文面向接入插件的 Flutter 宿主开发者，列出三端需要的宿主改动。勾选仅表示完成配置，不代表平台响铃行为已通过设备验收。

南哪入口为「设置 → 早课起床提醒」，默认关闭。主应用由 `lib/core/alarm/morning_alarms.dart` 独占插件的期望集合。其他功能不能直接调用同一个 `sync`，否则会互相取消。

`morning_plan.dart` 以当前教学周的周一为锚点，读取实际周次、星期和作息，按本地日期选取每天中午前最早的一节课。包含周末，忽略未排时间和空周次。默认提前 60 分钟，在选出首课后才排除已过的提醒。按上课日期生成稳定 ID，不把课程名称或地点写入系统闹钟。

每次同步覆盖含当天的 14 天。打开课表、回到前台、变更课表或修正周次时重新计算。必须定期打开应用补排。关闭请求优先持久化，确认取消成功后才清除设置。取消失败或排程不完整时，在设置入口显示错误。

## iOS

- [x] 在 Runner `Info.plist` 添加非空 `NSAlarmKitUsageDescription`，说明使用系统闹钟的原因。
- [x] 保留 `NSSupportsLiveActivities`。当前仓库 `ios/Runner/Info.plist` 已设置为 `true`。
- [ ] 将库提供的 `ios/Classes/HostIntegration/SystemAlarmLiveActivity.swift` 与 `SystemAlarmMetadata.swift` 加入相应 target：`SystemAlarmMetadata` 需要 **Runner 与 Widget Extension 都能编译**，`SystemAlarmLiveActivity` 加入 **Widget Extension**，并把 `SystemAlarmLiveActivity()` 注册进 Widget bundle。
  - 当前宿主有 `ScheduleWidgetExtension` 和 `ios/ScheduleWidget/` Live Activity。
  - `ScheduleWidget` 使用 Xcode synchronized group；把源文件放入该目录后，按项目配置无需另改 `pbxproj`。
- [ ] 初始化 `SystemAlarm` 时设置 `IosAlarmOptions(widgetExtensionRegistered: true)`，且仅在对应 Activity Configuration 确实已加入 Widget Extension 后设置。库无法探测这一点；未声明时 snooze 请求会降级为 `degraded(hostNotConfigured)`。
- [ ] 若使用 iOS 15–25 的通知后端，申请 **Time Sensitive Notifications entitlement**。
  - 该 entitlement 会影响**主应用**的 provisioning profile：签名 / 导出阶段会失败。`tool/ci/configure_signing.py` 只校验 Team 与 Bundle ID，**不会**预先发现缺失的 entitlement。
  - 只有当 Widget Extension target 也声明该 entitlement 时，才需要一并更新 `IOS_WIDGET_PROFILE_BASE64`。
- [x] **不要**添加 `com.apple.developer.alarmkit` entitlement。

当前宿主最低 iOS 版本为 15.0。iOS 26 AlarmKit 的授权与响铃行为仍需目标系统真机验收。

## Android

- [x] 在宿主 manifest 合并以下权限（按实际功能处理运行时授权 / 特殊访问）：

  ```xml
  <uses-permission android:name="android.permission.SCHEDULE_EXACT_ALARM" />
  <uses-permission android:name="android.permission.POST_NOTIFICATIONS" />
  <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED" />
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE" />
  <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK" />
  ```

- [x] 库已在 `android/` 提供 receiver / service / activity，由 Android manifest merger 合并进最终应用；宿主**不要**重复注册或另造冲突身份。
- [x] 精确闹钟访问使用系统设置页引导。用户返回 App 后，在 `onResume` 重新查询访问状态；精确权限撤销没有广播可依赖。
- [x] **不要**声明 `USE_EXACT_ALARM`。
- [ ] 若提高 `targetSdk` 至 34 或 35，重新检查 FGS 类型、全屏意图访问与 boot receiver 规则；target 35 + Android 15 的 boot receiver 不可直接启动 mediaPlayback FGS。
- [x] 是否使用 `setAlarmClock()`（显示为系统"下一闹钟"）由 `AndroidAlarmOptions.showAsSystemNextAlarm` 决定，默认 `true`。

主应用使用 compileSdk 36、targetSdk 33、minSdk 24。插件清单提供权限和组件。主应用设置 `requireExact: true`，未获精确权限时停止新排程，原生恢复同样遵守该选项。Android 无法枚举系统闹钟，页面展示的是本机提交的计划。

## OHOS

- [x] 在 `ohos/entry/src/main/module.json5` 的 Entry `requestPermissions` 中补充 `ohos.permission.PUBLISH_AGENT_REMINDER`。
- [ ] 在 AGC「开放能力管理」申请代理提醒能力。教育类应用的课程提醒是官方列出的可申请场景；审批反馈时间为 **8 个工作日**，但这不构成端到端排程 / 响铃 SLA。
- [ ] 审批通过后，在 AGC 启用对应能力。
- [ ] 能力启用后重新生成 Profile，并由宿主手动签名；未更新 Profile 的包不代表已携带新权益。
- [x] 调用 `notificationManager.requestEnableNotification` 时传入前台 `UIAbilityContext`。
- [ ] 检查目标设备系统 API：API 19 及以下设备上新批的代理提醒权益不生效。
- [x] 响铃时长与自定义铃声由 `OhosAlarmOptions(ringDurationSeconds, customRingUri)` 控制（`0` = 跟随系统通知铃声；`customRingUri` 的 `resource://RAWFILE/...` 是社区写法，**需真机确认**）。

当前宿主 `compatibleSdkVersion` 为 `5.0.0(12)`、`targetSdkVersion` 为 `6.0.0(20)`；仓库当前配置指向本机签名材料，不能据此推断 AGC 权益已配置。

## 通用与 CI

- [x] 平台行为选项一律通过 `SystemAlarmOptions` 传给库（库内部走 `configure` 通道方法），宿主**不需要**为选项修改 `Info.plist` 或 manifest。
- [x] 接入依赖会改动根 `pubspec.lock`；提交时将依赖解析结果一并纳入变更评审。
- [ ] 仓库 CI 使用固定 Flutter 工具链、`flutter pub get --enforce-lockfile`，并用 `git diff --exit-code` 检查 `pubspec.lock`（iOS 还检查 `ios/Podfile.lock`）不漂移。不要用未锁定的全局 Flutter / FVM 版本解析后提交。
- [ ] 根 CI 当前执行根目录 `flutter test`，不覆盖 `packages/system_alarm/test/`。接入时需在 CI 中增加插件包测试步骤。
- [ ] 即使构建成功，也需按 [`verification.md`](verification.md) 在目标真机验收系统授权、锁屏响铃、重启与厂商行为。
