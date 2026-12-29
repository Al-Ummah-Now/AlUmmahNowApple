"""scripts/ci.sh and scripts/launch_check.sh against a made-up xcodebuild and simulator: what is kept when it hangs."""

import concurrent.futures
import gzip
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
UDID = "11111111-2222-3333-4444-555555555555"
XCRUN = f"""#!/bin/bash
case "$*" in
  "simctl list -j runtimes") echo '{{"runtimes": [{{"identifier": "com.apple.CoreSimulator.SimRuntime.iOS-27-2", "version": "27.2", "isAvailable": true}}]}}' ;;
  "simctl list -j devices available") echo '{{"devices": {{"com.apple.CoreSimulator.SimRuntime.iOS-27-2": [{{"name": "iPhone 17", "udid": "{UDID}"}}]}}}}' ;;
  "simctl bootstatus"*) exit "${{FAKE_BOOT:-0}}" ;;
  "simctl list devices booted") echo "iPhone 17 ({UDID}) (Booted)" ;;
  "simctl io"*) if [[ -n "${{FAKE_NO_SCREEN:-}}" ]]; then exit 1; fi; echo picture >"${{@: -1}}" ;;
  "simctl spawn"*) echo "a line of the simulator log" ;;
esac
"""
CASE = "Test Case '-[StudioIOSUITests.StudioPasskeyTests testNoPasskey]'"
STARTED = f"echo \"{CASE} started.\""
RETRY = "echo '    t =    69.30s     Checking existence of `\"dialog\" StaticText` (retry 1)'"
FAILED = f"echo \"{CASE} failed (198.345 seconds).\""
PASSED = f"echo \"{CASE} passed (18.406 seconds).\""



class Job:
    """One run of ci.sh. The made-up tools mostly wait, so all of them run side by side."""

    def __init__(self, xcodebuild, evidence=True, **env):
        self.folder = tempfile.TemporaryDirectory()
        self.home = pathlib.Path(self.folder.name)
        self.output = self.home / "output"
        self.evidence = self.home / "evidence"
        tools = self.home / "bin"
        tools.mkdir()
        for name, text in {"xcrun": XCRUN, "xcodebuild": "#!/bin/bash\n" + "\n".join(xcodebuild) + "\n"}.items():
            (tools / name).write_text(text)
            (tools / name).chmod(0o755)
        plan = self.home / "plan.xctestrun"
        plan.touch()
        settings = {
            **{k: v for k, v in os.environ.items() if not k.startswith(("AUN_", "GITHUB_", "CI"))},
            "PATH": f"{tools}:{os.environ['PATH']}", "AUN_TEST_XCTESTRUN": str(plan), "AUN_IOS_SIM_OS": "27.2",
            "AUN_DERIVED_DATA": str(self.home / "derived"), "GITHUB_OUTPUT": str(self.output), "AUN_WATCH_POLL": "1",
            "AUN_SLOW_AFTER": "3", "AUN_QUIET_AFTER": "6", "AUN_CALM_LIMIT": "0", "HOME_OF_TEST": str(self.home), **env,
        }
        if evidence:
            settings["AUN_SIM_EVIDENCE"] = str(self.evidence)
        # The job checks the built apps' names after the tests; there are none here, so its own status says nothing.
        self.done = subprocess.run(
            ["/bin/bash", "scripts/ci.sh", "studio-ios-remaining"], cwd=ROOT, env=settings, text=True,
            capture_output=True, timeout=120)

    def looks(self):
        return sorted(p for p in self.evidence.glob("*") if p.is_dir())

    def logs(self):
        return [gzip.decompress(p.read_bytes()).decode() for p in sorted(self.evidence.glob("xcodebuild-*.log.gz"))]


JOBS = {
    "asked again": ([STARTED, RETRY, "sleep 6", FAILED, PASSED], {}),
    "second run": ([
        STARTED, 'if [[ -e "$HOME_OF_TEST/ran" ]]; then', PASSED, "else", 'touch "$HOME_OF_TEST/ran"', RETRY, "sleep 6",
        FAILED, "exit 65", "fi"], {}),
    # Asked again and answered, then a pause that is long only after such a question.
    "ends well": ([STARTED, RETRY, "sleep 1", PASSED, STARTED, "sleep 4", PASSED], {}),
    "silent": ([STARTED, "sleep 9", PASSED], {}),
    "before the first": (["sleep 9", STARTED, PASSED], {}),
    "no picture": ([STARTED, RETRY, "sleep 6", PASSED], {"FAKE_NO_SCREEN": "1"}),
    "smooth": ([STARTED, PASSED], {}),
    "no folder": ([STARTED, RETRY, "sleep 6", FAILED, PASSED], {"evidence": False}),
    "no boot": ([PASSED], {"FAKE_BOOT": "1"}),
}


@unittest.skipUnless(sys.platform == "darwin", "the scripts use the Mac's own tools")
class SimulatorEvidenceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with concurrent.futures.ThreadPoolExecutor(len(JOBS)) as pool:
            started = {name: pool.submit(Job, lines, **settings) for name, (lines, settings) in JOBS.items()}
            cls.jobs = {name: job.result() for name, job in started.items()}

    @classmethod
    def tearDownClass(cls):
        for job in cls.jobs.values():
            job.folder.cleanup()

    def test_a_lost_query_is_looked_at_and_a_passing_job_keeps_it(self):
        job = self.jobs["asked again"]
        looks = job.looks()
        self.assertEqual(len(looks), 1, job.done.stderr)
        self.assertIn("testNoPasskey", looks[0].name)
        self.assertEqual((looks[0] / "screen.png").read_text(), "picture\n")
        self.assertIn("simulator log", gzip.decompress((looks[0] / "simulator.log.gz").read_bytes()).decode())
        self.assertRegex((looks[0] / "computer.txt").read_text(), r"\(retry 1\), silent for \d+ s")
        self.assertFalse((looks[0] / "started").exists())
        self.assertIn("Load", (looks[0] / "computer.txt").read_text())
        self.assertIn("(retry 1)", job.logs()[0])
        self.assertIn("::warning title=Failed at least once::" + CASE, job.done.stdout)
        self.assertEqual(job.output.read_text(), "failed_once=true\n")

    def test_a_failure_that_a_second_run_turns_green_is_kept(self):
        # The first run fails, the second (scripts/sim_stall.py) runs that test alone.
        job = self.jobs["second run"]
        self.assertIn("running those that did not once more", job.done.stdout)
        self.assertEqual(len(job.looks()), 1)
        logs = job.logs()
        self.assertEqual(len(logs), 2)
        self.assertIn("failed (198.345 seconds)", logs[0])
        self.assertIn("passed (18.406 seconds)", logs[1])
        self.assertEqual(job.output.read_text(), "failed_once=true\n")

    def test_a_hang_that_may_still_end_well_is_left_alone(self):
        self.assertFalse(self.jobs["ends well"].evidence.exists())

    def test_a_long_silence_is_looked_at_while_it_lasts(self):
        job = self.jobs["silent"]
        self.assertEqual(len(job.looks()), 1)
        self.assertRegex((job.looks()[0] / "computer.txt").read_text(), r"testNoPasskey: silent for \d+ s")
        self.assertFalse(job.output.exists())

    def test_a_hang_before_the_first_test_is_named(self):
        job = self.jobs["before the first"]
        self.assertIn("Before-the-first-test-silent", job.looks()[0].name)
        self.assertEqual((job.looks()[0] / "app-threads.txt").read_text(), "The app was not running\n")

    def test_a_simulator_without_a_picture_says_so(self):
        look = self.jobs["no picture"].looks()[0]
        self.assertIn("no screenshot", (look / "screenshot.txt").read_text())
        self.assertTrue((look / "simulator.log.gz").exists())

    def test_a_smooth_run_keeps_nothing(self):
        self.assertFalse(self.jobs["smooth"].evidence.exists())
        self.assertFalse(self.jobs["smooth"].output.exists())

    def test_nothing_is_kept_where_no_folder_is_named(self):
        job = self.jobs["no folder"]
        self.assertEqual(sorted(p.name for p in job.home.iterdir()), ["bin", "derived", "plan.xctestrun"])
        self.assertNotIn("Slow simulator", job.done.stdout + job.done.stderr)

    def test_a_simulator_that_does_not_boot_is_looked_at_each_time(self):
        job = self.jobs["no boot"]
        self.assertNotEqual(job.done.returncode, 0)
        self.assertEqual(len(job.looks()), 2, job.done.stderr)
        self.assertIn("did-not-boot", job.looks()[0].name)
        self.assertTrue((job.looks()[0] / "simulator.log.gz").exists())

    def test_live_qa_never_names_a_folder(self):
        workflow = (ROOT / ".github/workflows/ci.yml").read_text()
        self.assertEqual(workflow.count("AUN_SIM_EVIDENCE:"), 1)
        self.assertLess(workflow.index("AUN_SIM_EVIDENCE:"), workflow.index("\n  live-qa:"))


if __name__ == "__main__":
    unittest.main()
