# Upstream vendoring and local changes

- Upstream: https://github.com/gdelataillade/alarm
- Pinned commit: `7931db2ae8e6df51fedda7a9d6cc7bd45cee4d7e`
- License: MIT; the upstream `LICENSE` text is retained in this directory.
- Vendored runtime surface: only Android `AudioService.kt` and its minimal
  `VolumeFadeStep` data type. The service is used for alarm audio playback with
  `AudioAttributes.USAGE_ALARM`; all alarm scheduling and control code is local.

## Selection and local changes

1. Kept upstream `AudioService.kt` as the audio player implementation. Its
   dependency on the upstream generated settings model was removed by replacing
   `models/VolumeSettings.kt` with only the `VolumeFadeStep` type required by
   the audio service. Audio configuration, Pigeon bindings, and other volume
   controls are not included.
2. Deleted the upstream Android `AndroidManifest.xml`,
   `AlarmPlugin.kt`, `AlarmReceiver.kt`, `AlarmService.kt`, `BootReceiver.kt`,
   `AlarmApiImpl.kt`, generated Flutter bindings, `AlarmSettings.kt`,
   `HostAlarmEvent.kt`, `NotificationSettings.kt`, upstream `AlarmScheduler.kt`,
   `AlarmStorage.kt`, `NotificationService.kt`, and the remaining Android
   services/models. The upstream blank audio resource and both upstream
   `assets/` trees were deleted; the retained audio service uses the device
   alarm URI by default and no vendored asset.
3. Deleted upstream `lib/`, `example/`, `test/`, `pigeons/`, `ios/`, `help/`,
   `.github/`, `.vscode/`, and metadata/build files (`pubspec.yaml`,
   `pubspec.lock`, `build.yaml`, `analysis_options.yaml`, `README.md`,
   `CHANGELOG.md`, `.metadata`, `.gitignore`, Android Gradle files and
   ProGuard rules). The nested `.git` directory was removed; this directory is
   a source snapshot, not a submodule or package dependency.
4. Upstream scheduling, `AlarmReceiver`, `AlarmService`, `BootReceiver`,
   storage, notification, and Flutter API code are not used. `SystemAlarmPlugin`,
   stable PendingIntent identity, durable rebuild records, event journal,
   notification construction, service lifecycle, action receiver, lock-screen
   Activity, and restore receiver are independently implemented for this package.
5. The plugin manifest is package-owned rather than copied from upstream:
   `USE_EXACT_ALARM` is not declared; only `SCHEDULE_EXACT_ALARM` is declared.
   All package receivers, the ringing service, and the Activity are
   `exported="false"`.
6. No upstream short-delay `Handler.postDelayed` scheduling path is included.
   Every scheduled alarm is represented by an AlarmManager PendingIntent and
   can be cancelled by its stable identity.
7. No upstream “fallback still succeeded” result semantics are used. Exact
   permission absence or a caught `SecurityException` schedules an inexact
   alarm only when that fallback call succeeds, returning
   `degraded(inexactFallback)` with `exact=false`. Failed fallback calls return
   `notScheduled`.
8. Boot/time/time-zone/package-replacement restoration is implemented locally
   and only re-arms persisted AlarmManager records. It never starts the ringing
   foreground service from a boot receiver.

The package's `android/build.gradle` includes the vendored Kotlin source with
`sourceSets.main.java.srcDir('../third_party/alarm/android/src/main/kotlin')`.
It does not declare the vendored tree as a dependency.

The upstream repository was reachable and the requested vendoring path was
used. Audio playback reuses upstream source; notification, full-screen Activity,
foreground-service lifecycle, and scheduling are local implementations.
