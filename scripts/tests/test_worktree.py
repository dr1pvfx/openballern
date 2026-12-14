"""End-to-end tests with a private HOME and a local bare origin."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "worktree"


class WorktreeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home = Path(temp.name).resolve()
        self.root = home / "repo"
        self.root.mkdir()
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_")}
        self.env.update(HOME=str(home), GIT_CONFIG_NOSYSTEM="1",
                        GIT_CONFIG_GLOBAL=os.devnull)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Agent")
        self.git("config", "user.email", "agent@example.org")
        self.git("init", "--bare", "-q", "../origin")
        self.git("remote", "add", "origin", str(home / "origin"))
        (self.root / ".gitignore").write_text(".build/\n.env\n")
        (self.root / "Preview").mkdir()
        (self.root / "Preview/image").touch()
        (self.root / "source").touch()
        self.git("add", ".")
        self.git("commit", "-qm", "seed")
        self.git("push", "origin", "HEAD:dev")
        (self.root / ".build").mkdir()
        (self.root / ".build/large").touch()

    def git(self, *args, cwd=None):
        return subprocess.check_output(["git", *args], env=self.env, cwd=cwd or self.root,
                                       stderr=subprocess.PIPE, text=True).strip()

    def cli(self, *args, cwd=None, fail=False, stdin=False):
        result = subprocess.run([sys.executable, "-" if stdin else SCRIPT, *args],
                                input=SCRIPT.read_text() if stdin else None,
                                cwd=cwd or self.root, env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, not fail, result)
        return (result.stderr if fail else result.stdout).strip()

    def test_sparse_bootstrap_and_normalization(self):
        tree = Path(self.cli("start", "first", "./Sources//Butler/", stdin=True))
        self.assertEqual(self.git("branch", "--show-current", cwd=tree), "codex/first")
        self.assertEqual(self.git("status", "--porcelain", cwd=tree), "")
        self.assertTrue((tree / "source").exists())
        self.assertFalse((tree / ".build").exists())
        self.assertFalse((tree / "Preview").exists())
        self.assertTrue((self.root / "Preview/image").exists())
        for path in ["sources", "Sources/Butler/file", "SOURCES/Butler/", ".git", "../x", "*", "/x"]:
            self.cli("start", "other", path, fail=True)
        second = Path(self.cli("start", "second", "Sources/Butlers", cwd=tree))
        self.cli("claim", "Sources", "Free", cwd=second, fail=True)
        self.assertNotIn("Free", self.cli("status"))
        self.cli("claim", "Preview/image", cwd=tree)
        self.assertTrue((tree / "Preview/image").exists())
        self.assertFalse((second / "Preview").exists())
        full = Path(self.cli("start", "full", "Preview/video", cwd=second))
        self.assertTrue((full / "Preview/image").exists())
        self.assertEqual(self.git("status", "--porcelain", cwd=tree), "")

    def test_concurrent_claim_and_registration_lifecycle(self):
        procs = [subprocess.Popen([sys.executable, SCRIPT, "start", name, "same path"],
                                  cwd=self.root, env=self.env, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE, text=True) for name in ("left", "right")]
        results = [(p.communicate(timeout=10), p.returncode) for p in procs]
        self.assertEqual(sorted(code for _, code in results), [0, 1], results)
        tree = Path(next(out.strip() for (out, _), code in results if not code))
        self.git("worktree", "remove", tree)
        self.assertEqual(self.cli("status"), "")
        replacement = Path(self.cli("start", "replacement", "same path", "Preview"))
        self.assertTrue((replacement / "Preview/image").exists())

    def test_check_both_sides_of_rename_and_safe_finish(self):
        tree = Path(self.cli("start", "change", "folder"))
        (tree / "folder").mkdir()
        self.git("mv", "source", "folder/dest", cwd=tree)
        self.git("commit", "-qm", "rename", cwd=tree)
        self.assertIn("source", self.cli("check", cwd=tree / "folder", fail=True))
        self.cli("claim", "source", cwd=tree)
        self.cli("check", cwd=tree / "folder")
        self.cli("finish", "change", fail=True)
        self.git("push", "origin", "codex/change:dev")
        self.cli("finish", "change", cwd=tree, fail=True)
        for stray in ["folder/dest", "new", ".env"]:
            path = tree / stray
            path.write_text("keep")
            self.cli("finish", "change", fail=True)
            self.assertEqual(path.read_text(), "keep")
            path.unlink()
            if stray == "folder/dest":
                self.git("restore", stray, cwd=tree)
        (tree / ".build").mkdir()
        (tree / ".build/cache").touch()
        self.cli("finish", "change", stdin=True)
        self.assertFalse(tree.exists())
        self.assertEqual(self.cli("status"), "")
        self.assertTrue((self.root / ".build/large").exists())
        self.assertEqual(self.git("branch", "--show-current"), "main")

    def test_adopt_only_matching_linked_checkout(self):
        self.cli("claim", "unowned", fail=True)
        tree = Path(self.env["HOME"]) / ".codex/worktrees/existing/repo"
        self.git("worktree", "add", "-b", "codex/existing", tree, "HEAD")
        self.cli("finish", "existing", fail=True)
        self.cli("claim", "source", cwd=tree)
        self.git("switch", "-c", "codex/unrelated", cwd=tree)
        self.cli("finish", "existing", fail=True)
        self.cli("claim", "source", cwd=tree, fail=True)
        self.assertIn("source", self.cli("status"))


if __name__ == "__main__":
    unittest.main()
