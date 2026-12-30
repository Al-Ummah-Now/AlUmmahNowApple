import os
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
XCRUN = """#!/bin/bash
echo "$*" >>"$FAKE/calls"
case "$*" in
  *bootstatus*) exit "${BOOT:-0}" ;;
  *"launchctl list") printf '12\\t0\\tcom.apple.SpringBoard\\n%b' "${LEFT:-}" ;;
esac
"""
# The load of each look, the last one for ever.
SYSCTL = """#!/bin/bash
n=$(cat "$FAKE/n" 2>/dev/null || echo 1); echo $((n + 1)) >"$FAKE/n"
loads=($LOADS); ((n > ${#loads[@]})) && n=${#loads[@]}
echo "{ ${loads[n - 1]} 300.00 200.00 }"
"""


class QuietTests(unittest.TestCase):
    """quiet and calm of simulator-runtime.sh, with the simulator and the Mac's load replaced."""

    def run_function(self, command, **settings):
        with tempfile.TemporaryDirectory() as folder:
            for name, text in (("xcrun", XCRUN), ("sysctl", SYSCTL)):
                tool = pathlib.Path(folder) / name
                tool.write_text(text)
                tool.chmod(0o755)
            env = {k: v for k, v in os.environ.items() if k != "CI" and not k.startswith("AUN_")}
            env.update({"PATH": f"{folder}:{env['PATH']}", "FAKE": folder, "AUN_CALM_POLL": "0.2", **settings})
            script = f"set -euo pipefail; source scripts/simulator-runtime.sh; {command}"
            done = subprocess.run(["bash", "-c", script], cwd=ROOT, env=env, capture_output=True, text=True, timeout=60)
            calls = pathlib.Path(folder) / "calls"
            self.calls = calls.read_text() if calls.exists() else ""
            looks = pathlib.Path(folder) / "n"
            self.looks = int(looks.read_text()) - 1 if looks.exists() else 0
            self.assertEqual(done.returncode, 0, done.stderr)
            return done.stdout

    def test_each_job_is_switched_off_for_good_and_now(self):
        out = self.run_function("quiet udid")
        for job in ("apsd", "chronod", "SafariBookmarksSyncAgent"):
            for verb in ("disable", "bootout"):
                self.assertIn(f"simctl spawn udid launchctl {verb} user/foreground/com.apple.{job}\n", self.calls)
        self.assertIn("still there: none", out)

    def test_a_job_that_stays_is_named(self):
        self.assertIn("still there: apsd\n", self.run_function("quiet udid", LEFT="7\\t0\\tcom.apple.apsd\\n"))

    def test_a_simulator_that_did_not_boot_is_left_alone(self):
        self.assertIn("nothing switched off", self.run_function("quiet udid", BOOT="1"))
        self.assertNotIn("launchctl", self.calls)

    def test_tests_wait_until_the_load_is_low(self):
        out = self.run_function("calm", LOADS="420.5 80.2 9.9")
        self.assertRegex(out, r"^Load 420 before the tests, 9 after waiting \d+ s")

    def test_a_calm_mac_does_not_wait(self):
        # Counted in looks: the shell's whole seconds may tick over while nothing waits.
        self.assertIn("Load 3 before the tests, 3 after waiting", self.run_function("calm", LOADS="3.1"))
        self.assertEqual(self.looks, 1)

    def test_the_wait_has_a_limit(self):
        out = self.run_function("calm", LOADS="300.0", AUN_CALM_LIMIT="2")
        self.assertRegex(out, r"300 after waiting [23] s")


if __name__ == "__main__":
    unittest.main()
