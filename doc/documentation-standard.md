# 文档维护

新增主题、追踪代码影响或排查提交时的索引变化。

<!-- topic {"group":"维护","applies_to":["AGENTS.md","doc",".githooks","tool/docs.py","tool/test_docs.py","tool/build_doc_index.sh","tool/install_git_hooks.sh"]} -->

## 查找与复核

在仓库根目录使用 Git 和 Python 3，无需安装额外包。首次运行 `tool/install_git_hooks.sh`。这会把本仓库的 hooksPath 设为 `.githooks`，已有自定义钩子时请先检查配置。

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
