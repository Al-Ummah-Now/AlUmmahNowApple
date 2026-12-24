#!/usr/bin/env python3
"""Checks the widget extension inside a built Studio or Admin app, or takes it out.

    scripts/check_widgets.py <.app>            the extension is in PlugIns/, with the app's ID, version, brand
    scripts/check_widgets.py --signed <.app>   also the App Group both need, in both signatures
    scripts/check_widgets.py --remove <.app>   takes the extension out of an archived app, which then has to be signed
                                               again (adhoc_sign_archive.py --without-app-groups)
    scripts/check_widgets.py --absent <.app>   nothing of the widgets is left, so the app hides its widgets page

The widgets show what the app wrote into a folder both share. That folder is an App Group: `group.` and the app's ID on
iPhone and iPad (registered on Apple's developer site), the team's ID and the app's ID on the Mac (needs no registration).
https://developer.apple.com/documentation/xcode/configuring-app-groups
"""
import json
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys

NAMES = {
    "StudioIOS.app": "StudioWidgets.appex", "StudioMac.app": "StudioMacWidgets.appex",
    "AdminIOS.app": "AdminWidgets.appex", "AdminMac.app": "AdminMacWidgets.appex",
}
POINT = "com.apple.widgetkit-extension"
GROUPS = "com.apple.security.application-groups"
SANDBOX = "com.apple.security.app-sandbox"
KEY = "AUNWidgetsGroup"


def contents(bundle: pathlib.Path) -> pathlib.Path:
    """Where a bundle keeps its files: Contents/ on the Mac, the bundle itself on iOS."""
    return bundle / "Contents" if (bundle / "Contents").is_dir() else bundle


def info(bundle: pathlib.Path) -> dict:
    return plistlib.loads((contents(bundle) / "Info.plist").read_bytes())


def brand(bundle: pathlib.Path) -> str | None:
    folder = contents(bundle)
    path = next((p for p in (folder / "Resources/Brand.json", folder / "Brand.json") if p.is_file()), None)
    return json.loads(path.read_text(encoding="utf-8"))["id"] if path else None


def entitlements(bundle: pathlib.Path) -> dict:
    out = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", str(bundle)], capture_output=True, check=True)
    return plistlib.loads(out.stdout) if out.stdout.strip() else {}


def extension(app: pathlib.Path) -> pathlib.Path:
    # An exported app keeps its file name, whatever name people see.
    return contents(app) / "PlugIns" / NAMES[app.name]


def is_mac(app: pathlib.Path) -> bool:
    return contents(app) != app


def bundle_problems(app: pathlib.Path) -> list[str]:
    found = sorted(p.name for p in (contents(app) / "PlugIns").glob("*.appex"))
    if found != [NAMES[app.name]]:
        return [f"PlugIns has {found or 'nothing'}, expected {NAMES[app.name]} alone"]
    parent, child, problems = info(app), info(extension(app)), []
    app_id, own_id = parent["CFBundleIdentifier"], child["CFBundleIdentifier"]
    own = own_id.removeprefix(app_id + ".")
    if own == own_id or not own or "." in own:
        problems.append(f"the extension's app ID {own_id} is not {app_id}. and one more part")
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        if parent.get(key) != child.get(key):
            problems.append(f"the extension's {key} is {child.get(key)}, the app's {parent.get(key)}")
    if child.get("NSExtension", {}).get("NSExtensionPointIdentifier") != POINT:
        problems.append(f"the extension is not a {POINT}")
    if brand(app) is None or brand(app) != brand(extension(app)):
        problems.append(f"the extension is brand {brand(extension(app))}, the app {brand(app)}")
    group = parent.get(KEY)
    form = rf"[A-Z0-9]{{10}}\.{re.escape(app_id)}" if is_mac(app) else rf"group\.{re.escape(app_id)}"
    if not re.fullmatch(form, group or ""):
        problems.append(f"the app's {KEY} is {group!r}")
    if child.get(KEY) != group:
        problems.append(f"the extension's {KEY} is {child.get(KEY)!r}, the app's {group!r}")
    return problems


def signing_problems(group: str, app: dict, own: dict, mac: bool) -> list[str]:
    problems = []
    for name, rights in (("app", app), ("extension", own)):
        if group not in (rights.get(GROUPS) or []):
            problems.append(f"the {name} is signed without the App Group {group}")
        if mac and rights.get(SANDBOX) is not True:
            problems.append(f"the {name} is signed without the sandbox")
    return problems


def leftovers(app: pathlib.Path, rights: dict) -> list[str]:
    problems = [f"PlugIns still has {p.name}" for p in (contents(app) / "PlugIns").glob("*.appex")]
    if KEY in info(app):
        problems.append(f"the app still has {KEY}")
    if GROUPS in rights:
        problems.append(f"the app is still signed with {GROUPS}")
    return problems


def remove(app: pathlib.Path) -> None:
    if extension(app).is_dir():
        shutil.rmtree(extension(app))
    folder = contents(app) / "PlugIns"
    if folder.is_dir() and not any(folder.iterdir()):
        folder.rmdir()
    path = contents(app) / "Info.plist"
    values = plistlib.loads(path.read_bytes())
    values.pop(KEY, None)
    path.write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))


def main(args: list[str]) -> int:
    mode = args[0] if args and args[0] in ("--signed", "--remove", "--absent") else None
    paths = args[1:] if mode else args
    if len(paths) != 1 or pathlib.Path(paths[0]).name not in NAMES:
        print(__doc__, file=sys.stderr)
        return 2
    app = pathlib.Path(paths[0])
    if mode == "--remove":
        remove(app)
        print(f"{app.name}: {NAMES[app.name]} taken out")
        return 0
    if mode == "--absent":
        problems = leftovers(app, entitlements(app))
    else:
        problems = bundle_problems(app)
        if mode == "--signed" and not problems:
            problems = signing_problems(info(app)[KEY], entitlements(app), entitlements(extension(app)), is_mac(app))
    for problem in problems:
        print(f"::error title=Widgets::{app.name}: {problem}")
    if not problems:
        print(f"{app.name}: " + ("no widgets" if mode == "--absent" else
                                 f"{NAMES[app.name]} {info(extension(app))['CFBundleIdentifier']}"
                                 + (", signed with the app's group" if mode else "")))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
