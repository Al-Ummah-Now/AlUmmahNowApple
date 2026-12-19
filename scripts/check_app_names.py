#!/usr/bin/env python3
"""Fails when a built app's name is not the app's own name.

The Mac menu bar's app menu, the About and Quit items, and window fallbacks use CFBundleName. It must be the name the
person knows (CFBundleDisplayName, "Ummah Now QA"), never the target name ("ViewerMac"), in Info.plist and in every
language's InfoPlist.strings.

    scripts/check_app_names.py <Products>    every .app one level down (DerivedData/Build/Products, or a test plan's folder)
"""
import pathlib
import plistlib
import subprocess
import sys


def strings(path: pathlib.Path) -> dict:
    # InfoPlist.strings is a text or binary plist; plutil reads both
    out = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", str(path)], check=True, capture_output=True).stdout
    return plistlib.loads(out)


def check(app: pathlib.Path) -> list[str]:
    contents = app / "Contents"
    root = contents if contents.is_dir() else app  # iOS and tvOS bundles are flat
    info = plistlib.loads((root / "Info.plist").read_bytes())
    problems = []
    target = info.get("CFBundleExecutable")
    name, display = info.get("CFBundleName"), info.get("CFBundleDisplayName")
    if not display:
        problems.append(f"{app.name}: no CFBundleDisplayName")
    elif name != display:
        problems.append(f"{app.name}: CFBundleName {name!r} is not the app's name {display!r}")
    if name == target and target != display:
        problems.append(f"{app.name}: CFBundleName is the target name {target!r}")
    resources = root / "Resources" if (root / "Resources").is_dir() else root
    for table in sorted(resources.glob("*.lproj/InfoPlist.strings")):
        localized = strings(table)
        if "CFBundleDisplayName" in localized and localized.get("CFBundleName") != localized["CFBundleDisplayName"]:
            problems.append(
                f"{app.name} {table.parent.name}: CFBundleName {localized.get('CFBundleName')!r} "
                f"is not {localized['CFBundleDisplayName']!r}")
    return problems


def main() -> int:
    if len(sys.argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    products = pathlib.Path(sys.argv[1])
    apps = [a for a in sorted(products.glob("*/*.app")) if not a.name.endswith("-Runner.app")]
    if not apps:
        print(f"check_app_names: no apps under {products}", file=sys.stderr)
        return 1
    problems = [p for app in apps for p in check(app)]
    for p in problems:
        print(f"error: {p}", file=sys.stderr)
    if not problems:
        print("check_app_names: " + ", ".join(a.name for a in apps) + ": each named as the app")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
