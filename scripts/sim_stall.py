#!/usr/bin/env python3
"""Reads an xcodebuild test log and says whether the simulator, not the app, stopped the run.

scripts/ci.sh runs UI tests under a watchdog. When the simulator wedges ("Failed to get launch progress", "Timed out
while requesting screenshot", xcodebuild silent for many minutes), it reboots the simulator and runs once more only
the tests that did not pass. This script makes that call from the first run's log:

    sim_stall.py verdict LOG [--stalled]   exit 0: retry (simulator failures only), exit 1: the result stands
    sim_stall.py passed LOG                one Target/Class/test per line, for -skip-testing on the retry
    sim_stall.py explained LOG RETRY       exit 0: the green retry made up for what the first run missed

A test that failed on anything else (an assertion, a crash, a hang the simulator still answered) is a real failure:
the run is never retried, so red stays red. (A CI job with a prebuilt plan gives it one more run all the same.)

A retry that passes is only believed when it ran what the first run missed. xcodebuild can fail with every test passed (a
crash outside a test); the retry then has nothing to run, and its success says nothing.
"""

import re
import sys

# The simulator or its test services stopped answering. None of these come from an app's own code.
SIM_FAILURE = re.compile(
    r"Failed to get launch progress"
    r"|Timed out while requesting screenshot"
    r"|Failed to get screenshot"
    r"|Failed to terminate .* Timed out"
    r"|Lost connection to the test manager service"
    r"|Test runner never began executing tests"
    r"|operation never finished bootstrapping"
    r"|Failed to install or launch the test runner"
    r"|Unable to boot the Simulator"
    r"|Invalid parameter not satisfying: devicePair"
    # The UI test runner never started: testmanagerd on the simulator did not answer.
    r"|The test runner timed out while preparing to run tests"
    # The same stall, ended by XCTest's own stall handler (2026-12-24, run 51551944563). Any other crash stays red.
    r"|The test runner crashed while preparing to run tests: .*handleStalledWait"
    r"|Timed out after [0-9.]+s while initiating control session with daemon"
    r"|Test runner exited before starting test execution"
    r"|The test runner failed to initialize for UI testing"
)

CASE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (passed|failed)")
ERROR = re.compile(r"error: -\[(\w+)\.(\w+) (\w+)\] : (.*)")

STATE = re.compile(r"Test Case '-\[(\w+)\.(\w+) (\w+)\]' (started|passed|failed|skipped)")
# Swift Testing: "✔ Test onlyOnce() passed after 0.1 seconds." Not its suites, its arguments or the run as a whole.
SWIFT_STATE = re.compile(r"[^\w\s] Test (?!case |run )(.+?)(?: with \d+ test cases?)? (started|passed|failed|skipped)\b")


def read(path):
    with open(path, encoding="utf-8", errors="replace") as log:
        return log.read().splitlines()


def passed(lines):
    seen = []
    for line in lines:
        match = CASE.search(line)
        if match and match.group(4) == "passed":
            name = "/".join(match.group(1, 2, 3))
            if name not in seen:
                seen.append(name)
    return seen


def states(lines):
    """How each test that began stands at the end of the log; a failure is kept whatever follows it."""
    seen = {}
    for line in lines:
        match = STATE.search(line)
        swift = None if match else SWIFT_STATE.search(line)
        if match:
            name, state = "/".join(match.group(1, 2, 3)), match.group(4)
        elif swift:
            name, state = swift.groups()
        else:
            continue
        if seen.get(name) != "failed":
            seen[name] = state
    return seen


def explained(first, retry):
    """(believed, reason), for a retry that xcodebuild called a success."""
    before, after = states(first), states(retry)
    missed = [name for name, state in before.items() if state in ("started", "failed")]
    still = [name for name in missed if after.get(name) not in ("passed", "skipped")]
    if still:
        return False, "the second run did not pass: " + ", ".join(still)
    if missed:
        return True, "passed in the second run: " + ", ".join(missed)
    late = [name for name, state in after.items() if state == "passed" and name not in before]
    if late:
        return True, f"{len(late)} tests ran only in the second run"
    return False, "every test had passed; the first run failed outside a test"


def verdict(lines, stalled=False):
    """(retry, reason)."""
    failed = []
    errors = {}
    for line in lines:
        match = CASE.search(line)
        if match and match.group(4) == "failed":
            failed.append("/".join(match.group(1, 2, 3)))
        match = ERROR.search(line)
        if match:
            errors.setdefault("/".join(match.group(1, 2, 3)), []).append(match.group(4))
    real = [name for name in failed if not errors.get(name) or not all(SIM_FAILURE.search(e) for e in errors[name])]
    if real:
        return False, "real failures: " + ", ".join(real)
    if failed:
        return True, "simulator failures only: " + ", ".join(failed)
    if any(SIM_FAILURE.search(line) for line in lines):
        return True, "the simulator failed outside a test"
    if stalled:
        return False, "silence without a simulator diagnostic"
    return False, "no simulator failure"


def main(argv):
    if len(argv) >= 3 and argv[1] == "passed":
        print("\n".join(passed(read(argv[2]))))
        return 0
    if len(argv) >= 4 and argv[1] == "explained":
        believed, reason = explained(read(argv[2]), read(argv[3]))
        print(reason, file=sys.stderr)
        return 0 if believed else 1
    if len(argv) >= 3 and argv[1] == "verdict":
        retry, reason = verdict(read(argv[2]), stalled="--stalled" in argv[3:])
        print(reason, file=sys.stderr)
        return 0 if retry else 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
