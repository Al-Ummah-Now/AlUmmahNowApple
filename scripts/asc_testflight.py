#!/usr/bin/env python3
"""TestFlight state of every app CI uploads, and What to Test for the builds a release uploaded (App Store Connect API).

    python3 scripts/asc_testflight.py diagnose [--builds N]                                      # read-only
    python3 scripts/asc_testflight.py what-to-test --uploaded <dir> --build <number> [--wait M]  # release.yml only

`what-to-test` puts store/apple/<app>/metadata/<locale>/release_notes.txt (scripts/release_notes.py) on each build that
left a `<scheme>[-qa]-upload.txt` in <dir>. A new build takes minutes to appear, so it asks until every build has its
text or M minutes have passed, then fails and names the builds without one. Running it again is safe.

`diagnose` prints, per app record: beta groups (internal/external, access to all builds, public link, tester counts by state),
the latest builds (processing, internal/external TestFlight state, encryption answer, expiry, groups), Beta App Review
submissions, and whether the beta review details and test information are filled in. This repository is public:
it prints counts and states only, never a tester's or reviewer's name or e-mail. Tester queries ask the API for
`state` and `inviteType` alone, so personal fields are never even downloaded.

Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (an App Store Connect API key).
"""

import argparse
import json
import os
import pathlib
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from collections import Counter

import brands
from asc_app_records import API, RECORDS, token
from asc_store_info import call

STORE = pathlib.Path(__file__).resolve().parent.parent / "store" / "apple"
LOCALES = ("en-US", "ar-SA")

# Only these attributes are ever printed; everything else the API returns is ignored.
GROUP_FIELDS = "name,isInternalGroup,hasAccessToAllBuilds,publicLinkEnabled,publicLinkLimitEnabled,feedbackEnabled"
BUILD_FIELDS = "version,uploadedDate,expirationDate,expired,processingState,usesNonExemptEncryption,buildAudienceType"


class Api:
    def __init__(self, env):
        self.env = env
        self._jwt = None
        self._minted = 0

    def jwt(self):
        if not self._jwt or time.time() - self._minted > 480:  # tokens last 10 minutes
            self._jwt = token(self.env["ASC_KEY_ID"], self.env["ASC_ISSUER_ID"], self.env["ASC_KEY_P8"])
            self._minted = time.time()
        return self._jwt

    def get(self, path, params=None):
        url = API + path + ("?" + urllib.parse.urlencode(params, safe="[],") if params else "")
        req = urllib.request.Request(url, headers={"Authorization": f"Bearer {self.jwt()}"})
        with urllib.request.urlopen(req, timeout=30) as response:
            return json.load(response)

    def get_all(self, path, params=None, cap=1000):
        body = self.get(path, params)
        data, included = list(body.get("data") or []), list(body.get("included") or [])
        nxt = (body.get("links") or {}).get("next")
        while nxt and len(data) < cap:
            req = urllib.request.Request(nxt, headers={"Authorization": f"Bearer {self.jwt()}"})
            with urllib.request.urlopen(req, timeout=30) as response:
                body = json.load(response)
            data += body.get("data") or []
            included += body.get("included") or []
            nxt = (body.get("links") or {}).get("next")
        return data, included


def api_error(error):
    """A short, non-personal description of a failed call: HTTP status and Apple's error codes."""
    if isinstance(error, urllib.error.HTTPError):
        try:
            errors = json.load(error).get("errors") or []
            codes = ", ".join(sorted({f"{e.get('code')}: {e.get('title')}" for e in errors}))
        except Exception:
            codes = ""
        return f"HTTP {error.code}" + (f" ({codes})" if codes else "")
    return type(error).__name__


def tester_counts(testers):
    """{'state': n} and {'inviteType': n} from betaTesters fetched with fields state,inviteType only."""
    states = Counter((t.get("attributes") or {}).get("state") or "UNKNOWN" for t in testers)
    invites = Counter((t.get("attributes") or {}).get("inviteType") or "UNKNOWN" for t in testers)
    return dict(sorted(states.items())), dict(sorted(invites.items()))


def fmt_counts(counts):
    return ", ".join(f"{k} {v}" for k, v in counts.items()) or "none"


def diagnose_app(api, name, bundle, app_id, builds_wanted, out):
    out.append(f"\n## {name} (`{bundle}`)\n")

    # App-level testers (every tester of the app, in any group or added to a build alone).
    try:
        testers, _ = api.get_all("/v1/betaTesters", {"filter[apps]": app_id, "fields[betaTesters]": "state,inviteType",
                                                    "limit": 200})
        states, invites = tester_counts(testers)
        out.append(f"- Testers on the app: {len(testers)} (states: {fmt_counts(states)}; invite: {fmt_counts(invites)})")
    except Exception as error:
        out.append(f"- Testers on the app: not read ({api_error(error)})")

    # Beta review details and test information: only whether each is filled in.
    try:
        detail = api.get(f"/v1/apps/{app_id}/betaAppReviewDetail")["data"]["attributes"]
        filled = {k: bool(detail.get(k)) for k in ("contactFirstName", "contactLastName", "contactPhone",
                                                    "contactEmail")}
        out.append(f"- Beta App Review contact filled: {fmt_counts({k: 'yes' if v else 'NO' for k, v in filled.items()})};"
                   f" sign-in required: {detail.get('demoAccountRequired')}"
                   f" (demo account name filled: {'yes' if detail.get('demoAccountName') else 'no'})")
    except Exception as error:
        out.append(f"- Beta App Review details: not read ({api_error(error)})")
    try:
        locs, _ = api.get_all(f"/v1/apps/{app_id}/betaAppLocalizations")
        parts = []
        for loc in locs:
            a = loc.get("attributes") or {}
            parts.append(f"{a.get('locale')}: description {'yes' if a.get('description') else 'NO'}, feedback e-mail "
                         f"{'yes' if a.get('feedbackEmail') else 'NO'}, privacy URL "
                         f"{'yes' if a.get('privacyPolicyUrl') else 'no'}")
        out.append(f"- Test information (beta app localizations): {'; '.join(parts) or 'NONE'}")
    except Exception as error:
        out.append(f"- Test information: not read ({api_error(error)})")
    try:
        lic = api.get(f"/v1/apps/{app_id}/betaLicenseAgreement")["data"]["attributes"]
        out.append(f"- Beta licence agreement text: {'set' if lic.get('agreementText') else 'empty (Apple default)'}")
    except Exception as error:
        out.append(f"- Beta licence agreement: not read ({api_error(error)})")

    # Groups.
    group_builds = {}
    try:
        groups, _ = api.get_all("/v1/betaGroups", {"filter[app]": app_id, "fields[betaGroups]": GROUP_FIELDS,
                                                   "limit": 200})
    except Exception as error:
        groups = []
        out.append(f"- Beta groups: not read ({api_error(error)})")
    if not groups:
        out.append("- Beta groups: **NONE** (no tester can get a build)")
    for i, group in enumerate(groups, 1):
        a = group.get("attributes") or {}
        kind = "internal" if a.get("isInternalGroup") else "external"
        # Group names are chosen by the owner and could name a person; print a label instead.
        label = f"group {i} ({kind})"
        try:
            testers, _ = api.get_all(f"/v1/betaGroups/{group['id']}/betaTesters",
                                     {"fields[betaTesters]": "state,inviteType", "limit": 200})
            states, invites = tester_counts(testers)
            tester_line = f"{len(testers)} testers (states: {fmt_counts(states)}; invite: {fmt_counts(invites)})"
        except Exception as error:
            tester_line = f"testers not read ({api_error(error)})"
        try:
            builds, _ = api.get_all(f"/v1/betaGroups/{group['id']}/builds", {"fields[builds]": "version", "limit": 200})
            for b in builds:
                group_builds.setdefault(b["id"], []).append(label)
            build_line = f"{len(builds)} builds assigned"
        except Exception as error:
            build_line = f"builds not read ({api_error(error)})"
        out.append(f"- {label}: all builds automatically {a.get('hasAccessToAllBuilds')}, public link "
                   f"{a.get('publicLinkEnabled')}, feedback {a.get('feedbackEnabled')}; {tester_line}; {build_line}")

    # Latest builds.
    try:
        builds, included = api.get_all("/v1/builds", {
            "filter[app]": app_id, "sort": "-uploadedDate", "limit": builds_wanted,
            "fields[builds]": BUILD_FIELDS + ",preReleaseVersion,buildBetaDetail",
            "include": "preReleaseVersion,buildBetaDetail",
            "fields[preReleaseVersions]": "version,platform",
            "fields[buildBetaDetails]": "autoNotifyEnabled,internalBuildState,externalBuildState",
        }, cap=builds_wanted)
        builds = builds[:builds_wanted]
    except Exception as error:
        out.append(f"- Builds: not read ({api_error(error)})")
        return
    if not builds:
        out.append("- Builds: **NONE** uploaded")
        return
    by_key = {(x["type"], x["id"]): x.get("attributes") or {} for x in included}
    reviews = {}
    try:
        subs, _ = api.get_all("/v1/betaAppReviewSubmissions", {"filter[build]": ",".join(b["id"] for b in builds),
                                                               "fields[betaAppReviewSubmissions]": "betaReviewState,build",
                                                               "include": "build"})
        for s in subs:
            bid = (((s.get("relationships") or {}).get("build") or {}).get("data") or {}).get("id")
            reviews[bid] = (s.get("attributes") or {}).get("betaReviewState")
    except Exception as error:
        out.append(f"- Beta App Review submissions: not read ({api_error(error)})")
    out.append("")
    out.append("| Build | Uploaded | Processing | Internal | External | Auto-notify | Encryption | Expired | Review | Groups |")
    out.append("|---|---|---|---|---|---|---|---|---|---|")
    for b in builds:
        a = b.get("attributes") or {}
        rel = b.get("relationships") or {}
        pre = by_key.get(("preReleaseVersions", ((rel.get("preReleaseVersion") or {}).get("data") or {}).get("id")), {})
        det = by_key.get(("buildBetaDetails", ((rel.get("buildBetaDetail") or {}).get("data") or {}).get("id")), {})
        out.append(f"| {pre.get('version', '?')} ({a.get('version')}) {pre.get('platform', '')} | "
                   f"{(a.get('uploadedDate') or '')[:16]} | {a.get('processingState')} | "
                   f"{det.get('internalBuildState')} | {det.get('externalBuildState')} | {det.get('autoNotifyEnabled')} | "
                   f"{a.get('usesNonExemptEncryption')} | {a.get('expired')} | {reviews.get(b['id'], '-')} | "
                   f"{', '.join(group_builds.get(b['id'], [])) or 'none'} |")


def diagnose(args):
    env = {k: os.environ.get(k, "") for k in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")}
    if not all(env.values()):
        print("::error::ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 are needed.")
        return 2
    api = Api(env)
    apps, _ = api.get_all("/v1/apps", {"fields[apps]": "bundleId,name", "limit": 200})
    ids = {a["attributes"]["bundleId"]: a["id"] for a in apps}
    out = ["# TestFlight diagnostics (counts and states only)"]
    for name, platform, bundle in RECORDS:
        if bundle not in ids:
            out.append(f"\n## {name} (`{bundle}`)\n\n- no App Store Connect record")
            continue
        diagnose_app(api, f"{name} ({platform})", bundle, ids[bundle], args.builds, out)
    report = "\n".join(out)
    print(report)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(report + "\n")
    return 0


def uploaded_builds(folder):
    """{bundle id: store folder} of the apps whose upload scripts/release.sh recorded in `folder`."""
    names = {p.name for p in pathlib.Path(folder).rglob("*-upload.txt")}
    found = {}
    for app in json.loads((STORE / "apps.json").read_text(encoding="utf-8"))["apps"]:
        for file_suffix, id_suffix in (("", ""), ("-qa", brands.platform()["qaAppIdSuffix"])):
            if f"{app['scheme']}{file_suffix}-upload.txt" in names:
                found[app["bundle"] + id_suffix] = app["dir"]
    return found


def set_what_to_test(request, bundle, build_number, texts):
    """Whether the build is there; if so, it has these texts afterwards. request(method, path, body=None) → JSON."""
    apps = request("GET", f"/v1/apps?filter[bundleId]={bundle}&fields[apps]=bundleId&limit=200")["data"]
    app = next((a["id"] for a in apps if a["attributes"]["bundleId"] == bundle), None)
    if not app:
        raise RuntimeError("no App Store Connect record")
    builds = request("GET", f"/v1/builds?filter[app]={app}&filter[version]={build_number}&fields[builds]=version")["data"]
    if not builds:
        return False
    build = builds[0]["id"]
    current = {loc["attributes"]["locale"]: loc for loc in
               request("GET", f"/v1/builds/{build}/betaBuildLocalizations?limit=50")["data"]}
    for locale, text in texts.items():
        there = current.get(locale)
        if there and there["attributes"].get("whatsNew") == text:
            continue
        if there:
            request("PATCH", f"/v1/betaBuildLocalizations/{there['id']}", {"data": {
                "type": "betaBuildLocalizations", "id": there["id"], "attributes": {"whatsNew": text}}})
        else:
            request("POST", "/v1/betaBuildLocalizations", {"data": {
                "type": "betaBuildLocalizations", "attributes": {"locale": locale, "whatsNew": text},
                "relationships": {"build": {"data": {"type": "builds", "id": build}}}}})
    return True


def what_to_test(request, builds, build_number, wait, clock=time.monotonic, sleep=time.sleep):
    """Tries every build until it has its text or `wait` seconds have passed; returns {bundle id: why it has none}."""
    deadline, waiting = clock() + wait, dict.fromkeys(builds, "")
    while True:
        for bundle in list(waiting):
            texts = {loc: (STORE / builds[bundle] / "metadata" / loc / "release_notes.txt").read_text(encoding="utf-8").strip()
                     for loc in LOCALES}
            try:
                if set_what_to_test(request, bundle, build_number, texts):
                    print(f"{bundle} ({build_number}): What to Test set in {', '.join(LOCALES)}", flush=True)
                    del waiting[bundle]
                    continue
                waiting[bundle] = "the build has not appeared"
            except (RuntimeError, OSError, ValueError) as error:  # a build that just appeared can refuse for a moment
                waiting[bundle] = str(error) or type(error).__name__
            print(f"{bundle} ({build_number}): {waiting[bundle]}", flush=True)
        if not waiting or clock() >= deadline:
            return waiting
        sleep(60)


def what_to_test_command(args):
    builds = uploaded_builds(args.uploaded)
    if not builds:
        print("::notice title=What to Test skipped::This run uploaded no build to TestFlight.")
        return 0
    api = Api(os.environ)
    left = what_to_test(lambda method, path, body=None: call(method, path, api.jwt(), body), builds, args.build, args.wait * 60)
    for bundle, reason in left.items():
        print(f"::error title={bundle} ({args.build}) has no What to Test::{reason}. The build itself is uploaded; "
              "re-run this job, or enter the text in App Store Connect → TestFlight.")
    return 1 if left else 0


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    d = sub.add_parser("diagnose", help="print TestFlight groups, testers (counts) and builds per app")
    d.add_argument("--builds", type=int, default=4)
    w = sub.add_parser("what-to-test", help="set What to Test on the builds a release uploaded")
    w.add_argument("--uploaded", required=True, help="folder with the *-upload.txt files of scripts/release.sh")
    w.add_argument("--build", required=True, help="the build number (CFBundleVersion)")
    w.add_argument("--wait", type=int, default=30, help="minutes to wait for the builds to appear")
    args = parser.parse_args()
    return {"diagnose": diagnose, "what-to-test": what_to_test_command}[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
