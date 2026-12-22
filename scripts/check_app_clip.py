#!/usr/bin/env python3
"""Fails when a built ViewerIOS.app does not carry its App Clip the way App Store Connect needs it.

    scripts/check_app_clip.py <ViewerIOS.app>             the clip is in AppClips/, with the app's ID, version and brand
    scripts/check_app_clip.py --signed <ViewerIOS.app>    also the entitlements that tie the clip to the app
    scripts/check_app_clip.py --exported <ViewerIOS.app>  also what only Xcode's distribution signing adds to the app

A clip ships only inside its app. Its app ID is the app's ID, a dot and one more part; its version and build number are
the app's; its uncompressed size is within Apple's limit for clips opened from a QR code or an App Clip Code.
https://developer.apple.com/documentation/appclip/creating-an-app-clip-with-xcode
https://developer.apple.com/documentation/appclip/choosing-the-right-functionality-for-your-app-clip
"""
import json
import pathlib
import plistlib
import subprocess
import sys

MAX_BYTES = 15 * 1024 * 1024  # ClipInvocation.maxPayloadBytes
ON_DEMAND = "com.apple.developer.on-demand-install-capable"
PARENTS = "com.apple.developer.parent-application-identifiers"
CLIPS = "com.apple.developer.associated-appclip-app-identifiers"
DOMAINS = "com.apple.developer.associated-domains"


def info(app: pathlib.Path) -> dict:
    return plistlib.loads((app / "Info.plist").read_bytes())


def size(app: pathlib.Path) -> int:
    return sum(p.stat().st_size for p in app.rglob("*") if p.is_file() and not p.is_symlink())


def entitlements(app: pathlib.Path) -> dict:
    out = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(app)], capture_output=True, check=True)
    return plistlib.loads(out.stdout) if out.stdout.strip() else {}


def brand(app: pathlib.Path) -> str | None:
    path = app / "Brand.json"
    return json.loads(path.read_text(encoding="utf-8"))["id"] if path.is_file() else None


def bundle_problems(app: pathlib.Path) -> list[str]:
    clips = sorted((app / "AppClips").glob("*.app"))
    if [c.name for c in clips] != ["ViewerClip.app"]:
        return [f"AppClips has {[c.name for c in clips] or 'nothing'}, expected ViewerClip.app alone"]
    clip, problems = clips[0], []
    parent, child = info(app), info(clip)
    app_id, clip_id = parent["CFBundleIdentifier"], child["CFBundleIdentifier"]
    own = clip_id.removeprefix(app_id + ".")
    if own == clip_id or not own or "." in own:
        problems.append(f"the clip's app ID {clip_id} is not {app_id}. and one more part")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        if parent.get(key) != child.get(key):
            problems.append(f"the clip's {key} is {child.get(key)}, the app's {parent.get(key)}")
    if "NSAppClip" not in child:
        problems.append("the clip's Info.plist has no NSAppClip")
    if brand(app) is None or brand(app) != brand(clip):
        problems.append(f"the clip is brand {brand(clip)}, the app {brand(app)}")
    if size(clip) > MAX_BYTES:
        problems.append(f"the clip is {size(clip)} bytes, over the limit of {MAX_BYTES}")
    return problems


def domains(rights: dict, service: str) -> set[str]:
    return {d for d in rights.get(DOMAINS, []) if d.startswith(service + ":")}


def signing_problems(app_id: str, app: dict, clip_id: str, clip: dict, exported: bool) -> list[str]:
    problems = []
    if clip.get(ON_DEMAND) is not True:
        problems.append(f"the clip has no {ON_DEMAND}")
    parents = clip.get(PARENTS) or []
    prefix = parents[0].removesuffix(app_id) if len(parents) == 1 else ""
    if len(parents) != 1 or not parents[0].endswith("." + app_id) or "." in prefix[:-1]:
        problems.append(f"the clip's {PARENTS} is {parents}, expected the team's prefix and {app_id} alone")
    if not domains(clip, "appclips") or domains(clip, "appclips") != domains(app, "appclips"):
        problems.append(f"the appclips: domains differ: clip {sorted(domains(clip, 'appclips'))}, "
                        f"app {sorted(domains(app, 'appclips'))}")
    if exported and app.get(CLIPS) != [prefix + clip_id]:
        problems.append(f"the app's {CLIPS} is {app.get(CLIPS)}, expected the team's prefix and {clip_id}")
    return problems


def main(args: list[str]) -> int:
    mode = args[0] if args and args[0] in ("--signed", "--exported") else None
    paths = args[1:] if mode else args
    if len(paths) != 1 or paths[0].startswith("-"):
        print(__doc__, file=sys.stderr)
        return 2
    app = pathlib.Path(paths[0])
    problems = bundle_problems(app)
    clip = app / "AppClips/ViewerClip.app"
    if mode and clip.is_dir():
        problems += signing_problems(info(app)["CFBundleIdentifier"], entitlements(app), info(clip)["CFBundleIdentifier"],
                                     entitlements(clip), mode == "--exported")
    for problem in problems:
        print(f"::error title=App Clip::{app.name}: {problem}")
    if not problems:
        i = info(clip)
        print(f"{app.name}/AppClips/ViewerClip.app: {i['CFBundleIdentifier']}, version {i['CFBundleShortVersionString']} "
              f"({i['CFBundleVersion']}), {size(clip)} of {MAX_BYTES} bytes" + (", signed for its app" if mode else ""))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
