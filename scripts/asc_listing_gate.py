#!/usr/bin/env python3
"""Can this app's store listing be updated now? Asked by the release's listing jobs (read-only: GET requests only).

    python3 scripts/asc_listing_gate.py viewer-ios                  # before any picture is made
    python3 scripts/asc_listing_gate.py viewer-ios --before-upload  # again, right before fastlane deliver

`viewer-ios` is a store/apple/apps.json "dir". Writes `run=true` to $GITHUB_OUTPUT when deliver may go on. When Apple
holds the version (waiting for review and the like) it exits 0 without it, with a notice and a line in the run summary:
an expected state, not a failure. Exits 1 on a state it does not know, a missing app record or an API failure. Needs
ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (without them the listing is skipped, as unsigned builds are).
"""

import argparse
import json
import os
import sys
import time
import urllib.error
from pathlib import Path
from typing import NamedTuple

from asc_app_records import get_all, token

STORE = Path(__file__).resolve().parent.parent / "store" / "apple"
PLATFORMS = {"ios": "IOS", "osx": "MAC_OS", "appletvos": "TV_OS"}  # apps.json (fastlane's names) → the API's

# Every AppVersionState of App Store Connect API 4.6 is in one of these groups
# (developer.apple.com/documentation/appstoreconnectapi/appversionstate). What can be edited in each is the "Editable"
# column and the notes of developer.apple.com/help/app-store-connect/reference/app-information/app-and-submission-statuses.
#
# Editable: Apple lets texts and screenshots change, and deliver (2.243.0, get_edit_app_store_version) picks this version.
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
# Locked:
# - In Review, Pending Developer Release, Pending Apple Release, Processing for Distribution: not editable.
# - Waiting for Review, Ready for Review: some texts are editable, screenshots are not. deliver takes a version that is
#   waiting for review for an editable one: it renames it and changes its texts before the screenshots are refused.
# - Accepted (another item of the submission was rejected), Waiting for Export Compliance: marked editable, but deliver
#   does not pick these versions and would ask for a second one. The same goes for Ready for Review.
LOCKED = {"WAITING_FOR_REVIEW", "IN_REVIEW", "READY_FOR_REVIEW", "ACCEPTED", "WAITING_FOR_EXPORT_COMPLIANCE",
          "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE", "PROCESSING_FOR_DISTRIBUTION"}
# Released, now or before: finished, so deliver creates the next version.
LIVE = {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION"}


class UnknownState(RuntimeError):
    """Apple reports a state this script has no rule for: neither uploading nor skipping would be right."""


class Decision(NamedTuple):
    upload: bool
    version: str = ""
    state: str = ""


def decide(versions):
    """One platform's appStoreVersions → upload, or skip and which version holds it.

    The newest version that is not released yet decides, by number as deliver sorts them.
    """
    open_ = []
    for version in versions:
        number, state = version["attributes"].get("versionString"), version["attributes"].get("appVersionState")
        if state not in EDITABLE | LOCKED | LIVE:
            raise UnknownState(f"version {number} is in the state {state!r}, which scripts/asc_listing_gate.py does not "
                               "know; look it up in Apple's documentation and add it to EDITABLE, LOCKED or LIVE")
        if state not in LIVE:
            open_.append(([int(part) for part in number.split(".")], number, state))
    if not open_:
        return Decision(True)
    _, number, state = max(open_)
    return Decision(state in EDITABLE, number, state)


def read(path, jwt, tries=3):
    """get_all, asked again after a passing outage: the second check comes after up to an hour of making pictures."""
    for left in reversed(range(tries)):
        try:
            return get_all(path, jwt)
        except (urllib.error.URLError, TimeoutError) as error:
            refused = isinstance(error, urllib.error.HTTPError) and error.code != 429 and error.code < 500
            if refused or not left:
                raise
            time.sleep(10)


def versions_of(app, env):
    jwt = token(env["ASC_KEY_ID"], env["ASC_ISSUER_ID"], env["ASC_KEY_P8"])
    records = {a["attributes"]["bundleId"]: a["id"] for a in read("/v1/apps?fields[apps]=bundleId&limit=200", jwt)}
    if app["bundle"] not in records:
        raise RuntimeError(f"no app record for {app['bundle']} (docs/RELEASING.md, step 4)")
    return read(f"/v1/apps/{records[app['bundle']]}/appStoreVersions?filter[platform]={PLATFORMS[app['platform']]}"
                "&fields[appStoreVersions]=versionString,appVersionState&limit=200", jwt)


def append(variable, text):
    if os.environ.get(variable):
        with open(os.environ[variable], "a", encoding="utf-8") as f:
            f.write(text + "\n")


def skip(name, reason):
    print(f"::notice title={name} listing not updated::{reason}")
    append("GITHUB_STEP_SUMMARY", f"### {name}: store listing not updated\n\n{reason}\n")
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("app", help="a store/apple/apps.json dir")
    parser.add_argument("--before-upload", action="store_true", help="the pictures are made, deliver comes next")
    args = parser.parse_args(argv)
    app = next(a for a in json.loads((STORE / "apps.json").read_text())["apps"] if a["dir"] == args.app)
    env = {k: os.environ.get(k, "") for k in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")}
    missing = [k for k, value in env.items() if not value]
    if missing:
        return skip(args.app, f"{args.app}: missing secret(s): {', '.join(missing)}.")
    try:
        decision = decide(versions_of(app, env))
    except Exception as error:  # whatever went wrong, the state is not known: red, never a skip
        print(f"::error title={args.app} listing: App Store version state not read::{type(error).__name__}: {error}")
        return 1
    if not decision.upload:
        when = " It changed while the pictures were being made; they were not uploaded." if args.before_upload else ""
        return skip(args.app, f"{args.app}: version {decision.version} is {decision.state} in App Store Connect, so Apple "
                              f"does not let its listing change.{when} Texts and screenshots are updated with the first "
                              "release after the review ends.")
    found = f"version {decision.version} is {decision.state}" if decision.version else "no open version, deliver creates it"
    print(f"{args.app}: {found}; the listing can be updated.")
    append("GITHUB_OUTPUT", "run=true")
    return 0


if __name__ == "__main__":
    sys.exit(main())
