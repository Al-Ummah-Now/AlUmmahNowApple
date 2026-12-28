#!/usr/bin/env python3
"""The brands of the Apple apps (wiki AUN-TENANTS 3.5). One Viewer and Studio build per brand, one Admin app for all.

brands/brands.json is the platform's list, a checked copy of packages/tenancy/brands.json at the commit in brands.lock.
brands/<id>/apple.json holds what only these apps need (home-screen names, OAuth clients, theme). A brand that is not on
the platform's list, as the made-up test brand, brings its own brands/<id>/brands.json.

    scripts/brands.py sync [--check]       copy brands.json from the pinned commit, or fail when the copy differs
    scripts/brands.py generate [--check]   write each brand's xcconfig and Brand.json, or fail when one is out of date
    scripts/brands.py check                fail on a brand's name, domain or app ID written outside brands/
    scripts/brands.py check-app <brand> <Products>   fail when a built app is not that brand's, or names another brand
    scripts/brands.py shell [brand]        the brand's names for the release scripts, as shell assignments
"""
from __future__ import annotations

import json
import pathlib
import plistlib
import re
import shlex
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
BRANDS = ROOT / "brands"
PLATFORM = ["brands.json", "brands.schema.json"]
DEBUG_BRAND = ROOT / "Packages/AUNBrand/Sources/AUNBrand/Generated/DebugBrand.swift"
THEMES = ROOT / "Packages/AUNDesign/Sources/AUNDesign/Generated/FanousThemes.swift"
APPLE_APPS = ["viewer", "viewerClip", "viewerTv", "viewerMac", "studio", "studioMac"]
CLIENTS = ["viewer", "viewerMac", "studio", "studioMac", "admin", "adminMac"]
BUILD_HOSTS = ["web", "api", "adminApi", "auth", "shortLinks", "realtime"]
# The hosts the apps use; the rest of the list (cms, www, ...) stays out of them.
APP_HOSTS = ["web", "api", "adminApi", "auth", "shortLinks", "realtime"]
CONFIGS = {"QA": "qa", "Prod": "production"}
NAME = re.compile(r'^[^"\\\n$/]+$')  # goes through xcconfig, .strings and sed
UUID = re.compile(r"^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$")


class BrandError(Exception):
    pass


def brand_ids() -> list[str]:
    return sorted(p.parent.name for p in BRANDS.glob("*/apple.json"))


def platform() -> dict:
    return json.loads((BRANDS / "brands.json").read_text(encoding="utf-8"))


def load(brand_id: str) -> tuple[dict, dict, dict]:
    """The list the brand is on, its entry there, and its apple.json; checked."""
    own = BRANDS / brand_id / "brands.json"
    listing = json.loads(own.read_text(encoding="utf-8")) if own.is_file() else platform()
    apple_path = BRANDS / brand_id / "apple.json"
    if not apple_path.is_file():
        raise BrandError(f"no brand '{brand_id}': brands/{brand_id}/apple.json is missing")
    entry = next((b for b in listing["brands"] if b["id"] == brand_id), None)
    if entry is None:
        raise BrandError(f"{brand_id}: not in brands.json")
    if own.is_file() and any(b["id"] == brand_id for b in platform()["brands"]):
        raise BrandError(f"{brand_id}: on the platform's list, so brands/{brand_id}/brands.json must go")
    apple = json.loads(apple_path.read_text(encoding="utf-8"))
    problems = []
    if listing["version"] != 1:
        problems.append(f"brands.json version {listing['version']} is unknown here")
    for key in APPLE_APPS:
        if not entry["apps"].get("apple", {}).get(key):
            problems.append(f"no Apple app ID for {key}")
    for key in ("viewer", "studio"):
        if not entry["apps"].get("urlSchemes", {}).get(key):
            problems.append(f"no URL scheme for {key}")
    for env in CONFIGS.values():
        hosts = entry["environments"][env]["hosts"]
        problems += [f"no {env} host for {h}" for h in BUILD_HOSTS if not hosts.get(h)]
        if not hosts.get("auth", "auth.").startswith("auth."):
            problems.append(f"the {env} sign-in host must start with auth. (the passkey domain is the rest)")
        problems += [f"no valid {env} OAuth client for {c}" for c in CLIENTS
                     if not UUID.match(apple["clients"].get(env, {}).get(c, ""))]
        problems += [f"no {env} {k} link" for k in ("help", "contact", "guidelines", "privacy", "terms")
                     if not entry["environments"][env]["links"].get(k)]
    for app, names in apple["homeScreenName"].items():
        problems += [f"home-screen name {names[x]!r} ({app}) has a character builds can't carry" for x in ("en", "ar")
                     if not NAME.match(names[x])]
    problems += [f"name {entry['name'][x]!r} has a character builds can't carry" for x in ("en", "ar")
                 if not NAME.match(entry["name"][x])]
    if apple["arabicGender"] not in ("feminine", "masculine"):
        problems.append("arabicGender is feminine or masculine")
    themes = re.findall(r"^    case (\w+)$", THEMES.read_text(encoding="utf-8").split("enum FanousThemeID", 1)[1], re.M)
    if apple["theme"] not in themes:
        problems.append(f"theme {apple['theme']!r} is not one of {themes}")
    if not re.match(r"^#[0-9A-F]{6}$", apple["clipAccent"]):
        problems.append("clipAccent is #RRGGBB")
    if problems:
        raise BrandError("\n".join(f"{brand_id}: {p}" for p in problems))
    return listing, entry, apple


def zones(entry: dict) -> list[str]:
    """The brand's own domains: the site's, and the short links'."""
    hosts = entry["environments"]["production"]["hosts"]
    return list(dict.fromkeys([hosts["auth"].removeprefix("auth."), hosts["shortLinks"]]))


def app_brand(brand_id: str) -> dict:
    """What an app knows about its brand at run time: Brand.json in the bundle, AppBrand in Swift."""
    _, entry, apple = load(brand_id)
    return {
        "id": brand_id,
        "name": entry["name"],
        "arabicGender": apple["arabicGender"],
        "token": apple["token"],
        "identifierPrefix": apple["identifierPrefix"],
        "supportEmail": entry["supportEmail"],
        "theme": apple["theme"],
        "clipAccent": apple["clipAccent"],
        "downloadPage": apple["downloadPage"],
        "apps": {k: entry["apps"]["apple"][k] for k in APPLE_APPS},
        "urlSchemes": entry["apps"]["urlSchemes"],
        "zones": zones(entry),
        "environments": {
            env: {"hosts": {h: value["hosts"][h] for h in APP_HOSTS if value["hosts"].get(h)},
                  "linkDomains": value["linkDomains"], "links": value["links"]}
            for env, value in entry["environments"].items()
        },
    }


def clip_app_id(listing: dict, entry: dict, qa: bool) -> str:
    """The App Clip's app ID. Apple wants the viewer's app ID as its prefix, so QA's suffix goes before the clip's part:
    net.example.viewer.qa.clip belongs to net.example.viewer.qa, net.example.viewer.clip.qa to no app."""
    viewer, clip = entry["apps"]["apple"]["viewer"], entry["apps"]["apple"]["viewerClip"]
    own = clip.removeprefix(viewer + ".")
    if own == clip or not own:
        raise BrandError(f"{entry['id']}: the App Clip's app ID {clip} must start with the viewer's, {viewer}.")
    return f"{viewer}{listing['qaAppIdSuffix'] if qa else ''}.{own}"


def widgets_app_id(listing: dict, app_id: str, qa: bool) -> str:
    """The app ID of a Studio app's widget extension. As for the App Clip, Apple wants the app's own ID as its prefix, so
    QA's suffix goes before the extension's part: net.example.studio.qa.widgets."""
    return f"{app_id}{listing['qaAppIdSuffix'] if qa else ''}.widgets"


def xcconfig(brand_id: str, config: str) -> str:
    listing, entry, apple = load(brand_id)
    env = CONFIGS[config]
    hosts, clients, ids = entry["environments"][env]["hosts"], apple["clients"][env], entry["apps"]["apple"]
    url = "https:$(SLASH)$(SLASH)"  # xcconfig reads // as a comment
    home = apple["homeScreenName"]
    values = [
        ("AUN_BRAND", brand_id),
        ("AUN_BRAND_NAME", entry["name"]["en"]), ("AUN_BRAND_NAME_AR", entry["name"]["ar"]),
        ("AUN_VIEWER_NAME", home["viewer"]["en"]), ("AUN_VIEWER_NAME_AR", home["viewer"]["ar"]),
        ("AUN_STUDIO_NAME", home["studio"]["en"]), ("AUN_STUDIO_NAME_AR", home["studio"]["ar"]),
        ("AUN_VIEWER_BUNDLE_ID", ids["viewer"]), ("AUN_VIEWER_CLIP_BUNDLE_ID", clip_app_id(listing, entry, config == "QA")),
        ("AUN_VIEWER_TV_BUNDLE_ID", ids["viewerTv"]), ("AUN_VIEWER_MAC_BUNDLE_ID", ids["viewerMac"]),
        ("AUN_STUDIO_BUNDLE_ID", ids["studio"]), ("AUN_STUDIO_MAC_BUNDLE_ID", ids["studioMac"]),
        ("AUN_STUDIO_WIDGETS_BUNDLE_ID", widgets_app_id(listing, ids["studio"], config == "QA")),
        ("AUN_STUDIO_MAC_WIDGETS_BUNDLE_ID", widgets_app_id(listing, ids["studioMac"], config == "QA")),
        ("AUN_API_BASE_URL", url + hosts["api"]), ("AUN_ADMIN_API_BASE_URL", url + hosts["adminApi"]),
        ("AUN_AUTH_ISSUER", url + hosts["auth"]),
        ("AUN_VIEWER_CLIENT_ID_IOS", clients["viewer"]), ("AUN_VIEWER_CLIENT_ID_MAC", clients["viewerMac"]),
        ("AUN_STUDIO_CLIENT_ID_IOS", clients["studio"]), ("AUN_STUDIO_CLIENT_ID_MAC", clients["studioMac"]),
        ("AUN_ADMIN_CLIENT_ID_IOS", clients["admin"]), ("AUN_ADMIN_CLIENT_ID_MAC", clients["adminMac"]),
        ("AUN_LINK_HOST", hosts["web"]), ("AUN_SHORT_LINK_HOST", hosts["shortLinks"]),
        ("AUN_PASSKEY_RP_DOMAIN", hosts["auth"].removeprefix("auth.")),
    ]
    return (f"// Generated by scripts/brands.py from brands.json and brands/{brand_id}/apple.json. Do not edit.\n"
            f'#include "../../Configs/{config}.xcconfig"\n' + "".join(f"{k} = {v}\n" for k, v in values))


def dump(value) -> str:
    return json.dumps(value, ensure_ascii=False, indent=2) + "\n"


def admin_brands() -> list[dict]:
    """Every brand on the platform's list, with the Admin app's sign-in clients for it."""
    out = []
    for entry in platform()["brands"]:
        _, _, apple = load(entry["id"])
        out.append({"brand": app_brand(entry["id"]), "clients": {
            env: {"ios": c["admin"], "mac": c["adminMac"]} for env, c in apple["clients"].items()}})
    return out


def outputs() -> dict[pathlib.Path, str]:
    missing = [b["id"] for b in platform()["brands"] if b["id"] not in brand_ids()]
    if missing:
        raise BrandError(f"brands.json has {missing} and there is no brands/<id>/apple.json for it")
    files = {}
    for brand_id in brand_ids():
        files[BRANDS / brand_id / "Brand.json"] = dump(app_brand(brand_id))
        for config in CONFIGS:
            files[BRANDS / brand_id / f"{config}.xcconfig"] = xcconfig(brand_id, config)
    files[BRANDS / "AdminBrands.json"] = dump(admin_brands())
    files[DEBUG_BRAND] = (
        "// Generated by scripts/brands.py. Do not edit.\n// swift-format-ignore-file\n\n#if DEBUG\n"
        "    /// The brand of package tests and previews, which have no app bundle to read Brand.json from. Never in a\n"
        "    /// release build.\n"
        '    let debugBrandJSON = #"""\n' + "".join(f"        {line}\n" for line in dump(app_brand("default")).splitlines())
        + '        """#\n#endif\n')
    return files


def generate(check: bool) -> int:
    stale = [p for p, text in outputs().items() if not p.is_file() or p.read_text(encoding="utf-8") != text]
    if check:
        for path in stale:
            print(f"::error::{path.relative_to(ROOT)} is out of date. Run scripts/brands.py generate.")
        return 1 if stale else 0
    for path in stale:
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(outputs()[path], encoding="utf-8")
        print(f"wrote {path.relative_to(ROOT)}")
    return 0


def sync(check: bool) -> int:
    repo, sha = (ROOT / "brands.lock").read_text().split()
    with tempfile.TemporaryDirectory() as work:
        git = ["git", "-c", "advice.detachedHead=false"]
        subprocess.run([*git, "clone", "-q", "--filter=blob:none", "--no-checkout", f"https://github.com/{repo}.git",
                        f"{work}/src"], check=True)
        # The pinned commit may be on a branch of an open pull request.
        subprocess.run([*git, "-C", f"{work}/src", "fetch", "-q", "--filter=blob:none", "origin", sha], check=True)
        for name in PLATFORM:
            text = subprocess.run([*git, "-C", f"{work}/src", "show", f"{sha}:packages/tenancy/{name}"], check=True,
                                  capture_output=True).stdout
            target = BRANDS / name
            if not check:
                target.write_bytes(text)
            elif target.read_bytes() != text:
                print(f"::error::brands/{name} is not {repo}@{sha}. Run scripts/brands.py sync.")
                return 1
    print(f"brands.json {'matches' if check else 'copied from'} {repo}@{sha}")
    return 0


# Where a brand's own values may be written: the brand files themselves, documents, tests (they prove Al Ummah Now's own
# values), art and the store listing of each brand.
SCANNED = ["Packages/*/Sources/*", "Packages/*/Package.swift", "Apps/*", "Configs/*", "project.yml", "scripts/*"]
# Each line below is a place that keeps a brand's value on purpose: (file, text on the line).
ALLOWED = [
    # The Admin app serves every brand under the platform's own app IDs and scheme.
    ("project.yml", "net.alummahnow.admin"), ("project.yml", "alummahnow-admin"),
    ("project.yml", "Unlock Al Ummah Now Admin with Face ID."), ("Apps/AdminIOS/Info.plist", "net.alummahnow.admin"),
    ("Apps/AdminIOS/Info.plist", "alummahnow-admin"), ("Apps/AdminMac/Info.plist", "net.alummahnow.admin"),
    ("Apps/AdminMac/Info.plist", "alummahnow-admin"),
    ("Apps/AdminIOS/Info.plist", "Unlock Al Ummah Now Admin with Face ID."),
    ("Packages/AUNCoreBridge/Sources/AUNCoreBridge/Admin/AdminBrands.swift", "public static let"),
    ("project.yml", "bundleIdPrefix: net.alummahnow"),  # XcodeGen's default for the UI test bundles
    # Live QA signs in to Al Ummah Now's QA site.
    ("scripts/ci.sh", "for app in net.alummahnow.studio.qa net.alummahnow.viewer.qa"),
    ("scripts/scan-live-qa.py", "com\\.apple\\.SafariViewService"),
]
# The platform's own repositories and this project's name are no brand's.
PLATFORM_NAMES = re.compile(r"Al-Ummah-Now/\w+|AlUmmahNow(Core|Apple)\b|AlUmmahNow\.xc(workspace|odeproj)|^name: AlUmmahNow$")
NOT_SCANNED = re.compile(
    r"(/Generated/|^scripts/(test[_-]|brands\.py|make-app-icons\.swift|cleanup_live_qa\.py)"
    r"|\.(png|jpg|mp4|ttf|otf|sig|svg|xcprivacy)$)")


def brand_words(ids: list[str] | None = None) -> re.Pattern:
    """Every name, domain, app ID and scheme of the brands (all of them by default), longest first."""
    words = set()
    for brand_id in ids if ids is not None else brand_ids():
        brand = app_brand(brand_id)
        _, _, apple = load(brand_id)
        words |= {brand["name"]["en"], brand["name"]["ar"], apple["homeScreenName"]["viewer"]["en"],
                  brand["identifierPrefix"], *brand["zones"], *brand["urlSchemes"].values()}
        words.add(f'"{brand["token"]}')
    return re.compile("|".join(re.escape(w) for w in sorted(words, key=len, reverse=True)), re.IGNORECASE)


def without_comments(path: str, text: str) -> list[str]:
    if path.endswith(".swift"):
        return [re.sub(r"(^|\s)//.*$", "", line) for line in text.splitlines()]
    if path.endswith((".py", ".sh", ".yml", ".xcconfig")):
        return [re.sub(r"(^|\s)(#(?!include)|//).*$", "", line) for line in text.splitlines()]
    return text.splitlines()


def scan(path: str, text: str, words: re.Pattern) -> list[str]:
    problems = []
    for number, line in enumerate(without_comments(path, text), 1):
        found = words.search(PLATFORM_NAMES.sub("", line))
        if found and not any(path == p and t in line for p, t in ALLOWED):
            problems.append(f"{path}:{number}: {found[0]!r} belongs in brands/ (use AppBrand, {{brand}} or an "
                            f"AUN_ build setting): {line.strip()[:120]}")
        # «لـ», «بـ», «كـ», «و» and «ف» join the next word and «ل» drops the alef of «ال», so no name fits after them.
        if path.endswith(".strings") and re.search(r"[\u0621-\u064Aـ]\{brand\}|\{brand\}[\u0621-\u064A]", line):
            problems.append(f"{path}:{number}: a letter is joined to {{brand}}; write a whole word before it («في {{brand}}»)")
    return problems


def check_sources() -> int:
    words = brand_words()
    files = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "--", *SCANNED], cwd=ROOT, check=True,
                           capture_output=True, text=True).stdout.splitlines()
    problems = []
    for name in files:
        path = ROOT / name
        if NOT_SCANNED.search(name) or not path.is_file():
            continue
        try:
            problems += scan(name, path.read_text(encoding="utf-8"), words)
        except UnicodeDecodeError:
            continue
    for problem in problems:
        print(f"::error::{problem}")
    if not problems:
        print(f"no brand's name, domain or app ID is written outside brands/ ({len(files)} files)")
    return 1 if problems else 0


TARGET_APPS = {"ViewerIOS": "viewer", "ViewerClip": "viewerClip", "ViewerTV": "viewerTv", "ViewerMac": "viewerMac",
               "StudioIOS": "studio", "StudioMac": "studioMac"}
# aun-core still carries Al Ummah Now's hosts (its short links). The release that takes them from the app ends this:
# docs/BRANDS.md, "Core and tenants".
CORE_HOSTS = [b"alummahnow.link", b"alummahnow.net"]
# Exact text in compiled code that is not a brand's: protocol keys and a documentation line inside aun-core, aun-core's
# host list, and the platform's Admin app ID (AdminApp, in a package every app links). Anything else naming another
# brand fails.
PLATFORM_CODE = [b"net.alummahnow/requiresConfirmation", b"net.alummahnow/capability", b"net.alummahnow/confirmationId",
                 b"`~/Movies/Al Ummah Now Studio`", b".alummahnow.net.alummahnow.com", b"net.alummahnow.admin",
                 # aun-core's documentation of its tenants (from 0.4.0-rc.23), kept in the macOS slice
                 b"Works for Al Ummah Now (`default`) only", b"Al Ummah Now's hosts only", b"`default` (Al Ummah Now)",
                 b"Al Ummah Now is `default`"]


def check_app(brand_id: str, products: pathlib.Path, configuration: str) -> int:
    listing, entry, apple = load(brand_id)
    apps = [a for a in sorted(products.glob("*/*.app"))
            if a.stem in TARGET_APPS and a.parent.name.split("-")[0] == configuration]
    if not apps:
        raise BrandError(f"no {configuration} Viewer or Studio apps under {products}")
    foreign = set()
    for other in brand_ids():
        if other != brand_id:
            b = app_brand(other)
            foreign |= {b["name"]["en"], b["name"]["ar"], b["identifierPrefix"], *b["zones"],
                        load(other)[2]["homeScreenName"]["viewer"]["en"]}
    problems, core = [], []
    for app in apps:
        root = app / "Contents" if (app / "Contents").is_dir() else app
        info = plistlib.loads((root / "Info.plist").read_bytes())
        brand_file = next((p for p in (root / "Resources/Brand.json", root / "Brand.json") if p.is_file()), None)
        if brand_file is None or json.loads(brand_file.read_text(encoding="utf-8")) != app_brand(brand_id):
            problems.append(f"{app.name}: Brand.json is missing or not {brand_id}'s")
        want = entry["apps"]["apple"][TARGET_APPS[app.stem]]
        qa_id = clip_app_id(listing, entry, True) if app.stem == "ViewerClip" else want + listing["qaAppIdSuffix"]
        if info["CFBundleIdentifier"] not in (want, qa_id):
            problems.append(f"{app.name}: app ID {info['CFBundleIdentifier']}, expected {want}")
        name = apple["homeScreenName"]["viewer" if "Viewer" in app.stem else "studio"]["en"]
        if not info["CFBundleDisplayName"].startswith(name):
            problems.append(f"{app.name}: named {info['CFBundleDisplayName']!r}, expected {name!r}")
        for path in sorted(p for p in app.rglob("*") if p.is_file()):
            data = path.read_bytes()
            is_code = data[:4] in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe")
            if is_code:
                # Source paths in debug information: the checkout's own folder may have a brand's name.
                for text in (str(ROOT).encode(), str(ROOT.parent).encode(), *PLATFORM_CODE):
                    data = data.replace(text, b"\0")
            for word in sorted(foreign):
                found = [w for w in (word.encode(), word.encode("utf-16-be"), word.encode("utf-16-le")) if w in data]
                if not found:
                    continue
                where = f"{path.relative_to(app.parent)}: {word!r}"
                known = is_code and app.stem != "ViewerClip" and word.encode() in CORE_HOSTS  # the Clip has no aun-core
                (core if known else problems).append(where)
    for line in core:
        print(f"known, in aun-core's functions for Al Ummah Now only: {line}")
    for problem in problems:
        print(f"::error::{problem}")
    if not problems:
        print(f"{', '.join(a.name for a in apps)}: {brand_id} only")
    return 1 if problems else 0


def shell(brand_id: str) -> int:
    _, entry, apple = load(brand_id)
    for key, value in (("BRAND_NAME", entry["name"]["en"]), ("BRAND_TOKEN", apple["token"]), ("BRAND_STORE", apple["store"])):
        print(f"{key}={shlex.quote(value)}")
    return 0


def main(args: list[str]) -> int:
    check = "--check" in args
    words = [a for a in args if a != "--check"]
    if words == ["sync"]:
        return sync(check)
    if words == ["generate"]:
        return generate(check)
    if words == ["check"]:
        return check_sources()
    if len(words) == 4 and words[0] == "check-app":
        return check_app(words[1], pathlib.Path(words[2]), words[3])
    if words[:1] == ["shell"] and len(words) <= 2:
        return shell((words + ["default"])[1])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except BrandError as error:
        for line in str(error).splitlines():
            print(f"::error::{line}", file=sys.stderr)
        sys.exit(1)
