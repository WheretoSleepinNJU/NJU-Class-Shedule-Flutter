#!/usr/bin/env python3
"""Maintain the project documentation from a worktree or Git index."""
import argparse
import json
import os
import posixpath
import re
import subprocess
import sys
from pathlib import Path
from urllib.parse import unquote, urlsplit

INDEX = "doc/index.md"
GROUPS = ("开发", "功能", "平台", "维护")
SLUG = r"[a-z0-9]+(?:-[a-z0-9]+)*"


def git(*args, data=None):
    return subprocess.check_output(["git", *args], input=data)


def paths(*args):
    return {os.fsdecode(p) for p in git(*args, "-z").split(b"\0") if p}


def topics(files, read):
    for name in sorted(files):
        if not re.fullmatch(r"doc/[^/]+\.md", name) or name in (INDEX, "doc/handoff.md"):
            continue
        if not re.fullmatch(rf"doc/{SLUG}\.md", name):
            raise ValueError(f"{name} 请用小写 kebab-case 文件名")
        parts = read(name).strip().split("\n\n", 3)
        if len(parts) != 4 or not parts[0].startswith("# "):
            raise ValueError(f"{name} 需要标题、摘要、关联信息和正文")
        heading, summary, header, _ = parts
        title = heading[2:].strip()
        match = re.fullmatch(r"<!-- topic (.+) -->", header)
        if not match or not title or not summary.strip() or re.search(r"[|\n]", title + summary):
            raise ValueError(f"{name} 请检查标题、单行摘要和 topic 注释")
        meta = json.loads(match[1])
        group, targets = meta["group"], meta["applies_to"]
        if group not in GROUPS or not isinstance(targets, list):
            raise ValueError(f"{name} 分组或路径列表无效")
        for target in targets:
            if not isinstance(target, str) or target == name or not any(
                    p == target or p.startswith(target + "/") for p in files):
                raise ValueError(f"{name} 关联路径无效 {target}")
        yield group, name, title, summary, targets


def render(rows, files):
    lines = ["# 南哪课表开发文档", "", "<!-- 由 tool/docs.py 生成 -->", "",
             "[当前交接](handoff.md) · [开发约定](../AGENTS.md) · [三端构建](../tool/ci/README.md)",
             "", "| 分组 | 主题 | 何时读 |", "| --- | --- | --- |"]
    for group, name, title, summary, _ in sorted(rows, key=lambda row: GROUPS.index(row[0])):
        lines.append(f"| {group} | [{title}]({name[4:]}) | {summary} |")
    lines += ["", "## 决策记录", ""]
    for path in sorted(files, reverse=True):
        if re.fullmatch(r"doc/timeline/\d{4}-(0[1-9]|1[0-2])\.md", path):
            lines.append(f"- [{Path(path).stem}]({path[4:]})")
    return "\n".join(lines).rstrip() + "\n"


def prose(text):
    fence = None
    for number, line in enumerate(text.splitlines(), 1):
        mark = re.match(r"^ {0,3}(`{3,}|~{3,})", line)
        if mark and not fence:
            fence = mark[1]
        elif fence:
            if line.strip().startswith(fence):
                fence = None
        else:
            yield number, re.sub(r"`([^`]+)`", r"\1", line) if line.startswith("#") else re.sub(r"`[^`]*`", "", line)


def anchors(text):
    ids = set()
    for _, line in prose(text):
        if re.match(r"^#{1,6} ", line):
            base = re.sub(r"[^\w -]", "", line.lstrip("# ").strip().lower()).replace(" ", "-")
            slug, n = base, 0
            while slug in ids:
                n += 1
                slug = f"{base}-{n}"
            ids.add(slug)
    return ids


def check_links(files, read):
    errors = []
    for name in sorted(files):
        if name != "AGENTS.md" and not (name.startswith("doc/") and name.endswith(".md")):
            continue
        if name.startswith("doc/timeline/") and not re.fullmatch(r"doc/timeline/\d{4}-(0[1-9]|1[0-2])\.md", name):
            errors.append(f"{name} 请按 YYYY-MM.md 命名")
        for n, line in prose(read(name)):
            for url in re.findall(r"\]\(([^\s)]+)", line):
                link = urlsplit(url)
                if link.scheme or link.netloc:
                    continue
                path = unquote(link.path)
                target = posixpath.normpath(posixpath.join(posixpath.dirname(name), path)) if path else name
                if path.startswith("/"):
                    target = posixpath.normpath(path.lstrip("/"))
                if target not in files:
                    if target == "." or any(p.startswith(target + "/") for p in files):
                        continue
                elif not link.fragment:
                    continue
                elif re.fullmatch(r"L\d+(-L\d+)?", link.fragment):
                    nums = [int(x) for x in link.fragment[1:].split("-L")]
                    if 1 <= nums[0] <= nums[-1] <= len(read(target).splitlines()):
                        continue
                elif target.endswith(".md") and unquote(link.fragment) in anchors(read(target)):
                    continue
                errors.append(f"{name}:{n} 无效链接 {url}")
    if errors:
        raise ValueError("\n".join(errors))


def stage(content, files):
    # Never stage worktree text, even when the index was partially staged.
    old = git("show", ":" + INDEX) if INDEX in files else None
    if old == content:
        return
    oid = git("hash-object", "-w", "--stdin", data=content).decode().strip()
    git("update-index", "--add", "--cacheinfo", "100644", oid, INDEX)
    dest = Path(INDEX)
    if (dest.read_bytes() if dest.exists() else None) in (old, content):
        dest.write_bytes(content)
    else:
        print("已保留工作区索引改动，请复核后运行 python3 tool/docs.py index", file=sys.stderr)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices="new index check affected review hook".split())
    parser.add_argument("args", nargs="*")
    parser.add_argument("--check", action="store_true")
    opts = parser.parse_args()
    cmd, args = opts.action, opts.args
    if opts.check:
        if cmd != "index":
            parser.error("--check 仅用于 index")
        cmd = "check"
    if cmd == "new":
        if len(args) not in (2, 3) or not re.fullmatch(SLUG, args[0]) or args[0] in ("index", "handoff"):
            parser.error("new <slug> <标题> [开发|功能|平台|维护]")
        group = args[2] if len(args) == 3 else GROUPS[0]
        if group not in GROUPS:
            parser.error("分组无效")
        with Path(f"doc/{args[0]}.md").open("x", encoding="utf8") as out:
            out.write(f'# {args[1]}\n\n\n\n<!-- topic {{"group":"{group}","applies_to":[]}} -->\n\n')
        print("请填写第二段摘要、关联路径和正文")
        return
    staged = cmd in ("review", "hook")
    files = paths("ls-files", "--cached")
    if not staged:
        files |= paths("ls-files", "--others", "--exclude-standard")
        files -= paths("ls-files", "--deleted")
    def read(name):
        return git("show", ":" + name).decode() if staged else Path(name).read_text(encoding="utf8")
    rows = list(topics(files, read))
    if staged or cmd == "affected":
        if not staged and not args:
            parser.error("affected <路径...>")
        changed = paths("diff", "--cached", "--name-only", "--no-renames") if staged else set(map(posixpath.normpath, args))
        for _, name, _, summary, targets in rows:
            hits = sorted(p for p in changed if any(p == t or p.startswith(t + "/") for t in targets))
            if hits and (cmd != "hook" or name not in changed):
                print(name, summary, "" if cmd == "hook" else ", ".join(hits))
        if cmd != "hook":
            return
    content = render(rows, files)
    if staged:
        stage(content.encode(), files)
    elif cmd == "index":
        Path(INDEX).write_bytes(content.encode())
    else:
        if INDEX not in files or read(INDEX) != content:
            raise ValueError("索引已过期，请运行 python3 tool/docs.py index")
        check_links(files, read)


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    try:
        main()
    except (ValueError, OSError, KeyError, TypeError, subprocess.CalledProcessError) as exc:
        sys.exit(str(exc))
