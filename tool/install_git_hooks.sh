#!/bin/sh
set -eu

cd "$(dirname "$0")/.."

conflict() {
    printf '%s\n' "$1" '未修改配置。请按 doc/documentation-standard.md 将文档检查接入现有 pre-commit。' >&2
    exit 1
}

if [ ! -x .githooks/pre-commit ]; then
    echo '.githooks/pre-commit 缺失或不可执行。' >&2
    exit 1
fi

if path=$(git config --get core.hooksPath); then
    case "$path" in
        .githooks|.githooks/|./.githooks|./.githooks/)
            echo '文档钩子已安装。'
            exit 0 ;;
        *) conflict "已配置 core.hooksPath=$path" ;;
    esac
else
    status=$?
    [ "$status" -eq 1 ] || exit "$status"
fi

# hooksPath 会替换整个钩子目录，包括 pre-commit 以外的钩子。
hooks=$(git rev-parse --git-path hooks)
for hook in "$hooks"/*; do
    case "$hook" in *.sample) continue ;; esac
    if [ -f "$hook" ] && [ -x "$hook" ]; then
        conflict "发现已有钩子 $hook"
    fi
done

git config --local core.hooksPath .githooks
echo '已为当前仓库安装文档钩子。'
