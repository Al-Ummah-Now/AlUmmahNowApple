import os
import sys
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


if __name__ == "__main__":
    unittest.main()
