# 文档维护

判断贡献范围、安装提交钩子、维护主题或排查索引变化。

<!-- topic {"group":"维护","applies_to":["AGENTS.md","doc",".githooks","tool/docs.py","tool/test_docs.py","tool/build_doc_index.sh","tool/install_git_hooks.sh"]} -->

## 贡献范围

按本次变更的实际影响划分，同一位贡献者的不同 PR 可以属于不同类别。

### 核心开发

凡是改变客户端或原生平台行为、共享接口、全局配置、构建依赖、测试、开发工具或项目规范与设计决策的改动，都属于核心开发。涉及共享脚本或配置结构的修改也在此范围内。核心开发必须启用本地提交钩子，混合变更按核心开发处理。

例如，修改某校的登录地址或课程表选择器属于外围贡献。即使只为一所学校服务，只要需要调整客户端导入流程、改变课程字段含义或修改全局配置 `api/importVisibility.json`，就属于核心开发。

### 外围贡献

仅沿用现有接口增改 `api/schoolList.json` 中的学校条目、调整 `api/tools/` 下的学校专用脚本，或修正文档中的错字、排版和失效链接时，可免装钩子。修改 `doc/` 仍须遵守文档规范。

## 安装提交钩子

每次开始核心开发前，在仓库根目录运行 `tool/install_git_hooks.sh`。脚本检查仓库钩子是否可执行，已启用时直接返回，否则在无冲突时将本仓库的 `core.hooksPath` 设为 `.githooks`。提交检查需要 Python 3。

### 已有钩子时如何接入

自定义接入由开发者或 Agent 核对。若现有流程已执行文档检查并传递失败状态，可直接继续开发，无需重复接入。

如果已有自定义路径（包括全局配置）或默认目录下已有可执行钩子，脚本会退出并保留原配置。用 `git config --show-origin --get core.hooksPath` 查看配置来源，未配置时用 `git rev-parse --git-path hooks` 查看默认目录。保留原有钩子，在现有流程中增加一步，从本仓库根目录执行以下命令，并让失败状态阻止提交。共享钩子需将这一步限定在本仓库。

```sh
.githooks/pre-commit || exit $?
```

## 提交前复核

代码暂存后，趁开发上下文完整，复核关联主题。事实发生变化时同步更新说明，有重要决策时记录原因、约束和取舍。将文档与代码一起暂存。

```sh
python3 tool/docs.py affected api/schoolList.json lib/Pages/Import
python3 tool/docs.py review
```

前者按仓库相对路径反查主题，目录匹配其下所有文件。后者读取暂存区，列出需要复核的路径。只有事实或决策改变时才需要修改正文。

## 编写主题

```sh
python3 tool/docs.py new widget-refresh 小组件刷新 平台
```

在 `doc/` 下用小写短横线文件名。第一段为一级标题，第二段用一行概括何时阅读。第三段用 HTML 注释填写 JSON，最后写正文。各段之间空一行。分组可选开发、功能、平台、维护。关联路径指向仓库内文件或目录。

```md
# 小组件刷新

排查 Android 桌面小组件刷新时机。

<!-- topic {"group":"平台","applies_to":["android/app"]} -->

记录触发条件、验证方式和限制。
```

重要决策在 `doc/timeline/YYYY-MM.md` 说明日期、取舍并链接主题。[交接页](handoff.md)只列仍需跟进的事项。临时调研留在 `reference/`，避免写入凭据和个人路径。

## 生成与检查

```sh
python3 tool/docs.py index
python3 tool/docs.py check
```

生成的 [索引](index.md) 无需手改。检查覆盖主题格式、关联路径、索引时效和文档内常用行内相对链接，包括 Markdown 标题和源码行号。外部网址与引用式链接不在检查范围内。

提交钩子从暂存区生成索引，关联提醒不阻止提交。若索引另有未暂存修改，钩子仅更新暂存区。检查失败时核对新增文件是否已暂存。可用 `tool/build_doc_index.sh --check` 执行相同的工作区检查。
