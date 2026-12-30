import os
import pathlib
import re
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(__file__))
import sim_stall  # noqa: E402

PASS = "Test Case '-[StudioIOSUITests.StudioManageTests testEditOneVideo]' passed (121.590 seconds)."
SHOT = (
    "/w/UITests/StudioIOS/StudioManageTests.swift:44: error: -[StudioIOSUITests.StudioManageTests "
    "testSearchSuggestsTheChannelsOwnVideos] : Failed to get screenshot: Timed out while requesting screenshot."
)
SHOT_FAILED = "Test Case '-[StudioIOSUITests.StudioManageTests testSearchSuggestsTheChannelsOwnVideos]' failed (207.651 seconds)."
ASSERT = (
    "/w/UITests/StudioIOS/StudioManageTests.swift:120: error: -[StudioIOSUITests.StudioManageTests "
    "testSearchSuggestsTheChannelsOwnVideos] : XCTAssertTrue failed"
)


class VerdictTests(unittest.TestCase):
    def test_a_screenshot_timeout_is_the_simulator(self):
        retry, _ = sim_stall.verdict([PASS, SHOT, SHOT_FAILED])
        self.assertTrue(retry)

    def test_an_assertion_is_never_retried(self):
        retry, reason = sim_stall.verdict([PASS, ASSERT, SHOT_FAILED])
        self.assertFalse(retry)
        self.assertIn("testSearchSuggestsTheChannelsOwnVideos", reason)

    def test_an_assertion_next_to_a_simulator_error_is_still_real(self):
        retry, _ = sim_stall.verdict([SHOT, ASSERT, SHOT_FAILED])
        self.assertFalse(retry)

    def test_a_real_failure_stays_red_even_when_the_run_stalled_later(self):
        retry, _ = sim_stall.verdict([ASSERT, SHOT_FAILED], stalled=True)
        self.assertFalse(retry)

    def test_a_failed_test_without_an_error_line_is_real(self):
        retry, _ = sim_stall.verdict([SHOT_FAILED])
        self.assertFalse(retry)

    def test_silence_alone_keeps_the_job_red(self):
        self.assertFalse(sim_stall.verdict([PASS], stalled=True)[0])

    def test_a_build_failure_is_not_retried(self):
        self.assertFalse(sim_stall.verdict(["error: cannot find 'x' in scope", "** TEST FAILED **"])[0])

    def test_coresimulator_crashing_at_start_is_retried(self):
        line = "reason: 'Invalid parameter not satisfying: devicePair'"
        self.assertTrue(sim_stall.verdict([line])[0])

    def test_a_ui_test_runner_that_never_started_is_retried(self):
        lines = [
            "Testing failed:",
            "\tAdminIOSUITests-Runner (20704) encountered an error (The test runner timed out while preparing to run "
            "tests.)",
            "** TEST FAILED **",
        ]
        self.assertTrue(sim_stall.verdict(lines)[0])

    def test_a_ui_test_runner_that_stalled_at_start_is_retried(self):
        line = (
            "\tViewerIOSUITests-Runner (5942) encountered an error (The test runner crashed while preparing to run "
            "tests: ViewerIOSUITests-Runner at %s)"
        )
        self.assertTrue(sim_stall.verdict([line % "-[XCTWaiter(StallHandling) handleStalledWait:]"])[0])
        self.assertFalse(sim_stall.verdict([line % "-[LaunchTests setUp]"])[0])

    def test_launch_progress_after_the_allowance(self):
        line = (
            "/w/UITests/StudioIOS/StudioSmokeTests.swift:15: error: -[StudioIOSUITests.StudioSignInTests "
            "testAddSecondAccountAndSwitchBack] : Failed to get launch progress for <XCUIApplicationImpl: 0x1>"
        )
        self.assertTrue(sim_stall.verdict([PASS, line], stalled=True)[0])


class PassedTests(unittest.TestCase):
    def test_lists_each_passed_test_once(self):
        self.assertEqual(
            sim_stall.passed([PASS, PASS, SHOT_FAILED]), ["StudioIOSUITests/StudioManageTests/testEditOneVideo"]
        )


def case(name, *states):
    return [f"Test Case '-[ViewerIOSUITests.FlowTests {name}]' {state}" for state in states]


class ExplainedTests(unittest.TestCase):
    def test_every_test_passed_before_is_not_made_up_for(self):
        first = case("testA", "started.", "passed (1.0 seconds).") + case("testB", "started.", "skipped (0.1 seconds).")
        self.assertFalse(sim_stall.explained(first, [])[0])
        self.assertFalse(sim_stall.explained(first, case("testB", "started.", "skipped (0.1 seconds)."))[0])

    def test_a_failed_or_unfinished_test_that_passes_is(self):
        for states in (["started.", "failed (1.0 seconds)."], ["started."]):
            first = case("testA", *states)
            self.assertTrue(sim_stall.explained(first, case("testA", "started.", "passed (1.0 seconds)."))[0])
            self.assertFalse(sim_stall.explained(first, case("testB", "started.", "passed (1.0 seconds)."))[0])
            self.assertFalse(sim_stall.explained(first, [])[0])

    def test_tests_the_first_run_never_reached_count(self):
        first = case("testA", "started.", "passed (1.0 seconds).")
        self.assertTrue(sim_stall.explained(first, case("testB", "started.", "passed (1.0 seconds)."))[0])

    def test_swift_testing_runs_again_without_making_up_for_anything(self):
        again = ["◇ Test onlyOnce() started.", "✔ Test onlyOnce() passed after 0.1 seconds.",
                 "✔ Test run with 1 test in 1 suite passed after 0.1 seconds."]
        self.assertFalse(sim_stall.explained(again, again)[0])
        failed = ["◇ Test onlyOnce() started.", "✘ Test onlyOnce() failed after 0.1 seconds with 1 issue."]
        self.assertTrue(sim_stall.explained(failed, again)[0])


class UITestFunctionTests(unittest.TestCase):
    """ui_test of ci.sh itself, with xcodebuild and the simulator replaced."""

    def run_ui_test(self, first, second, *, status=65, answers=True):
        root = pathlib.Path(__file__).resolve().parent.parent
        body = re.search(r"^ui_test\(\) \{.*?^\}", (root / "scripts/ci.sh").read_text(), re.S | re.M)[0]
        with tempfile.TemporaryDirectory() as folder:
            for name, lines in (("1", first), ("2", second)):
                (pathlib.Path(folder) / name).write_text("\n".join(lines) + "\n", encoding="utf-8")
            script = f"""set -euo pipefail
bounded() {{ echo "$*" >>"{folder}/commands"; }}
calm() {{ :; }}
answers() {{ {"true" if answers else "false"}; }}
watched_xcodebuild() {{
  if [[ "$1" == *.retry ]]; then cp "{folder}/2" "$1"; else cp "{folder}/1" "$1"; return {status}; fi
}}
{body}
ui_test udid xcodebuild"""
            env = {**os.environ, "AUN_TEST_XCTESTRUN": "plan", "RESULT_BUNDLE": "", "TMPDIR": folder}
            status = subprocess.run(["bash", "-c", script], cwd=root, env=env, capture_output=True).returncode
            commands = pathlib.Path(folder) / "commands"
            self.rebooted = commands.exists() and "simctl boot udid" in commands.read_text()
            return status

    def test_a_crash_outside_the_tests_stays_red(self):
        self.assertEqual(self.run_ui_test(case("testA", "started.", "passed (1.0 seconds)."), []), 65)

    def test_a_test_that_passes_the_second_time_is_green(self):
        first = case("testA", "started.", "failed (1.0 seconds).")
        self.assertEqual(self.run_ui_test(first, case("testA", "started.", "passed (1.0 seconds).")), 0)

    def test_only_a_simulator_that_no_longer_answers_is_rebooted(self):
        first, again = (case("testA", "started.", f"{state} (1.0 seconds).") for state in ("failed", "passed"))
        for status, answers, rebooted in ((65, True, False), (65, False, True), (124, True, True)):
            with self.subTest(status=status, answers=answers):
                first_run = first if status == 65 else [*first[:1], SHOT]
                self.assertEqual(self.run_ui_test(first_run, again, status=status, answers=answers), 0)
                self.assertEqual(self.rebooted, rebooted)

    def test_a_test_that_fails_twice_stays_red_without_a_reboot(self):
        failed = case("testA", "started.", "failed (1.0 seconds).")
        self.assertEqual(self.run_ui_test(failed, failed), 65)
        self.assertFalse(self.rebooted)


if __name__ == "__main__":
    unittest.main()
