"""Small subprocess integration tests. No compiler or network required."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest


HEAVY = Path(__file__).resolve().parents[1] / "heavy"
WORK = """
import os, time
from pathlib import Path
Path('started').write_text(str(os.getpid()))
deadline = time.monotonic() + 15
while not Path('finish').exists() and time.monotonic() < deadline:
    time.sleep(0.02)
"""


class HeavyTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()
        self.other = self.root / "other checkout"
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(("GIT_", "OPENBALLERN_"))}
        for path in (self.root, self.other):
            subprocess.run(["git", "init", "-q", path], env=self.env, check=True)
        # Simulate linked worktrees with distinct working dirs and one common dir.
        (self.other / ".git/commondir").write_text(f"{self.root}/.git\n")
        self.env["GOFLAGS"] = "-trimpath"

    def invoke(self, *args):
        return subprocess.run([HEAVY, *args], env=self.env, cwd=self.root,
                              capture_output=True, text=True, timeout=8)

    def status(self):
        result = self.invoke("status")
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.strip()

    def start(self, path):
        job = subprocess.Popen([HEAVY, "--", sys.executable, "-c", WORK],
                               env=self.env, cwd=path, stderr=subprocess.DEVNULL)

        def finish():
            (path / "finish").touch()
            job.wait(timeout=5)

        self.addCleanup(finish)
        return job

    def eventually(self, condition):
        deadline = time.monotonic() + 5
        while not condition():
            if time.monotonic() >= deadline:
                self.fail(f"Timed out with queue: {self.status()}")
            time.sleep(0.03)

    def test_fifo_across_checkouts(self):
        third = self.root / "subdirectory"
        third.mkdir()
        one = self.start(self.root)
        self.eventually((self.root / "started").exists)
        two = self.start(self.other)
        self.eventually(lambda: "waiting 1" in self.status())
        three = self.start(third)
        self.eventually(lambda: "waiting 2" in self.status())
        self.assertIn(f"running pid={one.pid}", self.status())
        self.assertFalse((self.other / "started").exists())
        (self.root / "finish").touch()
        self.eventually((self.other / "started").exists)
        self.assertFalse((third / "started").exists())
        (self.other / "finish").touch()
        self.eventually((third / "started").exists)
        (third / "finish").touch()
        for job in (one, two, three):
            self.assertEqual(job.wait(timeout=5), 0)
        self.assertEqual(self.status(), "idle")

    def test_cancel_waiter_and_running_job(self):
        owner = self.start(self.root)
        self.eventually((self.root / "started").exists)
        waiter = self.start(self.other)
        self.eventually(lambda: "waiting" in self.status())
        waiter.terminate()
        waiter.wait(timeout=5)
        self.assertNotIn("waiting", self.status())
        owner.terminate()
        self.assertEqual(owner.wait(timeout=5), 143)
        self.assertFalse((self.other / "started").exists())
        self.assertEqual(self.status(), "idle")

    def test_killed_launcher_does_not_release_live_child(self):
        owner = self.start(self.root)
        self.eventually((self.root / "started").exists)
        owner.kill()
        owner.wait(timeout=5)
        self.start(self.other)
        self.eventually(lambda: "waiting" in self.status())
        self.assertFalse((self.other / "started").exists())
        (self.root / "finish").touch()
        self.eventually((self.other / "started").exists)

    def test_nested_command_preserves_status_and_args(self):
        result = self.invoke("--", HEAVY, "--", "sh", "-c",
                             'printf "%s" "$1"; exit 42', "sh", "one $argument")
        self.assertEqual(result.returncode, 42, result.stderr)
        self.assertEqual(result.stdout, "one $argument")
        self.assertEqual(self.status(), "idle")

    def test_command_error_releases_slot(self):
        result = self.invoke("--", "./missing-command")
        self.assertEqual(result.returncode, 127)
        self.assertEqual(self.status(), "idle")

    def test_job_defaults(self):
        swift = self.root / "swift"
        swift.write_text('#!/bin/sh\necho "$OPENBALLERN_JOBS $GOMAXPROCS $GOFLAGS $*"\n')
        swift.chmod(0o755)
        for subcommand in ("test", "build", "run"):
            result = self.invoke("--", swift, subcommand)
            self.assertEqual(result.stdout.strip(), f"2 2 -trimpath -p=2 {subcommand} -j 2")
        result = self.invoke("--", swift, "test", "--parallel", "-j", "1")
        self.assertIn("test --num-workers 2 --parallel -j 1", result.stdout)


if __name__ == "__main__":
    unittest.main()
