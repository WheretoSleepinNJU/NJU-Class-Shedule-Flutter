# `system_alarm` limitations

> 做不到的、难做到的、尚未验证的，都写在这里。**不要在别的文档里把它们说成可行的。**
> 每条标证据档：
> - **契约** — 官方 API / 开发者文档承诺
> - **实现** — 当前 SDK 或 AOSP 源码行为，可能随版本变化
> - **经验** — 论坛 / 社区单点报告，**不是保证**
> - **未知** — 没有来源，只能真机实测

## A. 做不到（硬限制，不要设计绕它）

### iOS

| limitation | 档 | 可探测 | 能绕过吗 |
| --- | --- | --- | --- |
| AlarmKit 排程数量无公布数值，只有 `maximumLimitReached`；Apple DTS 明确"没有设定上限"，但设备资源可能施加限制 | 契约 | 仅错误码 | 否 |
| **同一 id 重复 `schedule` 时，若上一条仍处于 `alerting`，AlarmKit 抛 `AlarmServiceError(.invalidInput)`**（实测 iOS 26.4 模拟器）。库现在排程前先按 id 取消已存在的同 id 闹钟，再排；调用方无需自己先 cancel | 实测 | 库内已处理 | 库内先取消 |
| **响过的闹钟会一直留在 `AlarmManager.alarms` 里直到被 dismiss**，`state == .alerting`。把它算成"待触发"会让 `scheduled()` 与 `coverage().coveredUntil` 撒谎；库按 state 过滤 | 实测 | `Alarm.state` | 库内已过滤 |
| 硬件静音开关状态无公开 API（iOS 26 的 `AVAudioSession.isOutputMuted` 描述的是 app 音频会话输出静音，**不是**硬件开关） | 契约 | 否 | 否 |
| AlarmKit 无音量 API；`AVAudioSession.outputVolume` 不代表闹铃音量 | 契约 | 否 | 否 |
| `Alarm.Schedule.relative` 只有 `hour`/`minute` + `repeats`，**没有日期字段** ⇒ 任意未来日期只能用 `.fixed(Date)`，而 `fixed` 是绝对时刻、不跟随设备时区 | 契约（SDK） | — | 否 |
| 单条 schedule 无法表达"每个 weekday 不同时间"（`repeats: .weekly([Weekday])` 只能同时间多星期） | 契约（SDK） | — | 拆多条 |
| 自定义铃声无时长上限 / 循环保证（`AlertSound.named` 存在，但文档未承诺时长与循环） | 未知 | 否 | 退回系统默认 |
| 一次性 alarm 响铃 / 停止后从 daemon 消失；`alarms` 是当前状态、不是历史 | 契约 + 经验 | 部分 | 本地记账 + 启动对账 |
| `stopIntent` 可能不被调用（解锁态系统自动 dismiss / 上滑 Activity 时有报告未调用，DTS 要求提交复现） | 经验 | 否 | **不能承担不可丢失的业务写入** |
| 隐藏 App、或需要密码 / 生物识别才能启动的 App，闹钟当前会**静默失败**（DTS 答复） | 经验 | 否 | 否 |
| iOS 15–25 本地通知：64 条 pending 上限；Time Sensitive 穿透 Focus 与通知摘要但**不穿透静音开关**；自定义铃声必须 < 30 秒；需 Time Sensitive Notifications entitlement | 契约 | 部分 | 否 |
| **未授权时 `UNUserNotificationCenter.add` 会"假成功"**：回调无错，但系统不保留该 pending request（实测 iOS 18.2 模拟器，系统侧 pending 查询为 0）。只在 `authorized` / `provisional` / `ephemeral` 下才可能真正排上 | 实测 | `getPendingNotificationRequests` | 排程前查授权 + 排程后复查 |
| **App 处于前台时通知默认整条丢弃**（不弹横幅、不进通知中心、不响），必须实现 `willPresent` 才会呈现 | 实测 + 契约 | 否 | 库已内置 delegate 代理 |
| 通知档的触发精度到**秒**：`UNCalendarNotificationTrigger` 丢弃亚秒部分，`scheduled()` 回读的 `fireAt` 因此会被截断到整秒 | 实测 | — | 否 |
| 模拟器没有 AlarmKit 授权 / 锁屏响铃 / 音频行为的官方保证（有报告称 iOS 27 模拟器授权直接返回 `.denied`） | 经验 | — | 只能验编译 / UI / 基本排程 |
| `NSAlarmKitUsageDescription` 必须非空，否则无法排程；**不需要**任何 AlarmKit entitlement（`com.apple.developer.alarmkit` 是虚构的） | 契约 | — | — |

### Android

| limitation | 档 | 可探测 | 能绕过吗 |
| --- | --- | --- | --- |
| `setAlarmClock()` 不返回 ID，无法枚举 / 对账；`getNextAlarmClock()` 只给全局最近一条且**不证明归属** | 契约 | 否 | 自建稳定 PendingIntent 身份 |
| force-stop / hibernation 后不响；Android 15 起进入 stopped 状态会取消 App 全部 PendingIntent | 契约 | `ApplicationStartInfo.wasForceStopped()`（下次启动后） | 否 |
| 国产 ROM 的自启动 / 后台冻结 / 省电策略无通用绕过接口 | 经验 | 否 | 检测 + 品牌设置指引；**不要**把"关闭电池优化"当默认必需步骤 |
| 重启会清空全部 AlarmManager alarm；`BOOT_COMPLETED` 要求 App 至少被用户启动过一次 | 契约 | — | 自建持久化 + 幂等重建 |
| 精确闹钟权限**撤销没有广播**（只有授予有 `ACTION_SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED`）；撤销会停止 App 并取消未来 exact alarm | 契约 | `onResume` / 排程前复查 | 否 |
| Android 15 + target 35：boot receiver 不能直接启动 `mediaPlayback` FGS（抛 `ForegroundServiceStartNotAllowedException`） | 契约 | — | boot 只重排，响铃时再起服务 |
| "会不会响"无法可靠预判：`getCurrentInterruptionFilter()` 判断不了自定义 ZenPolicy；`CATEGORY_ALARM` 只影响通知过滤、不影响 App 自播音频；`STREAM_ALARM > 0` ≠ 可闻 | 契约 | 部分 | 否 |
| `POST_NOTIFICATIONS` 被拒时 FGS 仍可启动，但通知与全屏控件不在通知抽屉 | 契约 | 可探测 | 独立原生响铃界面 |
| 500/uid 是 AOSP 实现（`MAX_ALARMS_PER_UID`，DeviceConfig / OEM 可调），不是兼容性合同；超限抛 `IllegalStateException` | 实现 | 否 | 库自限排程数量并处理异常 |
| 委托系统时钟（`AlarmClock` Intent）：无日期字段、无 ID、无枚举、无法可靠撤销、后台启动 Activity 被拦 | 契约 | 否 | 只能做前台用户主动操作的辅助 |

### OHOS

| limitation | 档 | 可探测 | 能绕过吗 |
| --- | --- | --- | --- |
| 手机 / 平板 / PC 上代理提醒受 AGC「开放能力管理」管控；未获批等效配额 0（教育类 + 课程提醒是官方可申请场景，但仍须审核） | 契约 | 否 | Calendar Kit 兜底（**不保证闹钟式响铃 / 静音穿透**） |
| API 19 及以前设备上**新获批**的权益不生效（官方建议 HarmonyOS 6.0 / API 20+） | 契约 | — | 否 |
| 代理提醒权益状态运行时**不可探测**：没有公开查询 API；`1700002` 是"提醒数量超限"，权益缺失 / 应用配额 / 系统 12000 上限都会返回它；`isNotificationEnabled()` 查的是通知授权 | 契约 | 否 | 只能试发布 |
| 配额统计的是**有效 / 未过期**提醒：一次性提醒到点后未点 CLOSE 仍占配额；周期提醒无论是否点 CLOSE 都仍有效 | 契约 | `getAllValidReminders()` | 主动 `cancelReminder` |
| `updateReminder` 仅 API 20+，且只能更新"有效且尚未显示"的提醒 | 契约 | — | cancel + publish |
| `fixedTimeZone` 仅 API 26+；API 12 基线上改时区 / 手动改时间后的行为官方未明确 | 契约 + 未知 | 否 | 真机验证 |
| 长振动跟随 `ringDuration` 仅 API 26+；`ReminderRequest` 没有 `vibrationPattern` 字段，API 12 不能配振动节奏 | 契约 | — | 否 |
| 公开 API 的按钮只有 `CLOSE` / `SNOOZE`（最多两个）；`CUSTOM` 只在系统 API 变体中 | 契约 | — | 否 |
| `subscribeReminderState` 仅 API 23+；API 12 无按钮点击回调。库直接调用该符号、不做运行时探测（ArkTS 严格模式禁止把命名空间当值用），因此**编译用的 SDK 必须声明 API 23+ 符号**；本仓库固定的引擎已要求 API 26 | 契约 + 实现 | — | 启动对账 |
| 官方**没有**准点误差 / 重启后保留 / 卸载或清数据后保留的 SLA | 未知 | 否 | **不得宣传"准时"** |
| `customRingUri` 的 `resource://RAWFILE/...` 是社区写法，未经一手来源确认；`slotType` 是通知渠道分类、不构成发声保证；论坛称系统静音模式下代理提醒不播声 | 经验 | 否 | 真机验证 |
| 没有不经审批的等效定时方案：`notificationManager.publish()` 的 `deliveryTime` 是系统生成的；社区插件的 HarmonyOS 定时路径同样走 `reminderAgentManager` | 契约 | — | Calendar Kit |

## B. 难做到（能做，但代价或可靠性差）

1. **三端同一语义做不到。** 只能承诺同一套接口 + 逐条降级 + 如实上报。
2. **环境事件三端不齐。** iOS 永不提供 `bootCompleted` / `packageReplaced` / `forceStoppedSuspected`；OHOS 的 `bootCompleted` 仅系统应用可订阅、`packageReplaced` 事件标为预留暂不支持、`forceStoppedSuspected` 无可靠 API；OHOS 的动态公共事件订阅**只在插件进程存活期间有效**。可用性矩阵见 [`architecture.md`](architecture.md) §7。**调用方必须在启动 / 回前台时无条件重新 `sync()`，不能只靠环境事件触发。**
3. **滚动窗口只能靠打开 App 补。** 无服务端；宿主目前零后台执行能力（iOS 无 `UIBackgroundModes`、Android 无 WorkManager、OHOS 无 workScheduler）。`BGAppRefreshTask` / WorkManager 只能作为 best-effort，不能承诺。
3. **重装 / 本地数据重置后无法保证完全对账。** iOS 一次性 alarm 已从 daemon 消失、Android 无法枚举、OHOS 可用 `getAllValidReminders()` 枚举。策略：store 为空时"能枚举的尽量取消 + 全部重排"，并在 `SyncReport` 里体现。
4. **Android 增量取消必须自建 PendingIntent 身份**（`action` + `data` + 稳定 `requestCode`）。
5. **事件流三端无法统一**，只能做可靠性分级（见 `architecture.md` §7）。
6. **业务侧变更无法在 App 未打开时作废已排闹钟。** 例如调休、停课、改期——库只能等调用方下次 `sync()`。
7. **OHOS 30 条配额下批量重排代价高**，且已响未关的提醒继续占配额。
8. **铃声素材三端差异大**：iOS 15–25 < 30 秒、iOS AlarmKit 无公布上限、OHOS 需 rawfile、Android 由 App 播放。需要素材目录 + 许可证 + 回退策略。
9. **排程时无法发现的铃声问题无法追溯。** Android 只能在排程时做"资源是否可打开"的预检；解码 / 播放失败只能到响铃时才发现，此时**无法修改已返回的 `ScheduleResult`**，只能发带原始诊断的 `error` 事件并退回系统默认音。调用方不能假设"排程返回 `scheduled`"就等于铃声一定能播。
10. **`configure` 变更不追溯已排程闹钟。** 选项只影响之后的排程与恢复；要让既有闹钟按新选项生效，调用方必须自己重新 `sync()`。

## C. 必须真机验证，而当前环境验证不了

**现状：本地无 iOS 设备、无 adb 设备、OHOS 无签名 profile（`ohos/build-profile.json5` 指向另一台机器的 `~/.ohos`）。** 因此下列全部停在"未验证"档，代码只保证能编译 + 逻辑自洽。

- **iOS**：AlarmKit 真实配额边界；锁屏 / 静音 / Focus 实测；26.0 与 26.1+ 行为差异；`stopIntent` 缺失复现；强退 / 重启后保留；隐藏 App 静默失败；自定义铃声时长与循环
- **Android**：Pixel / Samsung / 小米 HyperOS 上的 force-stop、后台冻结、boot receiver、全屏意图、Doze；targetSdk 33 / 34 / 35 差异
- **OHOS**：AGC 审批结果；`customRingUri` 实际写法；静音行为；真实配额是 30 还是 64；重启后是否保留；改时区行为；API 12 / 20 / 26 差异

## D. 本仓库（宿主）特有

- 目标 SDK 组合：iOS 15.0 min（本地 Xcode 27.2 / CI 26.3）；Android compileSdk 36 + **targetSdk 33** + min 24；OHOS `compatibleSdkVersion 5.0.0(12)` + `targetSdkVersion 6.0.0(20)` + CLI API 26
- Android manifest 目前**没有** `SCHEDULE_EXACT_ALARM` / `POST_NOTIFICATIONS` / `RECEIVE_BOOT_COMPLETED` / `FOREGROUND_SERVICE*`；现有小组件的精确闹钟一直在跑非精确降级分支
- 三端**零通知基础设施**（无 `UNUserNotificationCenter` 委托、无 `NotificationManager` channel、无 `requestEnableNotification`）
- iOS Time Sensitive Notifications 是**新 entitlement** → 会影响主应用 provisioning profile（签名 / 导出阶段失败）；`tool/ci/configure_signing.py` 只校验 Team 与 Bundle ID，**不会**预先发现缺失的 entitlement。Widget profile 只有在 extension target 也声明该 entitlement 时才需要更新
- CI 强制 `pubspec.lock` / `ios/Podfile.lock` 不变（`pub get --enforce-lockfile` + 构建后 `git diff --exit-code`）；接入需提交这两个 lockfile 的变更。根 `flutter test` **不会**递归跑 `packages/system_alarm/test/`，需要显式加一步
- 库的 `shared_preferences: ^2.3.0` 会被宿主的 `dependency_overrides`（本地 path 版本，根 lockfile 记录 **2.2.0**）覆盖 ⇒ 库代码只能依赖 2.2.0 已有的 API
- OHOS 插件模板在 SDK 里存在，但 `tool/ci/bootstrap.sh` 默认**关闭** OHOS 特性（CI 的 OHOS job 单独开启）；声明 `platforms.ohos` 不会校验目录，缺失要到 HAP 构建阶段才暴露
- 宿主 app module 是纯 Java；上游 `alarm` 插件是 Kotlin（vendoring 放在库内 `third_party/alarm/`，只保留实际复用的 Android 源码 + LICENSE + 改动记录）
- `reference/` 被 gitignore，本文与调研文档都是本地材料

## E. 必须遵守的四条原则

来源分别是 `reference/alarm-research-android-delegation.md`、`reference/docs/BUG_2026-10-13_widget_classes_ended.md`、`reference/alarm-research-ios.md`。

1. **"已请求 ≠ 已确认"。** 系统侧状态不可信时，UI 只能说"已请求 / 未知"，不能显示"已排程"。库用 `ScheduleOutcome` 四态 + `ScheduledAlarm.systemVerified` 支撑这一点。
2. **不要把"数据缺失 / 陈旧"渲染成"没有 / 已结束"。** 小组件曾因此误报"今日课程已结束"。
3. **单一数据来源。** desired 生成器只能有一套（小组件曾有两套 builder 写同一份 payload，外加 `take(10)` 截断）。
4. **每条 limitation 标证据档。** 论坛答复不是 API 合同。
