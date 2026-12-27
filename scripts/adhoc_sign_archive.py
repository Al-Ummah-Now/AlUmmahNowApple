#!/usr/bin/env python3
"""Ad hoc sign an unsigned .xcarchive with each target's own entitlements, for export with distribution signing.

    python3 scripts/adhoc_sign_archive.py <archive> <xcodebuild args...>
    python3 scripts/adhoc_sign_archive.py --without-app-groups <archive> <xcodebuild args...>
    python3 scripts/adhoc_sign_archive.py --without-push <archive> <xcodebuild args...>
    python3 scripts/adhoc_sign_archive.py --check <archive> <exported .app>

--without-app-groups signs everything without its App Group: Studio without its widgets (scripts/release.sh).

--without-push signs everything without Push Notifications: the Mac viewer while Apple has not turned them on for its
app ID (scripts/release-export.sh).

--check (the release dry run) fails unless every bundle of the exported app kept the entitlement keys of its archived
counterpart and is signed with a distribution identity, not a development one.

The <xcodebuild args> are those the archive was built with (-workspace, -scheme, -configuration, -destination,
build-setting overrides); they are passed to `xcodebuild -showBuildSettings -json` to find every target's
CODE_SIGN_ENTITLEMENTS, expanded the way Xcode expands it.

Why: Xcode's automatic signing archives with a development identity, and with an App Store Connect API key on a fresh
runner that means a new "Apple Development: Created via API" certificate every job until the team hits its
certificate limit. So the release scripts archive with CODE_SIGNING_ALLOWED=NO and let -exportArchive do all the
signing (cloud-managed Apple Distribution). But the export takes each bundle's
entitlements from the archived signature, and an unsigned bundle has none: universal links, passkeys and push would be
dropped. Xcode refuses to ad hoc sign an iOS app ("requires a provisioning profile"), so this signs the archived
bundles itself, innermost first, with the processed entitlements and the hardened runtime where the target asks for it.

An App Clip or app extension inside the app is a target of its own, which the app's scheme does not list, so its settings
come from the scheme with its name. What Xcode adds while it signs is added here: $(AppIdentifierPrefix), and the App
Clip's com.apple.developer.on-demand-install-capable.
"""

import json
import os
import plistlib
import re
import subprocess
import sys

VARIABLE = re.compile(r"\$[({]([A-Za-z_][A-Za-z0-9_]*)(?::[^)}]*)?[)}]")
APP_CLIP = "com.apple.product-type.application.on-demand-install-capable"
ON_DEMAND = "com.apple.developer.on-demand-install-capable"
APP_GROUPS = "com.apple.security.application-groups"
# What each option leaves out. Push Notifications has one name on the Mac and one everywhere else.
WITHOUT = {"--without-app-groups": (APP_GROUPS,),
           "--without-push": ("com.apple.developer.aps-environment", "aps-environment")}
CODE_SUFFIXES = (".app", ".appex", ".framework", ".xpc", ".dylib")


def expand(value, settings, strict=True, depth=0):
    """Expand $(VAR) / ${VAR} from build settings. Xcode reads an undefined setting as empty; strict (entitlement
    values, where an empty host would make a broken "applinks:") makes it an error instead."""
    if depth > 10:
        raise ValueError(f"build settings refer to each other without end: {value}")

    def replace(match):
        name = match.group(1)
        if name not in settings:
            if strict:
                raise KeyError(f"build setting {name} is not defined (in {value!r})")
            return ""
        return expand(settings[name], settings, strict, depth + 1)

    return VARIABLE.sub(replace, value)


def expand_plist(node, settings):
    if isinstance(node, str):
        return expand(node, settings)
    if isinstance(node, list):
        return [expand_plist(v, settings) for v in node]
    if isinstance(node, dict):
        return {k: expand_plist(v, settings) for k, v in node.items()}
    return node


def bundles_innermost_first(app):
    """Every signable bundle or dylib inside app (app last), deepest paths first."""
    found = []
    for root, dirs, files in os.walk(app):
        for name in dirs + files:
            if name.endswith(CODE_SUFFIXES):
                path = os.path.join(root, name)
                if not os.path.islink(path):
                    found.append(path)
    found.sort(key=lambda p: p.count(os.sep), reverse=True)
    return found + [app]


def targets(build_settings):
    """FULL_PRODUCT_NAME → (entitlements path or None, hardened runtime, settings) for each target that signs."""
    out = {}
    for entry in build_settings:
        s = entry.get("buildSettings", {})
        name = s.get("FULL_PRODUCT_NAME")
        if not name or not name.endswith((".app", ".appex", ".xpc")):
            continue
        ent = s.get("CODE_SIGN_ENTITLEMENTS", "").strip()
        path = os.path.join(s["SRCROOT"], expand(ent, s, strict=False)) if ent else None
        out[name] = (path, s.get("ENABLE_HARDENED_RUNTIME") == "YES", s)
    return out


def embedded_products(app):
    """Names of the App Clips and app extensions directly inside app: built by targets the app's scheme does not list."""
    return sorted(name for folder, suffix in (("AppClips", ".app"), ("PlugIns", ".appex"), ("Contents/PlugIns", ".appex"))
                  if os.path.isdir(os.path.join(app, folder))
                  for name in os.listdir(os.path.join(app, folder)) if name.endswith(suffix))


def with_scheme(args, scheme):
    """The same xcodebuild arguments for another scheme."""
    at = args.index("-scheme") + 1
    return [*args[:at], scheme, *args[at + 1:]]


def processed_entitlements(plist, settings):
    """The entitlements Xcode would sign the target with, before the export adds the profile's."""
    settings = dict(settings)
    if settings.get("DEVELOPMENT_TEAM"):
        settings.setdefault("AppIdentifierPrefix", settings["DEVELOPMENT_TEAM"] + ".")
    expanded = expand_plist(plist, settings)
    if settings.get("PRODUCT_TYPE") == APP_CLIP:
        expanded[ON_DEMAND] = True
    return expanded


def read_targets(xcodebuild_args):
    raw = subprocess.run(["xcodebuild", "-showBuildSettings", "-json", *xcodebuild_args],
                         capture_output=True, text=True, check=True).stdout
    return targets(json.loads(raw))


def entitlement_keys(path):
    xml = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", path],
                         capture_output=True, check=True).stdout
    return set(plistlib.loads(xml)) if xml.strip() else set()


def authority(path):
    info = subprocess.run(["codesign", "-dvv", path], capture_output=True, text=True).stderr
    first = next((l for l in info.splitlines() if l.startswith("Authority=")), "Authority=(ad hoc or none)")
    return first.split("=", 1)[1].split(":")[0]  # the certificate kind only, never the team name


def check(archive, exported):
    archived_app = next(os.path.join(archive, "Products", "Applications", n)
                        for n in os.listdir(os.path.join(archive, "Products", "Applications")) if n.endswith(".app"))
    ok = True
    for path in bundles_innermost_first(archived_app):
        if not path.endswith((".app", ".appex", ".xpc")):
            continue
        target = os.path.normpath(os.path.join(exported, os.path.relpath(path, archived_app)))
        rel = os.path.relpath(path, os.path.dirname(archived_app))
        if not os.path.isdir(target):
            print(f"::error::{rel} is missing from the exported app")
            ok = False
            continue
        lost = entitlement_keys(path) - entitlement_keys(target) - {"get-task-allow", "com.apple.security.get-task-allow"}
        kind = authority(target)
        print(f"{rel}: signed by {kind}; entitlements {', '.join(sorted(entitlement_keys(target))) or '(none)'}")
        if lost:
            print(f"::error::{rel} lost entitlements at export: {', '.join(sorted(lost))}")
            ok = False
        if "Development" in kind or not kind.startswith(("Apple Distribution", "TestFlight",
                                                          "3rd Party Mac Developer", "Apple Mac OS Application")):
            print(f"::error::{rel} is signed by {kind}, not a distribution certificate")
            ok = False
    return 0 if ok else 1


def main(argv):
    if argv[:1] == ["--check"] and len(argv) == 3:
        return check(argv[1], argv[2])
    left_out = ()
    if argv[:1] and argv[0] in WITHOUT:
        left_out, argv = WITHOUT[argv[0]], argv[1:]
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 2
    archive, xcodebuild_args = argv[0], argv[1:]
    by_product = read_targets(xcodebuild_args)
    apps_dir = os.path.join(archive, "Products", "Applications")
    apps = [os.path.join(apps_dir, n) for n in os.listdir(apps_dir) if n.endswith(".app")]
    if len(apps) != 1:
        raise SystemExit(f"expected one app in {apps_dir}, found {apps}")
    for name in embedded_products(apps[0]):
        if name not in by_product:
            by_product.update(read_targets(with_scheme(xcodebuild_args, os.path.splitext(name)[0])))
        if name not in by_product:
            raise SystemExit(f"no build settings for {name}, so its entitlements would be lost")
    work = os.path.join(archive, "..", os.path.basename(archive) + ".entitlements")
    os.makedirs(work, exist_ok=True)
    for path in bundles_innermost_first(apps[0]):
        name = os.path.basename(path)
        command = ["codesign", "--force", "--sign", "-", "--timestamp=none", "--generate-entitlement-der"]
        entitlements, runtime, settings = by_product.get(name, (None, False, {}))
        if runtime:
            command += ["--options", "runtime"]
        if entitlements:
            with open(entitlements, "rb") as f:
                expanded = processed_entitlements(plistlib.load(f), settings)
            for key in left_out:
                expanded.pop(key, None)
            out = os.path.join(work, name + ".plist")
            with open(out, "wb") as f:
                plistlib.dump(expanded, f)
            command += ["--entitlements", out]
            print(f"{os.path.relpath(path, archive)}: ad hoc, entitlements {', '.join(sorted(expanded)) or '(none)'}"
                  + (", hardened runtime" if runtime else ""))
        subprocess.run(command + [path], check=True, stdout=subprocess.DEVNULL)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
