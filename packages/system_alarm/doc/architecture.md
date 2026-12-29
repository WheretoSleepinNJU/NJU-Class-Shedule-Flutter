# `system_alarm` 架构与契约

> 这是 Phase 2 各端实现的**唯一契约**。改这里的任何字段，必须同步改 Dart / iOS / Android / OHOS 四处。
> 做不到、难做到、未验证的部分见 [`limitations.md`](limitations.md)。

## 1. 定位与边界

`system_alarm` 是**领域无关**的设备内闹钟 / 提醒排程库。它不知道"课程"、不知道周次、不知道调休。

| 库负责 | 调用方负责 |
| --- | --- |
| 把排程交给系统、逐条上报实际达成 | 决定"要排哪些闹钟"（业务实例展开） |
| 逻辑 ID ↔ 平台身份的映射与持久化 | 给出稳定的逻辑 ID |
| 增量 diff、孤儿清理、启动对账 | 决定窗口长度（排多少天） |
| 上报能力、授权、前提约束的结构化事实 | 面向用户的文案与引导流程 |
| 平台生命周期（重启 / 时区 / 时间 / 权限变化） | 订阅环境事件后重算 + 重新 `sync()` |
| 透传 `payload`，不解释 | 在 `payload` 里放业务字段 |
| 铃声能力与限制 | 选素材、打包、许可证 |

### 五条硬约定

1. **只认绝对时刻。** `AlarmRequest.fireAt` 是 instant。库不做时区语义：设备时区变化**不会**移动已排程闹钟。调用方订阅 `environment` 的 `timeZoneChanged` 后自行重算。
2. **ID 由调用方给。** 库不生成 UUID（iOS AlarmKit 需要 UUID，库内部从逻辑 ID 派生稳定的 UUID v5）。
3. **结果四态，绝不把"没排上"包装成"已排程"。** `ScheduleResult.exists` 只在 `scheduled` / `degraded` 时为 true。
4. **库不产出面向用户的文案。** 只给 `kind` / `detectable` / `satisfied` / `detail` / `message`。措辞归调用方。
5. **事件不可靠。** 没收到事件 ≠ 没响。见 §7。

## 2. 类型总览

```
AlarmRequest ──schedule/sync──▶ ScheduleResult (四态 + reason + constraints)
                                     │
                                     ▼
                            AlarmStore (逻辑 ID ↔ 平台身份)
                                     │
AlarmPlatform (低层后端) ◀───────────┘
   ├─ capabilities()   → AlarmCapabilities
   ├─ authorizations() → List<AlarmAuthorization>   (含 unknown 态)
   ├─ schedule/cancel/scheduled()
   ├─ events           → Stream<AlarmEvent>         (带 reliability)
   └─ environment      → Stream<AlarmEnvironmentKind>
```

`SystemAlarm` = `AlarmPlatform` + `AlarmStore` + sync 引擎。测试时注入假 `AlarmPlatform` 即可完全脱离设备。

## 3. 存储模型（两层，不要合并）

| 层 | 归属 | 内容 | 为什么需要 |
| --- | --- | --- | --- |
| **Dart `AlarmStore`** | 调用方注入 | `StoredAlarm`：逻辑 ID ↔ 平台身份 + **请求快照** + **上次结果快照** | 跨端统一的权威映射；重装后仍能对上系统里的闹钟；幂等判断与未变化项回报都靠它 |
| **原生 rebuild record** | 各端自己 | 与 `StoredAlarm` 等价的最小记录 | Android 重启后 alarm 被清空，boot receiver 必须在**没有 Dart 引擎**的情况下重建 |
| **原生 event journal** | 各端自己 | 无 Dart 引擎时产生的事件（`stopIntent`、OHOS 按钮回调、Android 响铃服务） | 这些事件发生时 App 可能没在跑，必须落盘后回放 |

`StoredAlarm` 一条记录承担三个职责，**不要拆成多个可选接口**（可选接口会让"没实现它的 store"静默失去幂等）：

- 映射：`id` / `fireAt` / `scheduler` / `ringer` / `exact` / `platformId` / `payload` / `storedAt`
- 请求快照：`title` / `body` / `soundAsset` / `snoozeMillis` / `fullScreen`
- 上次结果快照：`lastOutcome` / `lastReason` / `lastScheduledAt` / `lastConstraints`

同步规则：

- `schedule()` 成功返回前，原生 rebuild record 必须已写入。
- `cancel()` 成功返回前，原生 rebuild record 必须已删除。
- `sync()` 会对每条 desired 重写 rebuild record，因此两层不会长期漂移。
- 事件通道在 Dart 订阅时**先回放 journal，再发实时事件**；Dart 侧必须按 `(id, kind, atEpochMillis)` 去重。

### 持久化迁移策略

`AlarmStore` 实现遇到**无法解码**的记录（缺字段、枚举值不认识、类型不对）时：

- **丢弃该条记录**，不要抛异常让整次 `sync()` 失败；
- 也不要把缺失的 `lastOutcome` 默认成 `scheduled`——那会把未知状态伪装成成功；
- 丢弃后 `sync()` 会把它当作"需要新建"重新排程，这是安全的一侧。

理由：宁可多排一次，也不要因为一条脏数据让所有闹钟无法维护。

## 4. 平台身份编码（`platformId`）

| 平台 | 身份来源 | 编码 |
| --- | --- | --- |
| iOS AlarmKit | 库从逻辑 ID 派生的 UUID | UUID 字符串（小写带连字符） |
| iOS 15–25 通知 | `UNNotificationRequest.identifier` | `sa_<逻辑 ID>` |
| Android | `setAlarmClock()` 不返回 ID，身份是 PendingIntent | `systemalarm://<URL 编码的逻辑 ID>`（`requestCode` 由逻辑 ID 稳定哈希派生，不入 `platformId`） |
| OHOS | `publishReminder()` 返回的系统分配 `reminderId` | 十进制字符串 |

Android 的 `requestCode` 必须由逻辑 ID **稳定**派生（同一逻辑 ID 永远同一 requestCode），否则取消会失效。

## 5. 通道契约（MethodChannel + 两个 EventChannel）

通道名：

- `system_alarm/methods`
- `system_alarm/events`
- `system_alarm/environment`

编码规则：

- `DateTime` → `int`（epoch 毫秒，UTC）。
- `Duration` → `int` 毫秒，字段名以 `Millis` 结尾。
- 所有枚举 → Dart 枚举的 `.name`（lowerCamelCase，例如 `alarmKit`、`capacityOrEntitlementUnknown`）。
- `payload` 只允许 StandardMessageCodec 可编码类型（`String` / `num` / `bool` / `null` / `List` / `Map`）。
- 平台不得向 `payload` 写入任何内容。

### 方法

| 方法 | 入参 | 返回 |
| --- | --- | --- |
| `configure` | `{ "ios": {...}, "android": {...}, "ohos": {...} }` | `null` |
| `capabilities` | — | capabilities map |
| `authorizations` | — | `List<authorization map>` |
| `requestAuthorization` | `{ "kind": String }` | authorization map |
| `openSettings` | `{ "kind": String }` | `null` |
| `schedule` | `{ "request": request map, "platformId": String? }` | result map |
| `cancel` | `{ "id": String, "platformId": String? }` | `bool`（平台是否确认已取消） |
| `scheduled` | — | `List<scheduled map>` |

`configure` 是 `SystemAlarmOptions` 到达原生的**唯一**途径，必须在任何其他调用之前完成，且可重复调用。**不要**要求宿主改 Info.plist / manifest 来传选项。

```jsonc
// configure 入参
{
  "ios": { "widgetExtensionRegistered": false },
  "android": { "showAsSystemNextAlarm": true, "requireExact": true },
  "ohos": { "ringDurationSeconds": 0, "customRingUri": null }
}
```

`requestAuthorization` **只允许**打开系统设置页或系统弹窗，**不得**返回"已授权"来伪装成功。

### map 形状

```jsonc
// request
{
  "id": "string",
  "fireAtEpochMillis": 0,
  "title": "string",
  "body": "string | null",
  "soundAsset": "string | null",      // null = 系统默认
  "snoozeMillis": 0,                  // null = 不提供 snooze
  "fullScreen": false,
  "payload": {}
}

// result
{
  "id": "string",
  "outcome": "scheduled | degraded | notScheduled | unsupported",
  "scheduler": "system | app",
  "ringer": "system | app | notification",
  "scheduledAtEpochMillis": 0,        // notScheduled / unsupported 时为 null
  "exact": false,
  "reason": "string | null",          // AlarmDegradeReason.name
  "constraints": [
    { "kind": "string", "detectable": false, "satisfied": null, "detail": "string | null" }
  ],
  "platformId": "string | null"
}

// scheduled
{
  "id": "string",
  "fireAtEpochMillis": 0,
  "scheduler": "system | app",
  "ringer": "system | app | notification",
  "exact": false,
  "systemVerified": false,            // true = 系统枚举所得；false = 由 store 重建
  "payload": {},
  "platformId": "string | null"
}

// capabilities
{
  "scheduler": "system | app",
  "ringer": "system | app | notification",
  "canSnooze": false, "canCustomSound": false, "canFullScreen": false,
  "canQuery": false, "canCancel": false, "canDetectFired": false,
  "maxScheduled": null,               // 官方未公布时为 null
  "maxSoundLengthMillis": null,
  "requiresWidgetExtension": false,
  "requiresHostEntitlement": false,
  "canDetectSilentSwitch": false,
  "canDetectAlarmVolume": false
}

// authorization
{ "kind": "string", "status": "granted | denied | notDetermined | unknown",
  "canRequest": false, "hasSettingsPage": false }

// event（events 通道）
{ "id": "string", "kind": "string", "reliability": "confirmed | inferred | bestEffort",
  "atEpochMillis": 0, "payload": {}, "message": "string | null" }

// environment 通道：直接发 String（AlarmEnvironmentKind.name）
```

## 6. `sync()` 算法

```
sync(desired):
  caps      = platform.capabilities()
  stored    = store.readAll()
  system    = caps.canQuery ? platform.scheduled() : []      // 不可枚举的平台返回空
  desiredById = { r.id: r }

  # 1) 容量裁剪：超出 maxScheduled 时保留最早触发的，其余如实标 notScheduled(capacityReached)
  #    不静默丢弃；裁剪策略固定为"按 fireAt 升序保留"，调用方应据此调整窗口长度
  # 2) 跳过未变化项：id 相同 且 fireAt/title/body/sound/snooze/fullScreen/payload 全等
  #    且（canQuery ? system 中存在该 id : stored 中存在该 id）
  # 3) 新增/更新：platform.schedule(request, platformId: stored[id]?.platformId)
  #    result.exists  → store.put(StoredAlarm(platformId: result.platformId, ...))
  #    !result.exists → store.remove(id)   # 平台里没有，本地也不能声称有
  # 4) 取消不再需要的：
  #    cancelled  = stored 中有、desired 中没有的 id
  #    orphaned   = system 中有、stored 中没有的 id（我们不认识，但占了配额）
  #    两者都调用 platform.cancel(id, platformId)，成功则 store.remove 并记账，
  #    失败进 cancelFailed（不静默丢弃）
  # 5) 单条失败不中止整批
  # 6) 汇总：scheduledCount（我们相信存在的条数）、capacity = caps.maxScheduled、
  #    coveredUntil = 存在项中最晚的 fireAt
```

不变式：

- **不清空重建。** 每次只动变化项。
- **不静默丢弃。** 裁剪、取消失败、孤儿都进报告。
- **不伪造存在。** 平台没排上 → store 里也不能留记录。
- **不美化结果。** 未变化项必须如实回报 `StoredAlarm` 里的 `lastOutcome` / `lastReason` / `lastScheduledAt` / `lastConstraints`——**不得**把 `degraded` 升级成 `scheduled`。
- **被容量裁剪掉的项如果此前已排程，必须取消**，并记入 `cancelled`；取消失败记入 `cancelFailed`。
- 过去时刻 / 空 ID 的请求 → `notScheduled(inThePast | invalidRequest)`，不提交新排程。同 ID 的旧排程会被取消。
- 幂等判断只依赖 `AlarmStore` 本身：任何只实现 `AlarmStore` 的自定义 store 都必须拿到完整幂等，不允许通过"可选附加接口"实现。

`coverage()` = 只读版本：只做 `capabilities()` + `scheduled()`（或 store 重建）+ 汇总，不改动任何状态。

## 7. 事件可靠性矩阵

| 事件 | iOS AlarmKit | iOS 15–25 通知 | Android | OHOS |
| --- | --- | --- | --- | --- |
| `scheduled` | confirmed | confirmed | confirmed | confirmed |
| `cancelled` | confirmed | confirmed | confirmed | confirmed |
| `alerting` | confirmed（`alarmUpdates`） | inferred | confirmed（响铃服务） | inferred |
| `stopped` | **bestEffort**（`stopIntent` 可能不调用） | bestEffort | confirmed | bestEffort（API 23+ 才有状态订阅） |
| `snoozed` | bestEffort | — | confirmed | bestEffort |
| `fired` | **inferred**（从 `alarms` 消失推断） | inferred | confirmed（响铃服务启动） | inferred |
| `removed` | confirmed | confirmed | inferred | confirmed（对账发现） |
| `error` | confirmed | confirmed | confirmed | confirmed |

**调用方不得把事件流当业务账本。** 需要"是否响过"的业务结论时，只能结合本地记录 + 启动对账，并接受不确定性。

### 环境事件可用性

不是每个平台都能提供全部环境事件。**不要假设某个事件一定会来。**

| 环境事件 | iOS | Android | OHOS |
| --- | --- | --- | --- |
| `timeZoneChanged` | ✅ | ✅ | ✅ `COMMON_EVENT_TIMEZONE_CHANGED`（动态订阅，仅插件进程存活期间有效） |
| `timeChanged` | ✅ | ✅ | ✅ `COMMON_EVENT_TIME_CHANGED`（同上） |
| `bootCompleted` | ❌ 不发（系统 daemon 持有排程，重启后仍在） | ✅ | ❌ 事件仅系统应用可订阅 |
| `packageReplaced` | ❌ 不发 | ✅ | ❌ 事件常量标为预留、暂不支持 |
| `permissionGranted` | ✅ | ✅ | ✅（Ability 前后台切换时复查通知授权） |
| `permissionRevokedSuspected` | ✅ | ✅（无撤销广播，复查发现） | ✅（同左） |
| `forceStoppedSuspected` | ❌ 无 force-stop 概念 | ✅ `ApplicationStartInfo.wasForceStopped()` | ❌ 无可靠 API |

补充：

- OHOS 的动态公共事件订阅**只在插件进程存活期间有效**；进程不在时发生的变化不会补发。
- OHOS 的 `stopped` / `snoozed` 来自 `subscribeReminderState`（**API 23+**）。该系统回调会把同一次点击以 `isMessageResent=true` 重放给新注册的回调，库按重放丢弃，只在首次投递时记事件。
- Android 的 `permissionRevokedSuspected` 只能在复查时发现，撤销本身没有广播。
- 调用方对缺失的事件必须**自行兜底**：启动 / 回前台时无条件重新 `sync()`，不要只依赖环境事件触发。

## 8. 错误映射

| 平台情况 | outcome | reason |
| --- | --- | --- |
| 排程成功、语义完整 | `scheduled` | — |
| Android 开启 `requireExact` 且无精确权限 | `notScheduled` | `authorizationDenied` |
| Android 未开启 `requireExact` 且无精确权限（**未授予或被撤销都算**，`canScheduleExactAlarms()` 无法区分） | `degraded` | `inexactFallback` |
| iOS 15–25 走通知 | `degraded` | `notificationOnly` |
| 自定义铃声不可用 | `degraded` | `soundFallback` |
| iOS 未注册 Alarm `ActivityConfiguration` 且请求 snooze | `degraded` | `hostNotConfigured` |
| AlarmKit `maximumLimitReached` / OHOS 配额满 | `notScheduled` | `capacityReached` |
| OHOS `1700002`（无法区分无权益 / 配额满 / 系统上限） | `notScheduled` | `capacityOrEntitlementUnknown` |
| 授权被拒导致**完全无法排程**（AlarmKit `denied`/`notDetermined`、OHOS 未使能通知 `1700001`、**iOS 15–25 通知未授权**） | `notScheduled` | `authorizationDenied` |
| 平台接受了请求但系统侧没有保留（如 iOS 通知被静默丢弃） | `notScheduled` | `platformError` |
| 空 ID / 非法字段 | `notScheduled` | `invalidRequest` |
| `fireAt` 已过去 | `notScheduled` | `inThePast` |
| 其他平台错误 | `notScheduled` | `platformError` |
| 系统版本无任何可用后端 | `unsupported` | — |

**`authorizationDenied` 只用于"什么都排不上"的情况。** 只要还能排出一个降级闹钟（近似触发、仅通知、铃声回退），就用 `degraded` + 对应 reason——不要因为权限不完整就把存在的闹钟报成不存在。

**iOS 15–25 通知档的 `notDetermined` 与 `denied` 同等对待**：实测未授权时 `UNUserNotificationCenter.add` 返回成功，但系统**不保留** pending request（系统侧查询为 0）。因此排程前先查授权状态（只有 `authorized` / `provisional` / `ephemeral` 才继续），排程后再向系统复查一次"这条请求是否真的还在"，两步任一不通过都返回 `notScheduled`，绝不报 `degraded`。AlarmKit 档同理：只有 `authorized` 才继续排程，`denied` 与 `notDetermined` 都报 `authorizationDenied`。

**iOS 通知在 App 位于前台时默认被整条丢弃**（不弹、不进通知中心、不响）。库在 `register` 时安装 `UNUserNotificationCenterDelegate` 代理，对本库 `sa_` 前缀的请求返回 `[.banner, .list, .sound]`，其余请求与回调原样转发给宿主原有 delegate。

**AlarmKit 档：`scheduled()` 只报"待触发"，不报"正在响"。** `Alarm.state == .alerting` 表示闹钟已经响了、等用户处理，仍会留在 `AlarmManager.alarms` 中直到被 dismiss；把它算进来会让 `scheduled()` 与 `coverage().coveredUntil` 一起失真。排程前若同一 id 已存在（含 alerting），库会先取消再排——AlarmKit 对重复 id 直接抛 `.invalidInput`。

## 9. 授权与约束

**能力是静态的，状态是动态的，不要混。**

- `AlarmCapabilities.requiresWidgetExtension` / `requiresHostEntitlement` 描述**这个后端是否需要宿主配合**，取值恒定，不随宿主配置变化。
- 宿主**当前是否已满足**，用 `AlarmConstraintKind.hostConfigured` 约束表达（`detectable: true`，`satisfied` 反映 configure 后的实际状态），并在未满足且请求依赖它时给出 `degraded(hostNotConfigured)`。
- `authorizations()` 返回的每一项都必须给出 `status`；无法判断时用 `unknown`，**不要猜 `denied`**。
- OHOS 代理提醒权益固定为 `unknown`（无公开查询 API，`1700002` 有歧义）；AGC 审批属于 `agentReminder` 授权，**不是** `requiresHostEntitlement`。
- `AlarmConstraintState.detectable == false` 时 `satisfied` 必须为 `null`。
- iOS 静音开关、闹铃音量：全平台 `canDetectSilentSwitch` / `canDetectAlarmVolume` 均为 false，`silentSwitch` 约束固定 `detectable: false`。
- `timeZoneFollow` 约束固定 `detectable: true, satisfied: false`（库只接受绝对时刻，已排程闹钟不跟随设备时区）。

## 10. 与宿主的接口

- 平台行为选项统一走 `configure` 通道方法（§5），**不要求宿主改 Info.plist / manifest**：
  - iOS `widgetExtensionRegistered`：宿主是否已在 Widget Extension 注册 `ActivityConfiguration(for: AlarmAttributes<SystemAlarmMetadata>.self)`。库无法探测；未注册时 snooze 请求降级为 `degraded(hostNotConfigured)`。
  - Android `showAsSystemNextAlarm`：`true` 用 `setAlarmClock()`（显示为系统"下一闹钟"），`false` 用 `setExactAndAllowWhileIdle()`。
  - OHOS `ringDurationSeconds` / `customRingUri`：响铃时长（0–1800，0 = 跟随系统通知铃声）与 rawfile 铃声 URI（`resource://RAWFILE/...` 是社区写法，需真机确认）。
- iOS snooze 需要宿主把库提供的 `SystemAlarmLiveActivity.swift` + `SystemAlarmMetadata.swift` 加入相应 target（`SystemAlarmMetadata` 需要 App 与 Extension 都能编译）。target membership 由宿主决定，详见 [`host-integration.md`](host-integration.md)。
- 库的原生组件（receiver / service / activity / HAR）由库自己声明，宿主只需合并 manifest 权限与组件。

**选项变更不追溯。** `configure` 只影响**之后**的排程与恢复，不会立即重排已经存在的系统闹钟。调用方若希望既有闹钟按新选项生效，需要自己重新 `sync()`（库不会隐式做这件事）。
