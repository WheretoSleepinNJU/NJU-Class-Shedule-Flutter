# `system_alarm` 真机验收

本文定义平台组合、场景与通过判定。状态描述的是当前仓库环境；后续验收应记录设备型号、系统版本、target SDK、权限状态、测试时间与结果。

## 当前状态

分四层看：Dart 核心已用单测验证；iOS / Android 只验证到"能编译出产物"；OHOS 连编译都没做完；三端**平台行为全部未验证**。

| 层 | 状态 | 说明 |
| --- | --- | --- |
| Dart 核心 | **已验证（单测）** | `flutter analyze` 零问题；18 项单测通过，覆盖 sync 幂等、`degraded` 保持、容量裁剪、孤儿清理、取消失败记账、坏记录迁移、`configure` 时机、事件去重、时区不移动已排程 |
| iOS 原生 | **已编译 + 模拟器实测（通知档）** | `xcodebuild ... BUILD SUCCEEDED`（iOS 26 SDK，arm64 模拟器，`ONLY_ACTIVE_ARCH=NO`）；`ios/Classes` 零告警。iOS 18.2 模拟器上以 example 验证台走通通知档：`schedule` → `scheduled()`（`systemVerified: true`）→ 到点后 pending 清零、通知进入已投递列表。AlarmKit 档（iOS 26+）未跑 |
| Android 原生 | **已编译** | `flutter build apk --debug` 产出 `app-debug.apk`；`:system_alarm:compileDebugKotlin` 零告警。宿主 manifest 合并结果未核对 |
| OHOS 原生 | **部分验证（本机环境受阻）** | 本机 DevEco 6.0.0 自带 HarmonyOS SDK **API 20**：`ohpm` 依赖解析通过，`SystemAlarmPlugin.ets` 只剩 1 条 `subscribeReminderState` 未声明（该 API 自 API 23 声明），其余 0 错误；引擎 `@ohos/flutter_ohos` 自身报 20 条 API 26 缺失错误，HAP 未产出。CI 按 `tool/ci/install_ohos_sdk.sh` 使用 API 26 |
| 平台行为 | **未验证** | 当前环境**无 iOS 设备、无 adb 设备、OHOS 无签名 profile**，下表所有组合状态均为未验证 |

单测通过**不代表**闹钟会响：单测验证的是 Dart 层的 diff / 对账 / 状态语义，平台排程与响铃完全没被验证过。

## 各端实现自报的未验证项

以下是实现方在交付时明确列出的未验证项，验收时应优先覆盖。

### iOS

- 已通过 example 宿主完成 CocoaPods 集成与模拟器编译，并在 iOS 18.2 模拟器上跑通**通知档**的排程 / 到点 / 取消；真实 App target 的 Info.plist、Time Sensitive entitlement 与 Widget Extension membership 未验证
- 已在 iOS 26.4 模拟器上跑通 **AlarmKit 档**：授权弹窗、排程、到点响铃、`alerting(confirmed)`、取消；Live Activity 全屏界面与 snooze / stop 按钮交互仍未验证
- iOS 26 真机授权与响铃行为；26.0 与 26.1+ 的行为差异
- `stopIntent` / `secondaryIntent` 在**没有 Flutter 引擎**时对库自有 Application Support 容器的实际可访问性
- Live Activity metadata 跨 target（App + Widget Extension）的类型身份
- 通知投递、Time Sensitive entitlement 实际效果、自定义铃声的设备行为
- 通知相关 API 未逐项通过本机 SDK interface 核对签名（AlarmKit 的核心符号已核对）

### Android

- 已通过 `flutter build apk --debug` 编译；宿主 manifest 合并结果未核对
- `configure` 调用、配置切换后的排程行为、配置持久化恢复
- 开机恢复、通知被拒后的 FGS 实际行为、全屏意图与锁屏体验
- 声音资源解析、不同 Android 版本的 MediaPlayer 回退
- Pixel / Samsung / 小米 HyperOS 的 OEM 后台行为；targetSdk 33 / 34 / 35 差异
- 已核对官方文档的 API：`AlarmManager` 精确与降级 API、`canUseFullScreenIntent()`、FGS 类型与 Android 15 启动限制、`ApplicationStartInfo.wasForceStopped()`、`setShowWhenLocked()`、时间 / 时区 Intent

### OHOS

- `ohpm` 依赖解析通过；HAR / HAP 编译受本机 SDK 版本限制（见下节），真机未验证
- `subscribeReminderState` 自 API 23 才声明，本机 API 20 SDK 无法编译该调用；`stopped` / `snoozed` 的 bestEffort 事件路径未编译验证
- 公共事件实际送达、目标系统上的授权限制、Ability 生命周期回调行为
- 自定义铃声 URI（`resource://RAWFILE/...`）与实际发声行为；静音模式下的表现
- AGC 代理提醒审批结果；真实配额是 30 还是 64
- 重启后是否保留；改时区 / 手动改时间后的行为
- API 12 / 20 / 26 差异；通知关闭时 `publishReminder` 的实际表现

### Dart

- 未在真机验证原生通道、系统排程、事件 journal 回放、真实设备时区变化
- 迁移测试只覆盖"缺 `lastOutcome`"；未知枚举值与错误类型走同一条丢弃路径，但未分别加测试

## 构建验证记录

以下记录的是本仓库当前开发机上实际执行过的命令与结果，不是平台行为验收。

### iOS（通过）

```bash
xcodebuild -workspace Runner.xcworkspace -scheme Runner -configuration Debug \
  -sdk iphonesimulator -destination 'id=<booted-simulator>' \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=NO build
```

- 结果：`** BUILD SUCCEEDED **`；`ios/Classes` 下 0 warning、0 error。
- 不要用 `flutter build ios --simulator` 代替：Xcode 27 下 `debug_unpack_ios` 会因 lipo 期望 `arm64 x86_64` 而失败，绕过方式见仓库 `doc/ios-simulator.md`。
- 已知告警已在提交前修掉（`@Sendable` 捕获、已废弃的 `.timeSensitive` 授权选项、多余的 `await`）。

### Android（通过）

```bash
flutter build apk --debug          # ANDROID_HOME=~/Library/Android/sdk, JAVA_HOME=Android Studio JBR
./gradlew :system_alarm:compileDebugKotlin --rerun-tasks -q
```

- 结果：`✓ Built build/app/outputs/flutter-apk/app-debug.apk`；库模块 0 warning、0 error。
- 使用 SDK 36 + NDK 27.0.12077973。
- 编译阶段修掉的真实错误：块注释里的 `/*` 导致"未闭合注释"（Kotlin 块注释可嵌套）、缺 `android.os.Bundle` 导入、误用 `@SystemApi` 的 `PackageManager.getPermissionFlags`。

### OHOS（未通过，环境受限）

```bash
flutter build hap --debug --no-codesign
```

- 本机 DevEco Studio 6.0.0 自带 HarmonyOS SDK 为 **API 20**，而本仓库固定的 Flutter OHOS 引擎要求 **API 26**：
  - 引擎 `@ohos/flutter_ohos` 自身报 20 条 API 26 缺失（`CompetitionStrategy`、`Window.isInFreeWindowMode`、`autoFillManager.*`），与库代码无关；
  - `SystemAlarmPlugin.ets` 只剩 **1 条**：`subscribeReminderState` 未声明（该 API 自 **API 23** 才进入 SDK 声明），其余错误已清零。
- `ohpm install` 依赖解析通过；卡在 ArkTS 编译，HAP 未产出。
- CI 通过 `tool/ci/install_ohos_sdk.sh` 安装 HarmonyOS Command Line Tools 26.0.0.851（commit 固定），与本地 DevEco 自带 SDK 版本不同；该镜像只有 Linux 包，本机无法直接使用。
- 补充：`flutter config` 需要能识别 `HOS_SDK_HOME` 下的版本目录，本机用符号链接目录把 `20 -> sdk/default` 暴露出来才走到编译阶段。
- 解除方式：在 DevEco Studio 的 SDK Manager 中安装 HarmonyOS 7（API 26）后重跑上述命令。

### iOS 模拟器行为实测（iOS 18.2 通知档）

用 `example` 验证台的自动走查（`--dart-define=MVP_AUTORUN=true MVP_KEEP_ALARM=true`，
配合 `SIMCTL_CHILD_MVP_PROVISIONAL=1` 用 provisional 授权绕过无法点击的系统弹窗）得到：

| 观察点 | 修复前 | 修复后 |
| --- | --- | --- |
| 未授权（`notDetermined`）时 `schedule` | `degraded(notificationOnly)`，但系统 pending = 0（谎称存在） | `notScheduled(authorizationDenied)` |
| 已授权时 `scheduled()` | — | 1 条，`systemVerified: true`，`platformId: sa_mvp-1` |
| App 在前台时到点 | 通知被整条丢弃（`delivered` = 0） | `delivered` = 1，同时从 pending 消失（`scheduledCount` 归 0） |
| 取消后 | — | `cancelled: ["mvp-1"]`，`scheduledCount: 0` |

### iOS 模拟器行为实测（iOS 26.4，AlarmKit 档）

在 iOS 26.4 模拟器上用 GUI 手动走了一遍（授权弹窗由 CUA 点击）：

| 观察点 | 结果 |
| --- | --- |
| `capabilities()` | `ringer: system`、`canSnooze: true`、`canFullScreen: true`、`requiresWidgetExtension: true`、`maxScheduled: null`、`canDetectFired: false` |
| `authorizations()` | 仅 `alarmKit: notDetermined`（走 AlarmKit 时不报 notifications / timeSensitive） |
| `requestAuthorization` | **系统弹窗正常出现**，且显示宿主 `NSAlarmKitUsageDescription` 文案；允许后 `granted`，并发出 `permissionGranted` 环境事件 |
| `schedule()`（带 snooze，宿主未注册 Widget Extension） | `degraded` / `hostNotConfigured`，`platformId` 是稳定 UUID —— 与契约一致 |
| `schedule()`（不带 snooze） | `scheduled`，`reason: null` |
| 到点 | AlarmKit 界面出现并响铃；事件流收到 `alerting` / **`confirmed`**，与设定时刻相差 9 ms |
| `coverage()` | 响之前 `scheduledCount: 1` + `coveredUntil` 正确；响之后归 0（`.alerting` 不再算作待触发） |
| `sync([])` | 取消后 `scheduledCount: 0`、`coveredUntil: null` |

这一轮同时暴露并修掉了两个真问题（见 `limitations.md`）：

1. **同一 id 重复 schedule 时上一条仍在 `alerting` → `.invalidInput`**，库误报 `notScheduled(platformError)`。修法：排程前按 id 取消已存在的同 id 闹钟。
2. **`scheduled()` 把 `.alerting`（已响、等用户处理）也算作存在**，导致 `coverage().coveredUntil` 指向过去的时刻。修法：按 `Alarm.state` 过滤。

仍未验证：真机响铃音量 / 静音开关 / Focus、Live Activity 全屏界面（需要注册 Widget Extension）、snooze 与 stop 按钮的真实交互、重启与改时区。

下表按笛卡尔组合展开验收范围：

- iOS：iOS 26.0、iOS 26.1 及以上、iOS 15–25。
- Android：targetSdk 33 / 34 / 35，各与 Pixel、Samsung、小米 HyperOS 设备组合（共 9 个 target / 设备组合）。
- OHOS：API 12 / 20 / 26。
- 每个适用的平台版本 / 设备组合都应执行每个场景；不适用的能力应记录为平台能力差异，不可误记为通过。

| 场景 | iOS：26.0 / 26.1+ / 15–25 | Android：target 33/34/35 × Pixel/Samsung/小米 HyperOS | OHOS：API 12/20/26 |
|---|---|---|---|
| 锁屏 | 未验证 | 未验证 | 未验证 |
| 静音 | 未验证 | 未验证 | 未验证 |
| 勿扰 / Focus | 未验证 | 未验证 | 未验证 |
| 杀进程 | 未验证 | 未验证 | 未验证 |
| 重启 | 未验证 | 未验证 | 未验证 |
| 改时区 | 未验证 | 未验证 | 未验证 |
| 权限撤销 | 未验证 | 未验证 | 未验证 |
| 配额耗尽 | 未验证 | 未验证 | 未验证 |
| snooze | 未验证 | 未验证 | 未验证 |
| stop | 未验证 | 未验证 | 未验证 |
| force-stop | 未验证 | 未验证 | 未验证 |

## 每项验收的通过标准

| 项目 | 判定标准 |
|---|---|
| 基本排程与四态 | 对每条 desired 检查 `ScheduleResult`。只有 `scheduled` / `degraded` 表示当前契约认定存在；`notScheduled` / `unsupported` 必须如实保留原因，不得在 UI 记为已排程。比较 `scheduled()` / 系统状态时同时记录 `systemVerified`。 |
| 锁屏 | 锁屏或熄屏后按请求测试触发、通知 / 响铃 UI 与操作按钮；仅实际观察并记录平台结果才算通过，不以成功返回排程 API 代替。 |
| 静音 | 分别测试硬件静音（适用平台）、系统通知静音与应用音量；记录是否出声。若结果与平台限制一致但不出声，应记录为限制，不得描述为响铃通过。 |
| 勿扰 / Focus | 开启系统勿扰或 Focus 后测试通知呈现和音频；记录被过滤、延后或显示的实际情况。不得把 `CATEGORY_ALARM` 或 Time Sensitive 配置当作测试通过证据。 |
| 杀进程 | 结束 App 进程后等待触发，再重新打开应用核对事件、系统当前状态及 store。缺少事件不判定未响；需依实际观察结果与平台可观测状态共同记录。 |
| 重启 | 重启设备后检查恢复广播 / 系统记录、排程结果与触发；Android 还需确认 boot receiver 仅重排、未违规启动 FGS。其他平台没有 SLA，成功一次不代表普遍保证。 |
| 改时区 | 排程绝对时刻后修改设备时区；确认原排程没有被误显示成跟随本地钟点，宿主收到环境变化后重算并再次 `sync()`。 |
| 权限撤销 | 分别撤销对应授权，再回到前台并尝试同步；权限状态需复查，拒绝或降级应返回匹配结果，不得继续显示为完整排程。 |
| 配额耗尽 | 在隔离测试环境逐渐增加提醒直至平台拒绝；确认拒绝条目不被保留为存在，原因按 API 可判定程度报告。官方未公布的容量数值必须记为未知，不用某次成功数量宣称上限。 |
| snooze | 对支持 snooze 的平台触发后操作 snooze，确认新触发的时刻与请求一致；iOS 需确认 Widget Extension 已注册 Activity Configuration。平台不支持时按能力差异记录。 |
| stop | 使用系统提供的停止操作；核对停止 UI 与事件可靠性。`bestEffort` 事件缺失不能单独作为失败或成功依据。 |
| force-stop | Android 单独使用系统设置中的强行停止操作，并区分普通杀进程；记录触发是否取消、重新打开后的状态。force-stop 不承诺绕过，观察到未触发不视为库可修复的问题。 |

测试中发生系统 / 厂商限制时，需保留系统版本、权限、通知设置、App 状态与操作步骤，不能将单次观察推广为所有设备行为。

## 模拟器 / 仿真器能测什么

- 可用于检查 Dart API 编译、应用集成、宿主 UI 授权引导、结果呈现与不依赖设备的逻辑测试。
- iOS 模拟器没有 AlarmKit 授权、锁屏响铃或音频行为保证；有报告称 iOS 27 模拟器的 AlarmKit 授权直接返回 `.denied`。模拟器结果不能代替真机。
- Android / OHOS 仿真环境不能代表各厂商省电、通知、锁屏与设备权益配置；不能据此覆盖 Pixel、Samsung、小米 HyperOS 或真实 OHOS 设备。
- 配额边界、真实响铃 / 静音效果、重启保留与厂商后台行为需在目标真机上观察。

平台级未承诺行为与更多限制见 [`limitations.md`](limitations.md)。
