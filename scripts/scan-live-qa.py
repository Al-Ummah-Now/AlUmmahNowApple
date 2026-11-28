"""Check private live QA output and publish only numeric test counts."""

import json
import os
from pathlib import Path
import re
import subprocess
import sys

PASSWORD_FIELD = re.compile(
    rb"""(?ix)
    (?:"(?:[\w-]*password)"\s*:\s*"([^"\r\n]+)"
    |\b(?:[\w-]*password)\s*=\s*([^\s"'&;,]+)
    |password\s*(?:\[.*?\])?\s*,\s*value\s*:\s*([^\r\n]+))
    """
)


def scan(data, secret):
    if any(secret.encode(encoding) in data for encoding in ("utf-8", "utf-16le", "utf-16be")):
        raise ValueError
    for field in PASSWORD_FIELD.finditer(data):
        value = next(group for group in field.groups() if group is not None).strip()
        if not re.fullmatch(rb"(?i)(?:\*+|(?:\xe2\x80\xa2)+|<redacted>|\[redacted\]|\(null\)|null)", value):
            raise ValueError


def result_json(bundle, secret, *arguments):
    output = subprocess.run(
        ["xcrun", "xcresulttool", *arguments, "--path", str(bundle)],
        check=True, capture_output=True,
    ).stdout
    scan(output, secret)
    return json.loads(output)


def test_cases(nodes):
    for node in nodes:
        if node["nodeType"] == "Test Case":
            yield node["nodeIdentifier"]
        yield from test_cases(node.get("children", []))


def main(root, report, secret):
    if not secret:
        raise ValueError
    scan((root / "xcodebuild.log").read_bytes(), secret)
    bundles = sorted(root.glob("DerivedData/Logs/Test/*.xcresult"))
    if not bundles:
        raise ValueError

    counts = dict(totalTestCount=0, passedTests=0, failedTests=0, skippedTests=0)
    for bundle in bundles:
        for entry in bundle.rglob("*"):
            if entry.is_file():
                scan(entry.read_bytes(), secret)
        summary = result_json(bundle, secret, "get", "test-results", "summary")
        for name in counts:
            value = summary[name]
            if type(value) is not int or value < 0:
                raise ValueError
            counts[name] += value
        tests = result_json(bundle, secret, "get", "test-results", "tests")
        for test_id in set(test_cases(tests["testNodes"])):
            result_json(bundle, secret, "get", "test-results", "activities", "--test-id", test_id)
            result_json(bundle, secret, "get", "test-results", "test-details", "--test-id", test_id)

    if not counts["totalTestCount"]:
        raise ValueError
    output = json.dumps(counts, indent=2) + "\n"
    scan(output.encode(), secret)
    report.parent.mkdir(parents=True, exist_ok=True)
    report.write_text(output)


if __name__ == "__main__":
    try:
        main(Path(sys.argv[1]), Path(sys.argv[2]), os.environ["AUN_QA_PASSWORD"])
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError):
        sys.exit("Live QA output could not be verified. Publication blocked.")
