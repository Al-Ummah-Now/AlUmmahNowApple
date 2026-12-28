"""Build the public live QA report from a restricted set of xcresult fields."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time

ACTIVITY_LIMIT = 12
TEST_NAMES = {
    "LiveQASignInTests/testSignInThroughAuth()",
    "LiveQAUploadTests/testArabicFormLoadsPlaylists()",
    "LiveQAUploadTests/testUploadOnePrivateClip()",
    "LiveQAManageTests/testInboxListsRealNotifications()",
    "LiveQAManageTests/testManageTestUploadsAndAnalytics()",
    "LiveQAViewerSignInTests/testViewerSignInThroughAuth()",
}
# Files whose failure lines may be reported: the shared sign-in, and each app's live tests.
SOURCE_FILES = ("LiveQASignInTests.swift", "LiveQASignIn.swift", "LiveQAViewerSignInTests.swift")
# Drop the rest of a line at a credential label. It may contain spaces, quoted
# values or several cookies. The allowlists below also reject unlabeled values,
# escaped URLs and any text we cannot identify as fixed XCTest or test output.
CREDENTIAL = re.compile(
    r"""(?ix)\b(?:[\w-]*(?:password|token|cookie|authorization|secret)|code)
    ["']?\s*[:=]|\b(?:Bearer|Basic)\s+"""
)
REDACTED = "[redacted]"
FAILURE_PREFIX = re.compile(
    r"XCTAssert(?:True|False) failed|XCTAssert(?:Not)?Equal failed"
    r'(?:: \("[0-9]{1,3}"\) is (?:not )?equal to \("[0-9]{1,3}"\))?'
    r"|failed(?= - )|Failed to (?:tap|type|scroll|find|launch|install|terminate|get matching snapshot|get launch progress|get screenshot)"
    r"|Timed out while requesting screenshot"
    r"|Multiple matching elements found|Early unexpected exit|Lost connection to test runner"
    r"|(?:The )?[Tt]est runner exited"
    r"|Test exceeded execution time allowance of [1-9][0-9]? minutes?\b"
)
TEST_MESSAGES = (
    "The QA sign-in email field did not appear.",
    "The QA sign-in email field did not become tappable.",
    "The QA sign-in email field did not receive focus.",
    "The QA sign-in password field did not appear.",
    "The QA sign-in password field did not become tappable.",
    "The QA sign-in password field did not receive focus.",
    "The inbox listed no notification.",
    "The upload button stayed out of reach after scrolling.",
    "The upload button was disabled.",
    "Timed out selecting test uploads.",
    "The matching upload row disappeared before selection.",
    "The QA sign-in form was still open after submitting.",
    "The QA sign-in password field was still empty after paste.",
    "Studio showed a notice after the browser closed.",
    "Studio was still signing in after the browser closed.",
    "Studio returned to the sign-in screen after the browser closed.",
    "Studio opened without an account button after the browser closed.",
    "The app opened without an account button after the browser closed.",
    "Viewer showed a notice after the browser closed.",
    "Viewer was still signing in after the browser closed.",
    "Viewer returned to the sign-in screen after the browser closed.",
    "Viewer opened without an account button after the browser closed.",
    "The viewer account sheet did not show the account name.",
    "The viewer account sheet had no Delete account.",
    "The viewer was signed out after a relaunch.",
    "The viewer did not return to Sign in after sign-out.",
    "Studio did not return to sign-in after sign-out.",
    "The QA sign-in sheet stopped responding.",
    "The QA sign-in sheet stopped responding with no time left to retry.",
    "no playlist row",
    "the upload did not finish",
    "a load error is on screen",
    "The upload test's E2E Native videos never appeared in the channel's content.",
    "The upload test's E2E Native videos disappeared after bulk edit.",
    "no live suggestion",
    "Expected visible tab or sidebar item: Upload",
    "Expected visible tab or sidebar item: رفع",
    "Expected visible tab or sidebar item: Content",
    "Expected visible tab or sidebar item: Analytics",
)
UI_ELEMENT = (
    r'"(?:account-button|account-name|account-done|account-sign-out|account-delete|sign-in|sign-in-progress|Email|Password|Upload|رفع|Content|Analytics|'
    r'upload-pattern|upload-send|upload-visibility|Private|confirm-action|content-sort|Paste|Done|Allow Paste)"'
    r" (?:Any|Button|TextField|SecureTextField|ProgressIndicator|SegmentedControl|StaticText|MenuItem)"
)
ACTIVITY = re.compile(
    rf"(?:Find the|Tap|Check for interrupting elements affecting) {UI_ELEMENT}"
    rf"|Waiting [0-9]{{1,3}}\.[0-9]s for {UI_ELEMENT} to exist"
    rf"|Checking existence of `{UI_ELEMENT}`"
    r"|(?:Open|Launch|Wait for) (?:net\.alummahnow\.(?:studio|viewer)\.qa|com\.apple\.SafariViewService)(?: to idle)?"
    r"|Studio shows (?:Retry|No channels)"
    r"|Studio tabs at failure: (?:none recognized|(?:Dashboard|Content|Upload|Analytics|Editor)"
    r"(?:, (?:Dashboard|Content|Upload|Analytics|Editor)){0,4})"
    r"|Set Up|Tear Down|Requesting snapshot of accessibility hierarchy|Capturing accessibility hierarchy"
)
# LiveQASignInTests.noteSignInState: fixed words only. Every such line is kept, ahead of the latest activities.
SIGN_IN_STATE = re.compile(
    r"Sign-in state after (?:Return|tap 1|tap 2): Safari (?:foreground|background|suspended|not running|unknown), "
    r"keyboard (?:shown|hidden), alert (?:shown|none), email (?:focused|not focused), options (?:shown|hidden), "
    r"card (?:shown|hidden), elapsed (?:under 1 min|1-3 min|over 3 min)"
)
# LiveQATestCase.noteUnresponsiveSheet and the retry line: fixed words and element counts only.
SHEET_STEP = (
    r"(?:email field (?:appear|tappable|focus)|password field (?:appear|tappable|focus)|password paste|browser close)"
)
APP_STATE = r"(?:foreground|background|suspended|not running|unknown)"
SHEET_UNRESPONSIVE = re.compile(
    rf"Sign-in sheet unresponsive at {SHEET_STEP} \(attempt [12]/2\): Safari {APP_STATE}, (?:Studio|Viewer) {APP_STATE}, "
    r"keyboard (?:shown|hidden), alert (?:shown|none), "
    r"(?:hierarchy unavailable|web views [0-9]{1,3}, text fields [0-9]{1,3}, secure text fields [0-9]{1,3}, "
    r"buttons [0-9]{1,3}), elapsed (?:under 1 min|1-3 min|over 3 min)"
)
SIGN_IN_RETRY = "Sign-in sheet unresponsive, retrying (attempt 2/2)"
STATE_LIMIT = 6
RETRY_LIMIT = 12
# On main (2026-12-15) every live test passed, but the report was blocked about 12 s in, which matches a 10 s
# xcresulttool limit expiring. Allow a minute per call, within a total that fits the 5-minute CI step. A call
# that still runs out blocks publication.
CALL_TIMEOUT = 60
TOTAL_TIMEOUT = 240
DEADLINE = time.monotonic() + TOTAL_TIMEOUT


def redact(value, secret):
    if not isinstance(value, str) or len(value) > 4096:
        return None
    value = value.replace(secret, REDACTED)
    credential = CREDENTIAL.search(value)
    if credential:
        value = value[:credential.start()].rstrip() + " " + REDACTED
    return value


def failure_message(value, secret):
    value = redact(value, secret)
    if value is None:
        return None

    # Keep a known assertion and a known description, if present. XCTest can
    # append input, a UI hierarchy or other arbitrary data to either.
    prefix = FAILURE_PREFIX.match(value)
    message = prefix.group() if prefix else ""
    description = value[prefix.end():].removeprefix(" - ") if prefix else value
    for known in TEST_MESSAGES:
        if description == known or description.startswith((known + ";", known + ":", known + " " + REDACTED)):
            message = f"{message} - {known}" if message else known
            break
    if message and value != message:
        message += " " + REDACTED
    return message or None


def report_field(record, key, value, secret):
    # Check the exact value that will be serialized, including reconstructed
    # strings (for example, the filename plus line number).
    if value is not None and redact(value, secret) == value:
        record[key] = value


def result_json(bundle, endpoint, test_id=None):
    arguments = ["xcrun", "xcresulttool", "get", "test-results", endpoint, "--path", str(bundle)]
    if test_id is not None:
        arguments.extend(("--test-id", test_id))
    remaining = DEADLINE - time.monotonic()
    if remaining <= 0:
        raise subprocess.TimeoutExpired(arguments[:5], 0)
    output = subprocess.run(arguments, check=True, capture_output=True, timeout=min(CALL_TIMEOUT, remaining)).stdout
    return json.loads(output)


def descendants(nodes, children_key="children"):
    for node in nodes:
        yield node
        yield from descendants(node.get(children_key, []), children_key)


def failure_location(node, secret):
    for part in descendants([node]):
        location = part.get("sourceLocation") or {}
        path, line = location.get("filePath"), location.get("lineNumber")
        name = path.rsplit("/", 1)[-1] if isinstance(path, str) else None
        if name in SOURCE_FILES and redact(path, secret) == path:
            if type(line) is int and 0 < line < 10000:
                return f"{name}:{line}"
    return None


def is_sign_in_note(title):
    return bool(SIGN_IN_STATE.fullmatch(title) or SHEET_UNRESPONSIVE.fullmatch(title)) or title == SIGN_IN_RETRY


def sign_in_retries(log, secret):
    """Every unresponsive-sheet note and retry in the private log, passed tests included, so a retry that then
    succeeded still shows. Only lines that match the fixed patterns are kept."""
    notes = []
    try:
        with log.open(errors="replace") as lines:
            for line in lines:
                if not line.lstrip().startswith("t ="):
                    continue
                title = re.sub(r"^\s*t =\s*[0-9.]+s\s+", "", line.rstrip())
                if title.startswith("Sign-in sheet unresponsive") and is_sign_in_note(title):
                    if redact(title, secret) == title:
                        notes.append(title)
    except OSError:
        pass
    return notes[:RETRY_LIMIT]


def activity_titles(activities, secret):
    states, recent = [], []
    for run in activities["testRuns"]:
        for node in descendants(run["activities"], "childActivities"):
            title = redact(node.get("title"), secret)
            if title is None or redact(title, secret) != title:
                continue
            if is_sign_in_note(title):
                states.append(title)
            elif ACTIVITY.fullmatch(title.removesuffix(" " + REDACTED)):
                recent.append(title)
    return states[:STATE_LIMIT] + recent[-ACTIVITY_LIMIT:]


def failed_tests(bundle, tests, secret):
    for case in descendants(tests["testNodes"]):
        if case["nodeType"] != "Test Case" or case.get("result") != "Failed":
            continue
        test_id = case.get("nodeIdentifier")
        if isinstance(test_id, str) and test_id + "()" in TEST_NAMES:
            test_id += "()"

        record = {}
        if isinstance(test_id, str) and test_id in TEST_NAMES:
            report_field(record, "testName", test_id, secret)
        failures = []
        for node in descendants(case.get("children", [])):
            if node["nodeType"] != "Failure Message":
                continue
            issue = {}
            report_field(issue, "message", failure_message(node.get("name"), secret), secret)
            report_field(issue, "location", failure_location(node, secret), secret)
            if issue:
                failures.append(issue)
        if failures:
            record["failures"] = failures

        if "testName" in record:
            try:
                titles = activity_titles(result_json(bundle, "activities", test_id), secret)
            except (ValueError, KeyError, TypeError, subprocess.SubprocessError):
                titles = []
            if titles:
                record["activityTitles"] = titles
        yield record


def last_progress(log, secret):
    # Only return fixed names and allowlisted XCTest activities. Never copy log lines.
    stages = {name.split("/")[0] for name in TEST_NAMES}
    progress = {}
    try:
        with log.open(errors="replace") as lines:
            for line in lines:
                if line.startswith("Live QA stage: "):
                    stage = line.rstrip().removeprefix("Live QA stage: ")
                    if stage in stages:
                        progress = {"stage": stage}
                elif line.startswith("Test Case "):
                    match = re.fullmatch(r"Test Case '-\[\w+\.(\w+) (\w+)\]' started\.", line.strip())
                    if match:
                        name = f"{match[1]}/{match[2]}()"
                        if name in TEST_NAMES:
                            progress = {"stage": match[1], "testName": name}
                elif "testName" in progress and line.lstrip().startswith("t ="):
                    title = re.sub(r"^\s*t =\s*[0-9.]+s\s+", "", line.rstrip())
                    if ACTIVITY.fullmatch(title):
                        report_field(progress, "lastActivity", title, secret)
    except OSError:
        pass
    return progress


def main(root, report, secret, outcome="success"):
    if not secret:
        raise ValueError
    bundles = sorted(root.glob("Results/*.xcresult"))
    counts = dict(totalTestCount=0, passedTests=0, failedTests=0, skippedTests=0)
    failures = []
    # A first try that wedged can leave a bundle nobody can read; the second try decides.
    interrupted = outcome in ("failure", "cancelled") or any(b.stem.endswith("-second") for b in bundles)
    incomplete = False
    for bundle in bundles:
        try:
            summary = result_json(bundle, "summary")
            if not isinstance(summary, dict):
                raise ValueError
            values = {name: summary.get(name) for name in counts}
            if any(type(value) is not int or value < 0 for value in values.values()):
                raise ValueError
            if not values["totalTestCount"]:
                incomplete = True
            for name, value in values.items():
                counts[name] += value
            if summary["failedTests"]:
                failures.extend(failed_tests(bundle, result_json(bundle, "tests"), secret))
        except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError, RecursionError):
            if not interrupted:
                raise
            incomplete = True

    data = {**counts, "failedTestDetails": failures}
    retries = sign_in_retries(root / "xcodebuild.log", secret)
    if retries:
        data["signInRetries"] = retries
    if interrupted:
        data["stepOutcome"] = outcome
        data["lastProgress"] = last_progress(root / "xcodebuild.log", secret)
        if incomplete or not counts["totalTestCount"]:
            data["incompleteResults"] = True
    elif not counts["totalTestCount"]:
        raise ValueError
    output = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
    if secret in output:
        raise ValueError
    report.parent.mkdir(parents=True, exist_ok=True)
    report.write_text(output, encoding="utf-8")
    # Show a retry in the job log too: these lines are the fixed patterns above, already checked for the secret.
    for note in retries:
        print(f"::warning title=Live QA sign-in::{note}")


if __name__ == "__main__":
    try:
        main(Path(sys.argv[1]), Path(sys.argv[2]), os.environ["AUN_QA_PASSWORD"],
             os.environ.get("LIVE_TEST_OUTCOME", "success"))
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError, RecursionError) as error:
        # Name only the exception class: its message or output may hold test output.
        sys.exit(f"Live QA output could not be verified ({type(error).__name__}). Publication blocked.")
