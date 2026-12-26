#!/usr/bin/env python3
"""Puts an app's creative assets (product page header, search results picture) on the version being prepared.

    python3 scripts/asc_creative_assets.py viewer-ios            # dry run: reads, compares, says what would change
    python3 scripts/asc_creative_assets.py viewer-ios --upload   # makes those changes

`viewer-ios` is a store/apple/apps.json "dir"; the pictures are store/apple/<app>/creative/<en-US|ar-SA>/{header,search}.png.
Apple shows them on iOS and iPadOS 27 or later.

App Store Connect API 4.6, App Asset Library: reserve an image, send its bytes, commit, wait until it is processed, then
place it on the version's text of that language. What Apple accepts (sizes, file types, placement groups, limits) is read
from appAssetLibraryRefData in every run, as Apple asks, never written here. Idempotent: a picture's name in the library
has a hash of its bytes, so a second run uploads and places nothing. All checks come before the first change.

It never submits anything for review, makes no version, and changes no version Apple holds (asc_listing_gate.py's rules:
exit 0 with a notice). A picture it replaces leaves the version and stays in the library. Needs ASC_KEY_ID, ASC_ISSUER_ID
and ASC_KEY_P8; prints no secret and no upload address (those need no sign-in).
"""

import argparse
import hashlib
import json
import os
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import NamedTuple

from asc_app_records import token
from asc_listing_gate import LIVE, PLATFORMS, append, decide, read
from asc_store_info import call

STORE = Path(__file__).resolve().parent.parent / "store" / "apple"
LOCALES = ("en-US", "ar-SA")
CATEGORY = "CREATIVE_ASSETS"
# file name → (placement type, the size Apple's page gives: help/app-store-connect/reference/app-information/
# creative-assets-specifications, 2026-12-26). The size is for the check without a network (CI job "store").
KINDS = {"header": ("PRODUCT_PAGE_HEADER_ASSET", (3840, 1646)),
         "search": ("APP_STORE_SEARCH_RESULTS_ASSET", (3840, 2560))}
SURFACES = {"IPHONE_APP_STORE", "IPAD_APP_STORE", "ANY"}  # of an iOS version
UNFINISHED = {"AWAITING_UPLOAD", "FAILED"}  # an upload that broke off: removed and sent again
UNUSABLE = {"REJECTED", "ARCHIVED"}  # someone's decision, not ours to undo
PROCESSING = {"UPLOAD_COMPLETE", "COMPLETE"}
TOKEN_SECONDS = 300  # a token lasts 600 (asc_app_records.token); uploads and processing can take longer


class Refused(RuntimeError):
    """App Store Connect or the pictures are not as needed; the message says what to do."""


class Picture(NamedTuple):
    app: str
    locale: str
    kind: str
    path: Path
    size: tuple
    alpha: bool
    data: bytes

    @property
    def placement_type(self):
        return KINDS[self.kind][0]

    @property
    def name(self):
        return f"{self.app}-{self.kind}-{self.locale}-{hashlib.sha256(self.data).hexdigest()[:12]}.png"


def png_facts(data):
    """(width, height), whether it has transparency."""
    if data[:8] != b"\x89PNG\r\n\x1a\n" or data[12:16] != b"IHDR":
        raise ValueError("not a PNG")
    width, height, _, colour = struct.unpack(">IIBB", data[16:26])
    transparent, at = colour in (4, 6), 8
    while at + 8 <= len(data):
        length, chunk = struct.unpack(">I4s", data[at:at + 8])
        transparent = transparent or chunk == b"tRNS"
        at += 12 + length
    if at != len(data) or chunk != b"IEND":
        raise ValueError("a PNG that is cut off")
    return (width, height), transparent


def pictures(app, store=STORE):
    """The app's pictures and what is wrong with them, without a network. No creative folder: neither."""
    folder, found, problems = store / app / "creative", [], []
    if not folder.is_dir():
        return found, problems
    wanted = {folder / locale / f"{kind}.png": (locale, kind) for locale in LOCALES for kind in KINDS}
    for path in sorted(p for p in folder.rglob("*") if p.is_file() and p not in wanted and p.name != ".DS_Store"):
        problems.append(f"{app}/creative/{path.relative_to(folder)}: not one of the pictures App Store Connect gets")
    for path, (locale, kind) in wanted.items():
        where = f"{app}/creative/{locale}/{kind}.png"
        if not path.is_file():
            problems.append(f"{where} is missing: every language has every picture")
            continue
        data = path.read_bytes()
        try:
            size, alpha = png_facts(data)
        except (ValueError, struct.error) as error:
            problems.append(f"{where}: {error}")
            continue
        if size != KINDS[kind][1]:
            problems.append(f"{where} is {size[0]}×{size[1]}, not {KINDS[kind][1][0]}×{KINDS[kind][1][1]}")
        if alpha:
            problems.append(f"{where} has transparency, which Apple refuses")
        found.append(Picture(app, locale, kind, path, size, alpha, data))
    return found, problems


def accepting_specs(picture, catalog):
    """placement group → the specifications this picture meets there, from Apple's reference data."""
    kind = picture.placement_type
    limits = {group for feature in catalog.get("features") or [] if feature.get("featureId") == "APP_STORE_VERSIONS"
              for policy in feature.get("placementPolicies") or [] if policy.get("placementType") == kind
              for limit in policy.get("groupLimits") or [] if (limit.get("maxCount") or 0) > 0
              for group in limit.get("groupIds") or []}
    platforms = {}
    for group in catalog.get("placementProfileGroups") or []:
        platforms.setdefault(group.get("placementProfileGroupId"), set()).add(group.get("platform"))
    entry = next((t for t in catalog.get("placementTypes") or [] if t.get("placementTypeId") == kind), None)
    if entry is None or not limits:
        raise Refused(f"Apple's reference data has no {kind} for App Store versions of this account")
    if CATEGORY not in (entry.get("acceptsAssetCategories") or []):
        raise Refused(f"{kind} no longer takes {CATEGORY}")
    specs, reasons, accepted = {s.get("specId"): s for s in catalog.get("imageSpecs") or []}, [], {}
    for mapping in entry.get("specMappings") or []:
        group = mapping.get("placementGroupId")
        if group not in limits or not platforms.get(group, set()) & SURFACES:
            continue
        for spec_id in mapping.get("specs") or []:
            if spec_id in specs:
                why = mismatch(picture, specs[spec_id])
                if why:
                    reasons.append(f"{specs[spec_id].get('shortName') or spec_id}: {why}")
                else:
                    accepted.setdefault(group, set()).add(spec_id)
    if not accepted:
        raise Refused(f"{picture.locale} {picture.kind}: no specification for iPhone or iPad takes it "
                      f"({'; '.join(dict.fromkeys(reasons)) or 'none is listed'})")
    return accepted


def mismatch(picture, spec):
    (width, height), size = picture.size, spec.get("dimensions") or {}
    if not (size.get("minWidth", 0) <= width <= size.get("maxWidth", width)
            and size.get("minHeight", 0) <= height <= size.get("maxHeight", height)):
        return (f"wants {size.get('minWidth')}–{size.get('maxWidth')} × {size.get('minHeight')}–{size.get('maxHeight')}, "
                f"the picture is {width}×{height}")
    if ".png" not in [e.lower() for e in spec.get("fileExtensions") or [".png"]]:
        return "takes no PNG"
    if len(picture.data) > (spec.get("maxFileSize") or len(picture.data)):
        return f"takes {spec['maxFileSize']} bytes at most, the picture has {len(picture.data)}"
    if picture.alpha and not spec.get("alphaAllowed"):
        return "takes no transparency"
    return None


class Connection:
    """App Store Connect for one run. Without `upload` a change is refused here, whatever the code above asks for."""

    def __init__(self, env, upload):
        self.env, self.upload, self.made, self.jwt = env, upload, 0.0, ""

    def token(self):
        if not self.jwt or time.monotonic() - self.made > TOKEN_SECONDS:
            self.jwt = token(self.env["ASC_KEY_ID"], self.env["ASC_ISSUER_ID"], self.env["ASC_KEY_P8"])
            self.made = time.monotonic()
        return self.jwt

    def all(self, path):
        return read(path, self.token())

    def one(self, path):
        return call("GET", path, self.token())["data"]

    def change(self, method, path, body=None):
        if not self.upload:
            raise AssertionError(f"a dry run asked for {method} {path}")
        return call(method, path, self.token(), body).get("data")


def versions(connection, app):
    records = {a["attributes"]["bundleId"]: a["id"]
               for a in connection.all("/v1/apps?fields[apps]=bundleId&limit=200")}
    if app["bundle"] not in records:
        raise Refused(f"no app record for {app['bundle']} (docs/RELEASING.md, step 4)")
    record = records[app["bundle"]]
    return record, connection.all(f"/v1/apps/{record}/appStoreVersions?filter[platform]={PLATFORMS[app['platform']]}"
                                  "&fields[appStoreVersions]=versionString,appVersionState&limit=200")


class Step(NamedTuple):
    """One picture: what the library has of it, and the version's placements to add and take away."""
    picture: Picture
    specs: dict           # group → specification ids
    localization: str
    image: str            # the library's finished copy, "" to upload
    leftovers: list       # our own broken-off uploads
    add: list             # groups
    remove: dict          # group → placement ids


def plan(connection, found, library, version_id):
    """Every step, before anything changes. Raises Refused with all the reasons at once."""
    catalog = (connection.all("/v1/appAssetLibraryRefData") or [{}])[0].get("attributes") or {}
    images = connection.all(f"/v1/appAssetLibraries/{library}/images?filter[category]={CATEGORY}&limit=200")
    localizations = {}
    if version_id:
        localizations = {item["attributes"]["locale"]: item["id"] for item in connection.all(
            f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations"
            "?fields[appStoreVersionLocalizations]=locale&limit=200")}
    steps, problems = [], []
    for picture in found:
        try:
            specs = accepting_specs(picture, catalog)
        except Refused as error:
            problems.append(str(error))
            continue
        where = localizations.get(picture.locale, "")
        if version_id and not where:
            problems.append(f"the version has no {picture.locale} text; run the release's listing job first")
            continue
        ours = [i for i in images if i["attributes"].get("fileName") == picture.name]
        states = {i["id"]: i["attributes"].get("state") for i in ours}
        if set(states.values()) & UNUSABLE:
            problems.append(f"{picture.locale} {picture.kind}: App Store Connect has this same picture as "
                            f"{'/'.join(sorted(set(states.values()) & UNUSABLE))}; look at it there, or change the picture")
            continue
        usable = [i for i, state in states.items() if state not in UNFINISHED]
        placed = connection.all(f"/v1/appStoreVersionLocalizations/{where}/placements"
                                f"?filter[placementType]={picture.placement_type}&include=image&limit=200") if where else []
        add, remove = [], {}
        for group in sorted(specs):
            there = [p for p in placed if p["attributes"].get("placementGroup") == group]
            kept = next((p for p in there if placed_image(p) in usable), None)
            if kept:
                usable = [placed_image(kept)]
            else:
                add.append(group)
            others = [p["id"] for p in there if p is not kept]
            if others:
                remove[group] = others
        steps.append(Step(picture, specs, where, usable[0] if usable else "",
                          [i for i, state in states.items() if state in UNFINISHED], add, remove))
    if problems:
        raise Refused("; ".join(dict.fromkeys(problems)))
    return steps


def placed_image(placement):
    return ((placement.get("relationships", {}).get("image") or {}).get("data") or {}).get("id")


def describe(step):
    picture, does = step.picture, []
    if not step.image:
        does.append(f"upload it to the asset library as `{picture.name}` ({len(picture.data) / 1e6:.1f} MB)")
    for group in step.add:
        does.append(f"{'replace the picture' if step.remove.get(group) else 'place it'} in {group}")
    for group in sorted(set(step.remove) - set(step.add)):
        does.append(f"take the other picture out of {group}")
    return f"{picture.locale} {picture.kind} ({picture.size[0]}×{picture.size[1]}): {'; '.join(does) or 'already in place'}"


def send(operation, data, number):
    """One part to the address Apple gave. It needs no sign-in, so it gets no token and is never printed."""
    part = data[operation["offset"]:operation["offset"] + operation["length"]]
    headers = {h["name"]: h["value"] for h in operation.get("requestHeaders") or []}
    for left in reversed(range(3)):
        try:
            request = urllib.request.Request(operation["url"], data=part, method=operation["method"], headers=headers)
            with urllib.request.urlopen(request, timeout=120):
                return
        except (urllib.error.URLError, TimeoutError) as error:
            if not left:
                code = f"HTTP {error.code}" if isinstance(error, urllib.error.HTTPError) else type(error).__name__
                raise Refused(f"part {number} of the picture was not taken: {code}") from None
            time.sleep(5)


def upload_picture(connection, step, library):
    for image in step.leftovers:
        connection.change("DELETE", f"/v1/appAssetLibraryImages/{image}")
    picture = step.picture
    image = connection.change("POST", "/v1/appAssetLibraryImages", {"data": {
        "type": "appAssetLibraryImages",
        "attributes": {"fileName": picture.name, "fileSize": len(picture.data), "category": CATEGORY,
                       "referenceName": f"{picture.kind} {picture.locale}"},
        "relationships": {"assetLibrary": {"data": {"type": "appAssetLibraries", "id": library}}}}})
    for number, operation in enumerate(image["attributes"]["uploadOperations"], 1):
        send(operation, picture.data, number)
    connection.change("PATCH", f"/v1/appAssetLibraryImages/{image['id']}", {"data": {
        "type": "appAssetLibraryImages", "id": image["id"], "attributes": {"uploaded": True}}})
    return image["id"]


def wait_until_processed(connection, image, step, tries=60, seconds=10):
    where = f"{step.picture.locale} {step.picture.kind}"
    for _ in range(tries):
        attributes = connection.one(f"/v1/appAssetLibraryImages/{image}")["attributes"]
        state = attributes["state"]
        if state in UNFINISHED | UNUSABLE:
            details = "; ".join(f"{d.get('code')}: {d.get('description')}" for d in attributes.get("stateDetails") or [])
            raise Refused(f"{where} is {state} after the upload ({details or 'no reason given'})")
        if state not in PROCESSING:
            break
        time.sleep(seconds)
    else:
        raise Refused(f"{where} is still being processed after {tries * seconds // 60} minutes; run this again later")
    if not any(attributes.get("specId") in step.specs[group] for group in step.specs):
        raise Refused(f"{where}: App Store Connect took it for another kind of picture ({attributes.get('specId')})")


def place(connection, step, image):
    for group in sorted(set(step.add) | set(step.remove)):
        for old in step.remove.get(group, []):
            connection.change("DELETE", f"/v1/appAssetLibraryPlacements/{old}")
        if group in step.add:
            connection.change("POST", "/v1/appAssetLibraryPlacements", {"data": {
                "type": "appAssetLibraryPlacements",
                "attributes": {"placementType": step.picture.placement_type, "placementGroup": group},
                "relationships": {
                    "image": {"data": {"type": "appAssetLibraryImages", "id": image}},
                    "appStoreVersionLocalization": {
                        "data": {"type": "appStoreVersionLocalizations", "id": step.localization}}}}})


def report(name, lines, notice=""):
    print("\n".join(lines))
    if notice:
        print(f"::notice title={name} creative assets not changed::{notice}")
    append("GITHUB_STEP_SUMMARY", f"### {name}: creative assets\n\n" + "\n".join(f"- {line}" for line in lines)
           + (f"\n\n{notice}" if notice else "") + "\n")


def run(app, found, connection):
    record, all_versions = versions(connection, app)
    decision, name = decide(all_versions), app["dir"]
    version_id = next((v["id"] for v in all_versions if decision.version
                       and v["attributes"]["versionString"] == decision.version
                       and v["attributes"]["appVersionState"] == decision.state), "")
    held = f"version {decision.version} is {decision.state}, so Apple does not let its pictures change"
    if version_id and decision.upload:
        lines, blocked = [f"version {decision.version} is {decision.state}: its pictures can change"], ""
    elif version_id:
        lines, blocked = [held], f"{held}. Run this again after the review ends."
    else:
        lines = ["no version is being prepared"]
        blocked = "There is no version to put the pictures on; the next release makes one."
    if not any(v["attributes"]["appVersionState"] in LIVE for v in all_versions):
        lines.append("no version was released yet: Apple reviews the pictures only together with the first app version")
    if blocked and connection.upload:
        report(name, lines, blocked)
        return 0
    library = connection.one(f"/v1/apps/{record}/assetLibrary")["id"]
    steps = plan(connection, found, library, version_id)
    changes = any(not s.image or s.add or s.remove for s in steps)
    if not connection.upload:
        when = "after that, a real run would" if blocked else "a real run would"
        report(name, lines + [f"dry run, nothing was changed; {when}:"] + [f"  {describe(s)}" for s in steps], blocked)
        return 0
    if not changes:
        report(name, lines + ["every picture is already in place; nothing was changed"])
        return 0
    images = [step.image or upload_picture(connection, step, library) for step in steps]
    for step, image in zip(steps, images):
        wait_until_processed(connection, image, step)
    again = decide(versions(connection, app)[1])  # the upload takes minutes; someone may have submitted the version
    if again != decision:
        raise Refused(f"version {again.version or decision.version} is {again.state or 'gone'} now. The pictures are in the "
                      "asset library and were not placed; run this again when a version is being prepared")
    for step, image in zip(steps, images):
        place(connection, step, image)
    for wait in (0, 10, 30):  # a list can lag a few seconds behind a change
        time.sleep(wait)
        left = [s for s in plan(connection, found, library, version_id) if not s.image or s.add or s.remove]
        if not left:
            break
    else:
        raise Refused("read back, these are not in place: " + "; ".join(describe(s) for s in left))
    report(name, lines + [f"  done: {describe(s)}" for s in steps]
           + ["read back: every picture is in place. Nothing was submitted for review"])
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("app", help="a store/apple/apps.json dir with a creative folder")
    parser.add_argument("--upload", action="store_true", help="make the changes (without it: a dry run)")
    args = parser.parse_args(argv)
    title = f"::error title={args.app} creative assets::"
    app = next((a for a in json.loads((STORE / "apps.json").read_text())["apps"] if a["dir"] == args.app), None)
    found, problems = pictures(args.app)
    if app is None or app["platform"] != "ios" or not found:
        problems.append(f"{args.app} has no creative pictures for iPhone and iPad")
    env = {k: os.environ.get(k, "") for k in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")}
    if not all(env.values()):
        problems.append(f"missing secret(s): {', '.join(k for k, value in env.items() if not value)}")
    if problems:
        print("\n".join(title + problem for problem in problems))
        return 1
    try:
        return run(app, found, Connection(env, args.upload))
    except Exception as error:  # red whatever it was; a second run goes on from what is there
        print(f"{title}{'' if isinstance(error, Refused) else type(error).__name__ + ': '}{error}")
        return 1


if __name__ == "__main__":
    sys.exit(main())
