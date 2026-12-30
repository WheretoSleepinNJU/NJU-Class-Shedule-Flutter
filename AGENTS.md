# 南哪课表开发指南

- 先看[文档索引](doc/index.md)，按「何时读」选读相关章节。已知改动路径时，用 `python3 tool/docs.py affected <路径>` 查找关联主题。
- 接手未完成的工作时，先看[当前交接](doc/handoff.md)。
- 每次开始[核心开发](doc/documentation-standard.md#核心开发)前运行 `tool/install_git_hooks.sh` 确认文档钩子已接入，遇到冲突时按[接入指南](doc/documentation-standard.md#安装提交钩子)处理。
- Flutter 命令统一使用 `.fvm/flutter_sdk/bin/flutter`。环境与依赖问题查 [Flutter SDK 工作流](doc/flutter-fvm.md)，构建与 CI 查[三端构建说明](tool/ci/README.md)。
- 提交前运行 `python3 tool/docs.py review`，按[提交前复核](doc/documentation-standard.md#提交前复核)同步更新文档并记录重要决策的原因。
