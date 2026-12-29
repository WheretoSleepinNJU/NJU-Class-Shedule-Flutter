# 南哪课表开发指南

## 按需查阅项目文档

仓库的 `doc/` 目录收录了开发指南、功能说明和设计决策。涉及项目架构、Flutter、依赖解析、CocoaPods、iOS Simulator 或功能流程时，先看[文档索引](doc/index.md)，按「何时读」选取与任务相关的章节，无需通读全部文档。

- 已知要改的文件或目录时，运行 `python3 tool/docs.py affected <路径>` 反查主题，例如 `python3 tool/docs.py affected lib/Pages/Import`。
- 接手未完成的工作时，查[当前交接](doc/handoff.md)。要了解过去的取舍，查[按月整理的决策记录](doc/index.md#决策记录)。
- 配置开发环境或排查依赖问题时，查 [Flutter SDK 工作流](doc/flutter-fvm.md)。调整学校配置或解析脚本时，查[学校课表导入](doc/school-import.md)。

`reference/` 仅存放临时记录和背景材料。

## Flutter 开发环境

Flutter SDK 由 `tool/ci/bootstrap.sh` 按 `.fvmrc` 固定的版本 checkout 到仓库内 `.fvm/flutter_sdk`，同时把 `external/` 下的本地依赖拉到指定 commit。首次使用或切换版本后先执行：

```bash
bash tool/ci/bootstrap.sh
```

之后统一使用仓库内 SDK，不再使用全局 `fvm`：

```bash
.fvm/flutter_sdk/bin/flutter pub get
.fvm/flutter_sdk/bin/flutter run
```

当 OHOS 环境报错时，先 `source tool/setup_ohos_env.sh`，再执行上述命令。

## 构建与文档维护

- 构建、依赖与 CI 流程以 [`tool/ci/README.md`](tool/ci/README.md) 和 [`.github/workflows/build.yml`](.github/workflows/build.yml) 为准；本地环境需与 CI 保持一致，不要混用全局 FVM 版本。
- 依赖、Pod 或 Xcode 构建失败时，先查参考文档，再检查 `git status` 和 `pubspec.lock`，避免无意升级或覆盖已有修复。
- 稳定文档索引由 Git `pre-commit` hook 自动生成；修改或新增 `doc/*.md` 后不要手工编辑 `doc/index.md`。首次使用仓库时运行 `tool/install_git_hooks.sh`。
- 稳定文档规范见 [`doc/documentation-standard.md`](doc/documentation-standard.md)；文档描述的事实发生变化时，在同一变更中更新对应主题文档。

提交前用 `python3 tool/docs.py review` 查看暂存区关联路径。修改文档后运行 `python3 tool/docs.py index` 和 `python3 tool/docs.py check`。
