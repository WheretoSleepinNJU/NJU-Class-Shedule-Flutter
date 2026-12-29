# `system_alarm` 平台行为

本文按平台说明排程方式、身份、授权、响铃与生命周期约定；这些是实现契约及平台边界，不代表已通过真机验收。更完整的未验证项见 [`limitations.md`](limitations.md)。

## iOS

### 排程方式

- iOS 26 及以上使用 AlarmKit；iOS 15–25 使用本地通知降级。
- AlarmKit 的 `schedule` 一律使用 `.fixed(Date)`。`.relative` 只有小时、分钟与重复设置，没有日期字段，不能表达任意未来日期。
- `CountdownDuration(preAlert:postAlert:)` 的两个参数都必须提供。
- `Alert` 初始化器按 SDK 分支处理：iOS 26.0 与 iOS 26.1 及以上使用各自对应的初始化器。
- 15–25 通知后端最多保留 64 条 pending 通知。Time Sensitive 通知不穿透硬件静音开关；自定义通知铃声须短于 30 秒。

### 身份编码

- AlarmKit 身份由逻辑 ID 派生为稳定 UUID，平台 ID 为小写、带连字符的 UUID 字符串。
- 通知后端使用 `UNNotificationRequest.identifier`，格式为 `sa_<逻辑 ID>`。

### 权限 / 授权

- 主 App 的 `Info.plist` 必须含非空 `NSAlarmKitUsageDescription`。
- iOS 26 AlarmKit 排程不需要 AlarmKit entitlement；不要添加 `com.apple.developer.alarmkit`。
- 15–25 的通知后端使用 Time Sensitive Notifications entitlement。
- AlarmKit 授权状态经系统 API 查询；无法确定的授权状态应保留为 `unknown`，不能猜测为 `denied`。

### 响铃

- AlarmKit 使用系统闹铃能力。系统不公布可排程数量，也没有公开 API 能探测硬件静音开关或闹铃音量。
- iOS 15–25 使用通知形式投递，不等价于系统闹铃；Time Sensitive 不会穿透静音开关，通知是否出声还受用户设置影响。
- 自定义 AlarmKit 铃声时长与循环行为没有公布保证。

### 恢复 / 生命周期

- AlarmKit 一次性闹钟响铃或停止后可能从系统当前状态中消失；系统列表不是历史记录。
- 库只处理绝对时刻。改时区不会移动已排程闹钟；宿主订阅 `environment` 中的 `timeZoneChanged` 后自行重算并再次 `sync()`。
- snooze 需要宿主在 Widget Extension 中注册 `ActivityConfiguration(for: AlarmAttributes<SystemAlarmMetadata>.self)`。`stopIntent` 等事件可能缺失，事件流不是历史账本。

### 已知限制

见 [`limitations.md`](limitations.md) 的 iOS 条目。尤其是 AlarmKit 配额数值未知、铃声时长 / 循环未承诺，以及模拟器没有授权、锁屏响铃和音频行为保证。

## Android

### 排程方式

- 默认通过 `AlarmManager.setAlarmClock()` 交给系统；选项 `AndroidAlarmOptions.showAsSystemNextAlarm` 可关闭此行为，改用 `setExactAndAllowWhileIdle()`，后者受每应用 idle 间隔限流。
- 宿主设置 `AndroidAlarmOptions(requireExact: true)` 后，无精确权限时返回 `notScheduled` / `authorizationDenied`。仅在默认模式下可降级为近似触发，结果须体现为 `degraded` / `inexactFallback`。
- 不声明 `USE_EXACT_ALARM`；由宿主声明 `SCHEDULE_EXACT_ALARM` 并引导用户到系统设置页授予访问。
- 响铃由 App 的前台服务处理。target 35 + Android 15 下，boot receiver 只重排闹钟，不从启动广播直接启动 mediaPlayback 前台服务。

### 身份编码

`setAlarmClock()` 不返回 ID，也不提供应用闹钟列表。取消身份由 PendingIntent 自建，包含稳定的 `action`、`data` URI 与 `requestCode`：`data` 为 `systemalarm://<URL 编码的逻辑 ID>`，`requestCode` 从逻辑 ID 稳定派生。不能仅依赖 `getNextAlarmClock()` 识别本应用闹钟。

### 权限 / 授权

- 精确闹钟：`SCHEDULE_EXACT_ALARM` 特殊访问。撤销没有广播，宿主需在 `onResume` 和排程前复查。
- 通知：target 33 及以上需处理 `POST_NOTIFICATIONS` 运行时授权。
- 全屏提醒还受全屏意图访问控制与系统策略影响，宿主需检查并适当引导。
- 不要以 `USE_EXACT_ALARM` 替代用户可控的特殊访问流程。

### 响铃

- App 通过前台服务播放音频并显示响铃 UI / 通知。`POST_NOTIFICATIONS` 被拒绝时，前台服务仍可能启动，但通知与全屏控件不可见。
- 通知类别、勿扰过滤与音量状态都不能可靠证明用户一定能听到；不要据此承诺可闻。

### 恢复 / 生命周期

- 重启会清空 AlarmManager 闹钟；boot receiver 从持久化 rebuild record 重排。
- Android 15 + target 35 的 boot receiver 不启动 FGS；在闹钟触发时再按平台规则启动响铃服务。
- 精确权限撤销会停止 App 并取消未来 exact alarm，但没有撤销广播；回到前台时复查。
- 精确闹钟受 force-stop、hibernation、厂商后台冻结与省电策略影响，不承诺绕过。

### 已知限制

见 [`limitations.md`](limitations.md) 的 Android 条目。AOSP 中 500 条 / uid 是可调整的实现值，不是兼容性合同；Pixel、Samsung 与小米 HyperOS 的后台策略仍需分别验收。

## OHOS

### 排程方式

- 使用 `reminderAgentManager` 的代理提醒能力。
- 手机、平板与 PC 的代理提醒受 AGC「开放能力管理」审批管控。教育类中的课程提醒是官方可申请场景，但审批不是端到端响铃 SLA。
- API 19 及以下设备上新获批权益不生效。

### 身份编码

`publishReminder()` 返回系统分配的 `reminderId`，以十进制字符串作为平台身份；宿主的稳定逻辑 ID 与此系统 ID 分开保存。

### 权限 / 授权

- Entry 模块需声明 `ohos.permission.PUBLISH_AGENT_REMINDER`。
- 应用还需由 AGC 批准代理提醒能力；公开 API 没有查询该权益状态的接口，所以授权状态为 `unknown`。
- `notificationManager.requestEnableNotification` 需要前台 `UIAbilityContext`。
- 错误码 `1700002` 有歧义：可能是无权益、应用配额满或系统上限，不得据此推断某一种原因。

### 响铃

- 可用按钮只有 `CLOSE` / `SNOOZE`。不能假设存在自定义按钮回调。
- `customRingUri` 格式、静音行为与提示声音表现需要目标设备验证；没有公开保证说明静音模式下一定出声。

### 恢复 / 生命周期

- 配额统计有效 / 未过期提醒；一次性提醒到点后如未执行 `CLOSE` 仍占配额。
- `updateReminder` 仅 API 20+，且仅适用于有效、尚未显示的提醒。较低版本需要取消后重新发布。
- `fixedTimeZone` 仅 API 26+；`subscribeReminderState` 仅 API 23+。API 12 无按钮点击状态订阅。
- 重启、卸载或清数据后的保留行为没有官方 SLA。

### 已知限制

见 [`limitations.md`](limitations.md) 的 OHOS 条目。配额、权益状态、改时区表现及重启保留均不能从 API 契约推导为保证。
