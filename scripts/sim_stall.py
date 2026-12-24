#!/usr/bin/env python3
"""Reads an xcodebuild test log and says whether the simulator, not the app, stopped the run.

scripts/ci.sh runs UI tests under a watchdog. When the simulator wedges ("Failed to get launch progress", "Timed out
while requesting screenshot", xcodebuild silent for many minutes), it reboots the simulator and runs once more only
the tests that did not pass. This script makes that call from the first run's log:

    sim_stall.py verdict LOG [--stalled]   exit 0: retry (simulator failures only), exit 1: the result stands
    sim_stall.py passed LOG                one Target/Class/test per line, for -skip-testing on the retry

A test that failed on anything else (an assertion, a crash, a hang the simulator still answered) is a real failure:
the run is never retried, so red stays red.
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
    if len(argv) >= 3 and argv[1] == "verdict":
        retry, reason = verdict(read(argv[2]), stalled="--stalled" in argv[3:])
        print(reason, file=sys.stderr)
        return 0 if retry else 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
