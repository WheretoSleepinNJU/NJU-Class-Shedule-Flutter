# Flutter SDK 工作流

初始化开发环境、切换 SDK 或排查依赖与 CI 不一致的问题。

<!-- topic {"group":"开发","applies_to":[".fvmrc","tool/ci","pubspec.yaml","pubspec.lock",".github/workflows/build.yml"]} -->

## 初始化与切换版本

`tool/ci/bootstrap.sh` 使用与 `.fvmrc` 对齐的固定提交，将 SDK 安装到 `.fvm/flutter_sdk`，同时拉取 `external/` 下的依赖。脚本内的 `PUB_CACHE` 指向仓库内的 `.fvm/pub-cache`。遇到 OHOS 环境错误时，先运行 `source tool/setup_ohos_env.sh`。需要中国大陆镜像时，在加载脚本前执行 `export USE_CN_FLUTTER_MIRROR=1`。

```bash
bash tool/ci/bootstrap.sh
```

首次使用、合并上游后 `.fvmrc` 变化、或 `pubspec.lock` 变化时都要重新执行。脚本最后会跑 `flutter pub get --enforce-lockfile`，锁文件与 `pubspec.yaml` 不一致会直接失败。

## 高频命令

```bash
.fvm/flutter_sdk/bin/flutter pub get
.fvm/flutter_sdk/bin/flutter run
```

如果只是验证已有依赖和构建产物，优先使用 `--no-pub`，避免重新解析依赖并改写 `pubspec.lock`。运行前先检查：

```bash
git status --short --branch
```

依赖解析产生的锁文件变化必须审阅后再保留；CI 会校验 `pubspec.lock` 与 `ios/Podfile.lock` 在构建后没有变化。

## 与 CI 保持一致

[`.github/workflows/build.yml`](../.github/workflows/build.yml) 使用同一个 `bootstrap.sh`，三端产物分别在 Android / iOS / OHOS 上构建。本地排查构建问题时应先确认跑的是仓库内 SDK：

```bash
.fvm/flutter_sdk/bin/flutter --version
```

版本与 `.fvmrc` 不一致时重新执行 `bootstrap.sh`，不要回退到全局 `fvm`。
