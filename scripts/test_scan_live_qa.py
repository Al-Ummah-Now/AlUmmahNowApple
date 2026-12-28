import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location("scan_live_qa", Path(__file__).with_name("scan-live-qa.py"))
scanner = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(scanner)

PASSWORD = 'synthetic+password&"'
TEST_ID = "LiveQAUploadTests/testUploadOnePrivateClip()"


class ScanLiveQATests(unittest.TestCase):
    def test_redacts_credential_forms(self):
        for credential in [
            PASSWORD,
            'Authorization: Bearer sample-value',
            '"refreshToken": "sample-value"',
            'Set-Cookie: session=first; other=second',
            'code=sample-value&state=state-value',
            'Bearer sample-value',
        ]:
            with self.subTest(credential=credential):
                self.assertEqual(
                    scanner.failure_message(f"XCTAssertTrue failed {credential}", PASSWORD),
                    "XCTAssertTrue failed [redacted]",
                )

    def test_omits_unrecognized_text_and_redacts_arbitrary_assertion_payload(self):
        for value in [None, {}, "unlabeledOpaqueValue", "https://qa.example/?%63ode%3Dexample", "x" * 5000]:
            with self.subTest(value=value):
                self.assertIsNone(scanner.failure_message(value, PASSWORD))
        self.assertEqual(
            scanner.failure_message("XCTAssertEqual failed: a.b.c", PASSWORD),
            "XCTAssertEqual failed [redacted]",
        )

    def test_timeout_keeps_only_the_xctest_allowance(self):
        for duration in ("1 minute", "7 minutes"):
            message = f"Test exceeded execution time allowance of {duration}"
            self.assertEqual(scanner.failure_message(message, PASSWORD), message)
            self.assertEqual(scanner.failure_message(message + " private details", PASSWORD), message + " [redacted]")

    def test_live_qa_deadlines_keep_fixed_reasons(self):
        for message in (
            "XCTAssertTrue failed - The QA sign-in password field did not become tappable.",
            "XCTAssertTrue failed - The upload button stayed out of reach after scrolling.",
            "failed - Timed out selecting test uploads.",
        ):
            self.assertEqual(scanner.failure_message(message, PASSWORD), message)

    def test_keeps_only_the_kind_of_an_app_launch_failure(self):
        # A launch() that could not end the app left running by the previous stage (run 50527156692) must say so.
        self.assertEqual(
            scanner.failure_message("Failed to terminate net.alummahnow.studio.qa:4242", PASSWORD),
            "Failed to terminate [redacted]",
        )

    def test_keeps_the_explicit_xctfail_description(self):
        value = "failed - The QA sign-in password field was still empty after paste."
        self.assertEqual(scanner.failure_message(value, PASSWORD), value)

    def test_report_contains_only_safe_fields_of_failed_tests(self):
        summary = dict(totalTestCount=2, passedTests=1, failedTests=1, skippedTests=0)
        tests = {"testNodes": [
            {"nodeType": "Test Case", "result": "Passed"},
            {"nodeType": "Test Case", "result": "Failed", "nodeIdentifier": TEST_ID, "children": [
                {"nodeType": "Test Case Run", "children": [
                    {"nodeType": "Failure Message", "name": "XCTAssertTrue failed - no playlist row", "children": [
                        {"nodeType": "Source Code Reference", "sourceLocation": {
                            "filePath": "/private/runner/LiveQASignInTests.swift", "lineNumber": 105,
                        }},
                    ]},
                    {"nodeType": "Failure Message", "name": PASSWORD, "sourceLocation": {
                        "filePath": "/private/token=credential/LiveQASignInTests.swift", "lineNumber": 110,
                    }},
                ]},
            ]},
        ]}
        activities = {"testRuns": [{"activities": [
            {"title": "Set Up"},
            {"title": "unknown", "attachments": [{"name": PASSWORD}], "childActivities": [
                {"title": 'Tap "Password" SecureTextField Authorization: Basic credential'},
                {"title": "Press " + PASSWORD},
                {"title": "Requesting snapshot of accessibility hierarchy"},
            ]},
        ]}]}
        outputs = {"summary": summary, "tests": tests, "activities": activities}
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bundle = root / "Results/example.xcresult"
            bundle.mkdir(parents=True)
            (bundle / "private-screenshot").write_bytes(b"only in the private screenshot")
            (root / "xcodebuild.log").write_text("only in the private log")
            report = root / "out" / "live-qa-report.json"
            with patch.object(scanner.subprocess, "run", side_effect=lambda args, **_: subprocess.CompletedProcess(
                args, 0, stdout=json.dumps(outputs[args[4]]).encode(),
            )) as run:
                scanner.main(root, report, PASSWORD)
            self.assertEqual(run.call_count, 3)
            self.assertEqual(run.call_args.args[0][-2:], ["--test-id", TEST_ID])
            self.assertEqual(json.loads(report.read_text()), {**summary, "failedTestDetails": [{
                "testName": TEST_ID,
                "failures": [{"message": "XCTAssertTrue failed - no playlist row",
                              "location": "LiveQASignInTests.swift:105"}],
                "activityTitles": [
                    "Set Up",
                    'Tap "Password" SecureTextField [redacted]',
                    "Requesting snapshot of accessibility hierarchy",
                ],
            }]})

    def test_reports_lines_of_the_shared_sign_in_and_the_viewer_test_only(self):
        def node(path):
            return {"nodeType": "Failure Message", "sourceLocation": {"filePath": path, "lineNumber": 42}}
        self.assertEqual(scanner.failure_location(node("/runner/UITests/Shared/LiveQASignIn.swift"), PASSWORD),
                         "LiveQASignIn.swift:42")
        self.assertEqual(scanner.failure_location(node("/runner/LiveQAViewerSignInTests.swift"), PASSWORD),
                         "LiveQAViewerSignInTests.swift:42")
        self.assertIsNone(scanner.failure_location(node("/runner/Private.swift"), PASSWORD))

    def test_keeps_the_viewer_test_and_its_fixed_texts(self):
        self.assertIn("LiveQAViewerSignInTests/testViewerSignInThroughAuth()", scanner.TEST_NAMES)
        for message in (
            "Viewer opened without an account button after the browser closed.",
            "The viewer did not return to Sign in after sign-out.",
        ):
            value = f"XCTAssertTrue failed - {message}"
            self.assertEqual(scanner.failure_message(value, PASSWORD), value)
        activities = {"testRuns": [{"activities": [{"title": title} for title in [
            "Launch net.alummahnow.viewer.qa",
            'Tap "account-sign-out" Button',
            "Launch net.alummahnow.viewer.qa " + PASSWORD,
        ]]}]}
        self.assertEqual(
            scanner.activity_titles(activities, PASSWORD),
            ["Launch net.alummahnow.viewer.qa", 'Tap "account-sign-out" Button',
             "Launch net.alummahnow.viewer.qa [redacted]"],
        )

    def test_accepts_only_fixed_tab_names_in_failure_description(self):
        safe = "Studio tabs at failure: Dashboard, Content, Editor"
        activities = {"testRuns": [{"activities": [{"title": title} for title in [
            safe, safe + ", private channel", safe + " (person@example.org)",
        ]]}]}
        self.assertEqual(scanner.activity_titles(activities, PASSWORD), [safe])

    def test_keeps_fixed_sign_in_states_ahead_of_latest_entries(self):
        state = ("Sign-in state after Return: Safari background, keyboard hidden, alert none, email not focused, "
                 "options hidden, card hidden, elapsed under 1 min")
        later = state.replace("after Return", "after tap 1").replace("under 1 min", "1-3 min")
        finds = ['Find the "Password" SecureTextField'] * 20
        titles = [state, *finds, later, *finds, "Tear Down"]
        unsafe = [
            state + ", " + PASSWORD,
            state.replace("Safari background", "Safari person@example.org"),
            state.replace("after Return", "after tap 3"),
        ]
        activities = {"testRuns": [{"activities": [{"title": title} for title in titles + unsafe]}]}
        self.assertEqual(
            scanner.activity_titles(activities, PASSWORD),
            [state, later, *finds[-(scanner.ACTIVITY_LIMIT - 1):], "Tear Down"],
        )

    UNRESPONSIVE = ("Sign-in sheet unresponsive at password field focus (attempt 1/2): Safari foreground, "
                    "Studio foreground, keyboard shown, alert none, web views 1, text fields 1, "
                    "secure text fields 1, buttons 7, elapsed under 1 min")

    def test_keeps_fixed_unresponsive_sheet_notes_and_retry(self):
        unavailable = self.UNRESPONSIVE.replace(
            "web views 1, text fields 1, secure text fields 1, buttons 7", "hierarchy unavailable",
        ).replace("attempt 1/2", "attempt 2/2").replace("password field focus", "browser close")
        viewer = self.UNRESPONSIVE.replace("Studio foreground", "Viewer foreground")
        safe = [self.UNRESPONSIVE, scanner.SIGN_IN_RETRY, unavailable, viewer]
        unsafe = [
            self.UNRESPONSIVE + ", " + PASSWORD,
            self.UNRESPONSIVE.replace("Studio foreground", "Person foreground"),
            self.UNRESPONSIVE.replace("password field focus", "person@example.org"),
            self.UNRESPONSIVE.replace("buttons 7", "buttons 1234"),
            self.UNRESPONSIVE.replace("attempt 1/2", "attempt 3/2"),
            scanner.SIGN_IN_RETRY + " " + PASSWORD,
        ]
        activities = {"testRuns": [{"activities": [{"title": title} for title in safe + unsafe + ["Tear Down"]]}]}
        self.assertEqual(scanner.activity_titles(activities, PASSWORD), safe + ["Tear Down"])

    def test_reports_and_prints_retries_from_passing_runs(self):
        summary = dict(totalTestCount=1, passedTests=1, failedTests=0, skippedTests=0)
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Results/example.xcresult").mkdir(parents=True)
            (root / "xcodebuild.log").write_text("\n".join([
                "    t =    40.10s     " + self.UNRESPONSIVE,
                "    t =    40.20s     " + self.UNRESPONSIVE + " person@example.org",
                "    t =    40.30s     " + scanner.SIGN_IN_RETRY,
                "Sign-in sheet unresponsive, retrying (attempt 2/2) outside an activity line",
            ]))
            report = root / "report.json"
            with patch.object(scanner.subprocess, "run", side_effect=lambda args, **_: subprocess.CompletedProcess(
                args, 0, stdout=json.dumps(summary).encode(),
            )), patch("builtins.print") as printed:
                scanner.main(root, report, PASSWORD)
            data = json.loads(report.read_text())
            self.assertEqual(data["signInRetries"], [self.UNRESPONSIVE, scanner.SIGN_IN_RETRY])
            self.assertEqual(
                [call.args[0] for call in printed.call_args_list],
                [f"::warning title=Live QA sign-in::{note}" for note in data["signInRetries"]],
            )

    def test_reports_disappearing_upload_row(self):
        message = "XCTAssertTrue failed - The matching upload row disappeared before selection."
        self.assertEqual(scanner.failure_message(message, PASSWORD), message)

    def test_keeps_the_sheet_failure_descriptions(self):
        for known in ["The QA sign-in sheet stopped responding.",
                      "The QA sign-in sheet stopped responding with no time left to retry."]:
            self.assertEqual(scanner.failure_message("failed - " + known, PASSWORD), "failed - " + known)

    def test_limits_activity_titles_to_latest_entries(self):
        titles = [f'Waiting {i}.0s for "Email" TextField to exist' for i in range(30)]
        activities = {"testRuns": [{"activities": [{"title": title} for title in titles]}]}
        self.assertEqual(scanner.activity_titles(activities, PASSWORD), titles[-scanner.ACTIVITY_LIMIT:])

    def test_unknown_failed_test_identifier_is_never_reused_or_published(self):
        tests = {"testNodes": [{
            "nodeType": "Test Case", "result": "Failed", "nodeIdentifier": "opaque-token", "children": [
                {"nodeType": "Failure Message", "name": "The test runner exited after reading an opaque value"},
            ],
        }]}
        with patch.object(scanner, "result_json") as result_json:
            self.assertEqual(list(scanner.failed_tests(None, tests, PASSWORD)), [
                {"failures": [{"message": "The test runner exited [redacted]"}]},
            ])
            result_json.assert_not_called()

    def test_normalizes_allowlisted_case_identifier_without_parentheses(self):
        tests = {"testNodes": [{"nodeType": "Test Case", "result": "Failed", "nodeIdentifier": TEST_ID[:-2]}]}
        with patch.object(scanner, "result_json", return_value={"testRuns": []}):
            self.assertEqual(list(scanner.failed_tests(None, tests, PASSWORD)), [{"testName": TEST_ID}])

    def test_adds_counts_across_all_private_stage_bundles(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            stages = {"LiveQASignInTests": 1, "LiveQAUploadTests": 2, "LiveQAManageTests": 1}
            for stage in stages:
                (root / "Results" / f"{stage}.xcresult").mkdir(parents=True)

            def summary(bundle, endpoint):
                self.assertEqual(endpoint, "summary")
                count = stages[bundle.stem]
                return dict(totalTestCount=count, passedTests=count, failedTests=0, skippedTests=0)

            report = root / "report.json"
            with patch.object(scanner, "result_json", side_effect=summary):
                scanner.main(root, report, PASSWORD)
            self.assertEqual(json.loads(report.read_text()), dict(
                totalTestCount=4, passedTests=4, failedTests=0, skippedTests=0, failedTestDetails=[],
            ))

    def test_cancelled_without_bundle_reports_only_known_progress(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            report = root / "report.json"
            (root / "xcodebuild.log").write_text("\n".join([
                "Live QA stage: LiveQASignInTests",
                "Live QA stage: LiveQAUploadTests",
                "Test Case '-[StudioIOSUITests.LiveQAUploadTests testUploadOnePrivateClip]' started.",
                '    t =    15.02s     Tap "Upload" Button',
                '    t =    15.12s     Tap "Upload" Button person@example.org',
                "Test Case '-[StudioIOSUITests.Unknown privateMethod]' started.",
                "Live QA stage: UnknownStage",
            ]))
            scanner.main(root, report, PASSWORD, "cancelled")
            data = json.loads(report.read_text())
            self.assertEqual(data["lastProgress"], {
                "stage": "LiveQAUploadTests", "testName": TEST_ID, "lastActivity": 'Tap "Upload" Button',
            })
            self.assertTrue(data["incompleteResults"])
            self.assertEqual(data["stepOutcome"], "cancelled")

    def test_unfinished_bundle_preserves_completed_counts_only_on_failure(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            report = root / "report.json"
            for stage in ("LiveQASignInTests", "LiveQAUploadTests"):
                (root / "Results" / f"{stage}.xcresult").mkdir(parents=True)
            summary = dict(totalTestCount=1, passedTests=1, failedTests=0, skippedTests=0)
            timeout = subprocess.TimeoutExpired("xcresulttool", 10, output=PASSWORD)
            with patch.object(scanner, "result_json", side_effect=[summary, timeout]):
                scanner.main(root, report, PASSWORD, "failure")
            data = json.loads(report.read_text())
            self.assertEqual(data["passedTests"], 1)
            self.assertTrue(data["incompleteResults"])
            self.assertEqual(data["lastProgress"], {})
            with patch.object(scanner, "result_json", side_effect=timeout):
                with self.assertRaises(subprocess.TimeoutExpired):
                    scanner.main(root, report, PASSWORD)

    def test_slow_xcresulttool_within_the_call_limit_still_reports(self):
        # Main, 2026-12-15: every live test passed, yet a 10 s limit on xcresulttool blocked the report.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Results/LiveQASignInTests.xcresult").mkdir(parents=True)
            report = root / "report.json"
            summary = json.dumps(dict(totalTestCount=1, passedTests=1, failedTests=0, skippedTests=0))
            calls = []

            def run(arguments, **options):
                calls.append(options["timeout"])
                return subprocess.CompletedProcess(arguments, 0, stdout=summary.encode())

            with patch.object(scanner.subprocess, "run", side_effect=run):
                scanner.main(root, report, PASSWORD)
            self.assertGreaterEqual(calls[0], 30)
            self.assertLessEqual(calls[0], scanner.CALL_TIMEOUT)
            self.assertEqual(json.loads(report.read_text())["passedTests"], 1)

    def test_xcresulttool_timeout_or_spent_budget_blocks_a_successful_run(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Results/LiveQASignInTests.xcresult").mkdir(parents=True)
            report = root / "report.json"
            timeout = subprocess.TimeoutExpired("xcresulttool", scanner.CALL_TIMEOUT, output=PASSWORD.encode())
            with patch.object(scanner.subprocess, "run", side_effect=timeout):
                with self.assertRaises(subprocess.TimeoutExpired):
                    scanner.main(root, report, PASSWORD)
            with patch.object(scanner, "DEADLINE", 0), patch.object(scanner.subprocess, "run") as run:
                with self.assertRaises(subprocess.TimeoutExpired):
                    scanner.main(root, report, PASSWORD)
                run.assert_not_called()
            self.assertFalse(report.exists())

    def test_an_unreadable_first_try_does_not_block_the_second(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("first", "second"):
                (root / f"Results/LiveQAManageTests-{name}.xcresult").mkdir(parents=True)
            report = root / "report.json"
            summary = dict(totalTestCount=1, passedTests=1, failedTests=0, skippedTests=0)
            with patch.object(scanner, "result_json", side_effect=[ValueError, summary]):
                scanner.main(root, report, PASSWORD)
            data = json.loads(report.read_text())
            self.assertEqual(data["passedTests"], 1)
            self.assertEqual(data["stepOutcome"], "success")
            self.assertTrue(data["incompleteResults"])

    def test_blocked_message_names_only_the_error_class(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Results/LiveQASignInTests.xcresult").mkdir(parents=True)
            stub = Path(directory) / "bin"
            stub.mkdir()
            # A count holding the secret must block publication without echoing it. The stub reads the
            # secret from its environment, so the secret is never written to a file.
            (stub / "xcrun").write_text(
                "#!/usr/bin/env python3\nimport json, os, sys\n"
                "sys.stdout.write(json.dumps({'totalTestCount': os.environ['AUN_QA_PASSWORD']}))\n"
            )
            (stub / "xcrun").chmod(0o755)
            result = subprocess.run(
                ["python3", "-I", str(Path(__file__).with_name("scan-live-qa.py")), str(root), str(root / "r.json")],
                env={"PATH": f"{stub}:/usr/bin:/bin", "AUN_QA_PASSWORD": PASSWORD},
                capture_output=True, text=True, timeout=30,
            )
            self.assertEqual(result.returncode, 1)
            self.assertEqual(result.stderr.strip(),
                             "Live QA output could not be verified (ValueError). Publication blocked.")
            self.assertNotIn(PASSWORD, result.stdout + result.stderr)
            self.assertFalse((root / "r.json").exists())

    def test_missing_secret_or_invalid_counts_prevent_publication(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "Results/example.xcresult").mkdir(parents=True)
            report = root / "out.json"
            with self.assertRaises(ValueError):
                scanner.main(root, report, "")
            with patch.object(scanner, "result_json", return_value={"totalTestCount": "opaque-token"}):
                with self.assertRaises(ValueError):
                    scanner.main(root, report, PASSWORD)
            self.assertFalse(report.exists())


if __name__ == "__main__":
    unittest.main()
