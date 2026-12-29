# system_alarm 最小验证台

只为验证 `system_alarm` 这一件事：**设一个绝对时刻 → 到点响 → 看清每个接口返回了什么**。

## 跑起来

```bash
cd packages/system_alarm/example
PUB_CACHE=$PWD/../../.fvm/pub-cache ../../.fvm/flutter_sdk/bin/flutter run -d <device-id>
```

Android 需要 `ANDROID_HOME`、`JAVA_HOME`（Android Studio 自带 JBR）。

## 界面

- **触发时刻**：只能选绝对时刻（`+10s / +30s / +1m / +5m / +1h` 或系统时间选择器）。
  下方显示 `epochMillis` 与 UTC，方便和日志对账。
- **逻辑 ID**：同一个 ID 重复排程 = 更新同一条闹钟（这是库的契约）。
- **9 个按钮**，每个对应一个真实接口调用，跑完把**完整返回值**插到日志区。
- **日志区**：左色条区分来源（绿=调用结果、蓝=事件流、紫=环境流、红=异常），
  右上角可复制整段 JSON。

| 按钮 | 调用的接口 |
| --- | --- |
| `capabilities()` | 静态能力 |
| `authorizations()` | 各项授权状态 |
| `requestAuthorization(notifications)` | 发起通知授权（会弹系统框） |
| `openSettings(notifications)` | 跳系统设置页 |
| `schedule(request)` | 单条排程，看四态结果 |
| `sync([request])` | 对齐一条（进 store + 对账） |
| `sync([])` | 取消全部 |
| `scheduled()` | 系统里当前存在的闹钟 |
| `coverage()` | 覆盖报告（条数 / 容量 / 最晚时刻） |

## 无 GUI 时的自动走查

没有点击能力的环境（CI、纯命令行模拟器）用 dart-define 让 App 自己按顺序调一遍，
结果打到日志里：

```bash
--dart-define=MVP_AUTORUN=true      # 自动走查
--dart-define=MVP_KEEP_ALARM=true   # 排 +30s，等它过点后再回读系统状态
--dart-define=MVP_REQUEST_AUTH=true # 真的发起授权请求（需要有人点系统弹窗）
```

iOS 上注意两点：

1. **Dart 读不到进程环境变量**（`Platform.environment` 为空），所以不能用
   `SIMCTL_CHILD_*` 控制 Dart 行为；手动 `simctl` 启动时改用
   `xcodebuild ... DART_DEFINES=$(base64 编码的 "MVP_AUTORUN=true")` 重新构建。
2. `flutter run` 在 Xcode 27 上会失败（lipo，见仓库 `doc/ios-simulator.md`），
   走 `xcodebuild + simctl install/launch`。
3. 系统授权弹窗无法在无 GUI 环境下点击；验证时可用
   `SIMCTL_CHILD_MVP_PROVISIONAL=1` 让 App 走 provisional 授权（安静通知，无弹窗），
   仅用于验证，不影响库的正式授权路径。

日志读法：

```bash
# iOS 模拟器
xcrun simctl spawn booted log show --last 5m --style compact \
  --predicate 'process == "Runner"' | grep "flutter:"
# Android
adb logcat -d | grep -E "MVP|flutter"
```

## 看结果时注意

- 只有 `scheduled` / `degraded` 才代表"排上了"；`degraded` 的 `reason` 说明降级原因，
  `notScheduled` / `unsupported` 是**如实结果**，不是错误提示。
- `scheduled()` 的 `systemVerified` 为 `true` 才表示"从系统侧核对过"；`false` 表示用的是本地 store。
- 事件流不可靠：没收到 `fired` 不等于没响。
- iOS 通知档未授权时**排不上**（返回 `notScheduled(authorizationDenied)`），
  而 Android 精确闹钟被撤销时是 `degraded(inexactFallback)`——两者语义不同。
