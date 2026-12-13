"""Exercise dev integration with real Git and a local stand-in for GitHub."""
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPTS = Path(__file__).resolve().parents[1]


class LandTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home = Path(temp.name).resolve()
        env = {k: v for k, v in os.environ.items()
               if not k.startswith(("GIT_", "OPENBALLERN_"))}
        env.update(HOME=str(home), GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1")
        self.enter(patch.dict(os.environ, env, clear=True))
        self.addCleanup(os.chdir, Path.cwd())
        self.root = home / "repo"
        self.root.mkdir()
        os.chdir(self.root)
        self.git("init", "-q", "-b", "main")
        self.git("config", "user.name", "Agent")
        self.git("config", "user.email", "agent@example.org")
        self.git("init", "--bare", "-q", "../origin")
        self.git("remote", "add", "origin", str(home / "origin"))
        Path("scripts").mkdir()
        for name in ("worktree", "heavy"):
            shutil.copy(SCRIPTS / name, "scripts")
        self.git("add", "scripts")
        self.git("commit", "-qm", "seed")
        self.git("push", "-q", "origin", "HEAD:dev")
        tree = subprocess.check_output(["scripts/worktree", "start", "task", "docs"], text=True)
        os.chdir(tree.strip())
        Path("docs").write_text("new content\n")
        self.git("add", "docs")
        self.git("commit", "-qm", "Document task")
        self.pr = dict(number=7, url="https://github.com/example/repo/pull/7", state="OPEN",
                       isDraft=True, isCrossRepository=False, baseRefName="dev",
                       headRefName="codex/task", headRefOid=self.git("rev-parse", "HEAD"),
                       mergeable="MERGEABLE", mergeStateStatus="CLEAN", reviewDecision="",
                       statusCheckRollup=[])
        self.actions = []
        self.main = runpy.run_path(str(SCRIPTS / "land"))["main"]
        self.real_output = self.main.__globals__["output"]
        self.enter(patch.dict(self.main.__globals__, output=self.command,
                              repository=lambda: "example/repo"))
        self.enter(patch.object(sys, "argv", ["land"]))

    def enter(self, context):
        context.start()
        self.addCleanup(context.stop)

    def git(self, *args):
        return subprocess.check_output(["git", *args], text=True).strip()

    def command(self, *cmd):
        if cmd[0] != "gh":
            return self.real_output(*cmd)
        self.assertEqual(cmd[:4], ("gh", "pr", "--repo", "example/repo"))
        action = cmd[4]
        self.actions.append(action)
        if action == "list":
            return json.dumps([self.pr] if "create" in self.actions else [])
        if action == "create":
            self.assertIn("--draft", cmd)
            self.assertEqual(cmd[cmd.index("--base") + 1], "dev")
            return self.pr["url"]
        if action == "view":
            self.pr["headRefOid"] = self.git("rev-parse", "origin/codex/task")
            return json.dumps(self.pr)
        if action == "ready":
            self.pr["isDraft"] = False
        elif action == "merge":
            self.assertEqual(cmd[5:], ("7", "--merge", "--match-head-commit", self.pr["headRefOid"]))
            self.git("push", "-q", "origin", "HEAD:dev")
        else:
            self.fail(cmd)

    def test_dev_advances_recheck_and_reuse_pr(self):
        def advance_dev():
            # Another contributor integrates after the initial local checks.
            if not self.actions:
                self.git("-C", self.root, "commit", "-qm", "other task", "--allow-empty")
                self.git("-C", self.root, "push", "-q", "origin", "HEAD:dev")

        with patch.object(sys, "argv", ["land", "--", "sh", "-c", 'echo ok >> "$HOME/checks"']):
            def intercept(*cmd):
                if cmd[0] == "gh":
                    advance_dev()
                return self.command(*cmd)

            with patch.dict(self.main.__globals__, output=intercept):
                self.main()
        self.assertEqual((Path.home() / "checks").read_text(), "ok\nok\n")
        self.assertEqual(self.actions.count("create"), 1)
        self.assertEqual(self.actions.count("merge"), 1)
        self.assertEqual(self.git("rev-parse", "origin/dev"), self.git("rev-parse", "HEAD"))

    def test_uncommitted_or_failing_check_never_pushes(self):
        Path("docs").write_text("not committed")
        with self.assertRaisesRegex(SystemExit, "clean"):
            self.main()
        self.git("restore", "docs")
        with patch.object(sys, "argv", ["land", "--", "false"]):
            with self.assertRaises(subprocess.CalledProcessError):
                self.main()
        self.assertEqual(self.actions, [])
        self.assertEqual(self.git("ls-remote", "origin", "refs/heads/codex/task"), "")

    def test_existing_main_pr_refused_before_push(self):
        self.actions.append("create")
        self.pr["baseRefName"] = "main"
        with self.assertRaisesRegex(SystemExit, "Unexpected PR"):
            self.main()
        self.assertEqual(self.actions, ["create", "list"])
        self.assertEqual(self.git("ls-remote", "origin", "refs/heads/codex/task"), "")

    def test_failed_checks_stop_merge(self):
        self.pr["statusCheckRollup"] = [{"conclusion": "FAILURE"}]
        with self.assertRaisesRegex(SystemExit, "failed"):
            self.main()
        self.assertNotIn("merge", self.actions)


class BuildEntrypointTests(unittest.TestCase):
    def test_build_scripts_enter_queue_before_invoking_tools(self):
        # Fail at the first compiler invocation. Never build, install or start a service.
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp).resolve()
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(("GIT_", "OPENBALLERN_"))}
            env.update(HOME=temp, GOFLAGS="", PATH=temp + os.pathsep + env["PATH"])
            subprocess.run(["git", "init", "-q", root], env=env, check=True)
            (root / "scripts").mkdir()
            (root / "Server").mkdir()
            shutil.copy(SCRIPTS / "heavy", root / "scripts")
            for tool in ("swift", "go", "launchctl", "curl"):
                path = root / tool
                path.write_text("""#!/bin/sh
case "$0" in */launchctl|*/curl) exit 1 ;; esac
test -n "$OPENBALLERN_HEAVY_TICKET" || exit 3
echo "$GOMAXPROCS $GOFLAGS $*"
exit 42
""")
                path.chmod(0o755)
            for entry in ("bikes.sh", "build.sh", "package-server.sh", "server.sh"):
                with self.subTest(entry=entry):
                    script = shutil.copy(SCRIPTS / entry, root / "scripts")
                    cmd = [script, "start"] if entry == "server.sh" else [script]
                    result = subprocess.run(cmd, env=env, cwd=root / "Server", timeout=10,
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 42, result.stderr)
                    self.assertIn("2 -p=2 build ", result.stdout)
                    if entry in ("bikes.sh", "build.sh"):
                        self.assertIn("-j 2", result.stdout)


if __name__ == "__main__":
    unittest.main()
