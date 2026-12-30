"""Run with python3 tool/test_docs.py. All Git operations use a scratch repo."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


class DocsTest(unittest.TestCase):
    def run_cmd(self, *args, ok=True):
        env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        env.update(GIT_CONFIG_GLOBAL=str(self.root / "global.gitconfig"), GIT_CONFIG_NOSYSTEM="1")
        result = subprocess.run(args, cwd=self.root, env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, ok, result.stderr)
        return result.stdout if ok else result.stderr

    def docs(self, *args, **kwargs):
        return self.run_cmd(sys.executable, "tool/docs.py", *args, **kwargs)

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.run_cmd("git", "init", "-q")
        for folder in ("doc", "tool/ci", "src"):
            (self.root / folder).mkdir(parents=True)
        shutil.copy(Path(__file__).with_name("docs.py"), self.root / "tool")
        for name in ("AGENTS.md", "doc/handoff.md", "tool/ci/README.md", "src/a"):
            (self.root / name).touch()
        self.topic = self.root / "doc/demo.md"
        self.index = self.root / "doc/index.md"
        self.text = '# 示例\n\n摘要\n\n<!-- topic {"group":"开发","applies_to":["src"]} -->\n\n## 测试\n'
        self.topic.write_text(self.text)
        self.docs("index")
        self.run_cmd("git", "add", ".")

    def install(self, ok=True):
        tools = Path(__file__).resolve().parent
        shutil.copy(tools / "install_git_hooks.sh", self.root / "tool")
        shutil.copytree(tools.parent / ".githooks", self.root / ".githooks", dirs_exist_ok=True)
        return self.run_cmd("tool/install_git_hooks.sh", ok=ok)

    def test_install_twice_and_block_invalid_topic(self):
        self.install()
        self.install()
        self.assertEqual(self.run_cmd("git", "config", "--local", "--get-all", "core.hooksPath"), ".githooks\n")
        (self.root / "doc/plain.md").write_text("# 无元数据")
        self.run_cmd("git", "add", "doc/plain.md")
        error = self.run_cmd("git", "-c", "user.name=Test", "-c", "user.email=test@example.org",
                             "commit", "-m", "test", ok=False)
        self.assertIn("plain.md", error)

    def test_custom_hooks_path(self):
        for scope in ("--global", "--local"):
            self.run_cmd("git", "config", scope, "core.hooksPath", "custom")
            self.assertIn("custom", self.install(ok=False))
            self.assertEqual(self.run_cmd("git", "config", "--get-all", "core.hooksPath"), "custom\n")
            self.run_cmd("git", "config", scope, "--unset", "core.hooksPath")

    def test_default_hook_conflict(self):
        hook = self.root / ".git/hooks/pre-push"
        hook.parent.mkdir(exist_ok=True)
        hook.touch(mode=0o755)
        self.assertIn("pre-push", self.install(ok=False))
        self.run_cmd("git", "config", "--get", "core.hooksPath", ok=False)

    def test_staged_snapshot(self):
        self.topic.write_text(self.text.replace("摘要", "已暂存"))
        self.run_cmd("git", "add", "doc/demo.md")
        self.topic.write_text(self.text.replace("摘要", "未暂存"))
        self.index.write_text("工作区修改")
        self.docs("hook")
        staged = self.run_cmd("git", "show", ":doc/index.md")
        self.assertIn("已暂存", staged)
        self.assertNotIn("未暂存", staged)
        self.assertEqual(self.index.read_text(), "工作区修改")

    def test_paths(self):
        self.assertIn("demo.md", self.docs("affected", "./src/a"))
        self.assertNotIn("demo.md", self.docs("affected", "src2/a"))
        self.assertIn("src/a", self.docs("review"))
        (self.root / "src/a").unlink()
        self.assertIn("关联路径", self.docs("check", ok=False))

    def test_links_and_deletion(self):
        self.topic.write_text(self.text + "[标题](#测试)\n```\n[x](missing.md)\n```\n")
        self.docs("check")
        self.topic.write_text(self.text + "[错误](#不存在)")
        self.assertIn("无效链接", self.docs("check", ok=False))
        self.topic.unlink()
        self.assertIn("过期", self.docs("check", ok=False))
        self.docs("index")
        self.docs("index", "--check")
        self.assertNotIn("demo.md", self.index.read_text())

    def test_new(self):
        self.docs("new", "test-one", "主题")
        self.docs("new", "test-one", "覆盖", ok=False)
        self.docs("new", "../escape", "主题", ok=False)
        self.docs("check", ok=False)


if __name__ == "__main__":
    unittest.main()
