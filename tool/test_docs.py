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
