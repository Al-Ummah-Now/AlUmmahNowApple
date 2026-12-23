#!/usr/bin/env python3
"""Which App Store Connect app records exist for the apps CI uploads (read-only: GET /v1/apps, GET /v1/devices).

    python3 scripts/asc_app_records.py                    # table of every release + admin record, missing ones marked
    python3 scripts/asc_app_records.py --require <bundle> # exit 3 if that bundle id has no app record
    python3 scripts/asc_app_records.py --dev-certificates # print how many development certificates the team has

Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8 (an App Store Connect API key). Prints no secret. An upload without a
record fails at export with "Error Downloading App Information"; records can only be created in the App Store Connect
web UI (docs/RELEASING.md, owner checklist step 4).
"""

import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.request

import brands

# (record name, platform shown in App Store Connect's New App dialog, bundle id)
def records(brand_id="default"):
    """The brand's records, then the Admin app's (one app for every brand)."""
    _, entry, _ = brands.load(brand_id)
    shared = brands.platform()
    platform_name = next(b["name"]["en"] for b in shared["brands"] if b["id"] == "default")
    name, apps, admin = entry["name"]["en"], entry["apps"]["apple"], shared["sharedApps"]["apple"]
    listed = [
        (name, "iOS", apps["viewer"]), (f"{name} TV", "tvOS", apps["viewerTv"]),
        (f"{name} for Mac", "macOS", apps["viewerMac"]), (f"{name} Studio", "iOS", apps["studio"]),
        (f"{name} Studio for Mac", "macOS", apps["studioMac"]),
        (f"{platform_name} Admin", "iOS", admin["admin"]), (f"{platform_name} Admin for Mac", "macOS", admin["adminMac"]),
    ]
    qa = shared["qaAppIdSuffix"]
    return [r for title, system, bundle in listed for r in ((title, system, bundle), (f"{title} QA", system, bundle + qa))]


RECORDS = records(os.environ.get("AUN_BRAND", "default"))
API = "https://api.appstoreconnect.apple.com"


def b64url(data):
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def der_to_raw(der):
    """ECDSA DER signature (SEQUENCE of two INTEGERs) → the 64-byte r||s that JWS ES256 uses."""
    if der[0] != 0x30:
        raise ValueError("not a DER sequence")
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    parts = []
    for _ in range(2):
        if der[i] != 0x02:
            raise ValueError("not a DER integer")
        n = der[i + 1]
        value = der[i + 2:i + 2 + n].lstrip(b"\x00")
        if len(value) > 32:
            raise ValueError("integer longer than 32 bytes")
        parts.append(value.rjust(32, b"\x00"))
        i += 2 + n
    return parts[0] + parts[1]


def token(key_id, issuer, p8, now=None):
    now = int(now if now is not None else time.time())
    header = b64url(json.dumps({"alg": "ES256", "kid": key_id, "typ": "JWT"}).encode())
    claims = b64url(json.dumps({"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}).encode())
    signing_input = f"{header}.{claims}".encode()
    with tempfile.TemporaryDirectory() as tmp:
        path = os.path.join(tmp, "key.p8")
        fd = os.open(path, os.O_WRONLY | os.O_CREAT, 0o600)
        with os.fdopen(fd, "w") as f:
            f.write(p8 if p8.endswith("\n") else p8 + "\n")
        der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", path], input=signing_input,
                             capture_output=True, check=True).stdout
    return f"{header}.{claims}.{b64url(der_to_raw(der))}"


def get_all(path, jwt):
    url, items = API + path, []
    while url:
        req = urllib.request.Request(url, headers={"Authorization": f"Bearer {jwt}"})
        with urllib.request.urlopen(req, timeout=30) as response:
            body = json.load(response)
        items += body.get("data", [])
        url = body.get("links", {}).get("next")
    return items


DEVELOPMENT_TYPES = {"DEVELOPMENT", "IOS_DEVELOPMENT", "MAC_APP_DEVELOPMENT"}


def development_count(certificates):
    return sum(1 for c in certificates if c.get("attributes", {}).get("certificateType") in DEVELOPMENT_TYPES)


def missing_records(existing):
    return [r for r in RECORDS if r[2] not in existing]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--require", help="exit 3 if this bundle id has no App Store Connect app record")
    parser.add_argument("--dev-certificates", action="store_true",
                        help="print the team's development certificate count (nothing when it cannot be read)")
    args = parser.parse_args()
    env = {k: os.environ.get(k, "") for k in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")}
    if not all(env.values()):
        print("::notice::App Store Connect records not checked: the API key secrets are not set.")
        return 0
    if args.dev_certificates:
        # Release builds must never make one (scripts/release.sh compares the count before and after each build).
        try:
            jwt = token(env["ASC_KEY_ID"], env["ASC_ISSUER_ID"], env["ASC_KEY_P8"])
            print(development_count(get_all("/v1/certificates?fields[certificates]=certificateType&limit=200", jwt)))
        except Exception as error:
            print(f"::warning::Development certificates not counted: {type(error).__name__}", file=sys.stderr)
        return 0
    try:
        jwt = token(env["ASC_KEY_ID"], env["ASC_ISSUER_ID"], env["ASC_KEY_P8"])
        apps = get_all("/v1/apps?fields[apps]=bundleId,name&limit=200", jwt)
    except Exception as error:  # a check that cannot run must not block a release; the upload reports for itself
        print(f"::warning::App Store Connect records not checked: {type(error).__name__}: {error}")
        return 0
    existing = {a["attributes"]["bundleId"]: a["attributes"]["name"] for a in apps}

    if args.require:
        if args.require in existing:
            print(f"App Store Connect record for {args.require}: {existing[args.require]}")
            return 0
        name, platform = next(((n, p) for n, p, b in RECORDS if b == args.require), ("(any name)", "?"))
        print(f"::error title=No App Store Connect record for {args.require}::Create it in App Store Connect → Apps → "
              f"+ → New App: platform {platform}, name {name}, bundle ID {args.require} (docs/RELEASING.md, step 4). "
              "The API cannot create app records.")
        return 3

    lines = ["| Record | Platform | Bundle ID | In App Store Connect |", "|---|---|---|---|"]
    for name, platform, bundle in RECORDS:
        state = f"yes ({existing[bundle]})" if bundle in existing else "**missing**"
        lines.append(f"| {name} | {platform} | `{bundle}` | {state} |")
    try:
        macs = get_all("/v1/devices?filter[platform]=MAC_OS&fields[devices]=name,status&limit=200", jwt)
        lines.append("")
        lines.append(f"Registered Mac devices: {len(macs)} (development profiles for the Mac archives need the build "
                     "Mac registered; the yearly limit is 100).")
    except Exception as error:
        lines.append(f"\nDevices not listed: {type(error).__name__}")
    report = "\n".join(lines)
    print(report)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write("### App Store Connect app records\n\n" + report + "\n")
    missing = missing_records(existing)
    if missing:
        print("::warning title=App Store Connect records missing::" + "; ".join(
            f"{p} {n} ({b})" for n, p, b in missing) + ". Uploads for these fail until the owner creates them.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
