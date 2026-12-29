/// 平台环境变化。调用方据此决定是否重算 desired 并重新 `sync()`。
enum AlarmEnvironmentKind {
  /// 设备时区变化。库不会自动移动已排程闹钟。
  timeZoneChanged,

  /// 系统时间被手动修改。
  timeChanged,

  /// 设备重启完成（Android alarm 已被清空）。
  bootCompleted,

  /// 应用包被替换 / 更新。
  packageReplaced,

  /// 某项授权被授予。
  permissionGranted,

  /// 疑似授权被撤销。多数平台没有撤销广播，只能在复查时发现。
  permissionRevokedSuspected,

  /// 疑似被 force-stop / 冻结。只能在下次启动后判断。
  forceStoppedSuspected,
}
