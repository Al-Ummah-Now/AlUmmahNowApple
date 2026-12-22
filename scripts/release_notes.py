#!/usr/bin/env python3
"""What's new for each app, in English and Arabic, from the pull requests merged since the last release.

Every pull request says what changed for people who use the apps, in its description:

    Release note: Studio now checks the free space before adding a video.
    Release note (ar): يتحقق الاستوديو الآن من المساحة الفارغة قبل إضافة المرئي.

or only `Release note: none`. A note goes to the apps in `Release note apps: studio, viewer-tv` when the description has
that line, else to the apps the title's scope names (`fix(studio): …`, `fix(mac): …`; of those, the ones built from a
changed file when there are any), else to every app built from a changed file.

    release_notes.py write --until v0.1.18 [--since v0.1.17]
        writes store/apple/<app>/metadata/{en-US,ar-SA}/release_notes.txt, newest first, whole notes only, at most
        4,000 bytes each; an app without notes keeps the checked-in text
    release_notes.py check        checks one pull request description (PR_BODY in the environment; CI)

`write` reads pull requests with the gh CLI (GH_TOKEN) and commits from the local clone (needs full history).
"""
import argparse
import importlib.util
import json
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
STORE = ROOT / "store" / "apple"
SCHEMES = {a["dir"]: a["scheme"] for a in json.loads((STORE / "apps.json").read_text(encoding="utf-8"))["apps"]}
# What `Release note apps:` and a title's scope may say. Admin is staff only and has no store notes.
NAMES = {**{app: {app} for app in SCHEMES},
         **{app: {a for a in SCHEMES if a.startswith(app + "-")} for app in ("viewer", "studio")},
         **{system: {a for a in SCHEMES if a.endswith("-" + system)} for system in ("ios", "tv", "mac")},
         "admin": set()}
LOCALES = {"en": "en-US", "ar": "ar-SA"}
# The App Store counts characters, TestFlight's What to Test bytes (fastlane pilot, truncate_changelog); one text for both.
MAX_BYTES = 4000
LINE = re.compile(r"^\s*Release note(?P<kind> \(ar\)| apps)?:\s*(?P<text>.*?)\s*$", re.IGNORECASE)
NONE = re.compile(r"none\s*($|[^\w\s])", re.IGNORECASE)
# App Store Connect refuses these in What to Test (fastlane pilot, sanitize_changelog)
REFUSED = re.compile("[<\U0001F000-\U0001FAFF\u2600-\u27BF\u2B00-\u2BFF\uFE0F\u20E3]")

_spec = importlib.util.spec_from_file_location("check_store_metadata", ROOT / "scripts" / "check-store-metadata.py")
listing = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(listing)


def parse(body: str) -> dict:
    """The note lines of a description: {en, ar, apps}, each absent when there is no such line."""
    found = {}
    for line in re.sub(r"<!--.*?-->", "", body or "", flags=re.DOTALL).splitlines():
        m = LINE.match(line)
        if m:
            kind = (m["kind"] or "").strip().lower()
            found.setdefault({"": "en", "(ar)": "ar", "apps": "apps"}[kind], m["text"])
    return found


def is_none(note: dict) -> bool:
    return bool(NONE.match(note.get("en", "")))


def apps_line(note: dict) -> list:
    return [a.strip().lower() for a in note.get("apps", "").split(",") if a.strip()]


def tone(text: str) -> list:
    """The words the store listings may not use (check-store-metadata.py)."""
    found = [m[0] for rule in (listing.BANNED_EN, listing.RESERVED_EN, listing.RESERVED_AR) for m in rule.finditer(text)]
    return found + [w for w in listing.BANNED_AR if w in text]


def problems(body: str) -> list:
    note = parse(body)
    en, ar = note.get("en"), note.get("ar")
    if not en:
        return ["Add `Release note: …` and `Release note (ar): …`, or `Release note: none` when nobody will notice."]
    if is_none(note):
        return ["`Release note: none` takes no Arabic note."] if ar else []
    errors = []
    if not ar:
        errors.append("Add `Release note (ar): …`, the same note in Arabic.")
    elif re.search(r"[A-Za-z0-9·]", ar):
        errors.append("The Arabic note has Latin letters, ASCII digits or a middle dot.")
    for name, text in (("English", en), ("Arabic", ar or "")):
        size = len(text.encode("utf-8"))
        if size > MAX_BYTES:
            errors.append(f"The {name} note is {size} bytes; App Store Connect takes {MAX_BYTES}.")
        if REFUSED.search(text):
            errors.append(f"The {name} note has an emoji or `<`, which App Store Connect refuses.")
        for word in tone(text):
            errors.append(f"The {name} note says «{word}», which the store listings may not (copy tone guide).")
    unknown = [a for a in apps_line(note) if a not in NAMES]
    if unknown:
        errors.append(f"`Release note apps:` takes {', '.join(NAMES)}; not {', '.join(unknown)}.")
    return errors


def built_from(scheme: str, root: pathlib.Path = ROOT) -> set:
    """The folders an app is built from: its target's, those of the targets and packages it depends on, and its art."""
    project = (root / "project.yml").read_text(encoding="utf-8")
    folders, queue = set(), [("target", scheme)]
    while queue:
        kind, name = queue.pop()
        folder = f"Apps/{name}/" if kind == "target" else f"Packages/{name}/Sources/"
        if folder in folders:
            continue
        folders.add(folder)
        if kind == "target":
            folders.add(f"brands/default/assets/{name}.xcassets/")
            target = re.search(rf"^  {name}:\n(.*?)(?=^  \w|^\w|\Z)", project, re.DOTALL | re.MULTILINE)[1]
            block = re.search(r"^    dependencies:\n((?:^      .*\n)+)", target, re.MULTILINE)
            queue += re.findall(r"^      - (package|target): (\w+)$", block[1] if block else "", re.MULTILINE)
        else:
            package = (root / "Packages" / name / "Package.swift").read_text(encoding="utf-8")
            queue += [("package", p) for p in re.findall(r'\.package\(path: "\.\./(\w+)"\)', package)]
    return folders


def apps_for(pull: dict, folders: dict) -> set:
    named = apps_line(parse(pull["body"]))
    if named:
        return set().union(*(NAMES.get(n, set()) for n in named))
    changed = {app for app, places in folders.items() if any(f["path"].startswith(tuple(places)) for f in pull["files"])}
    scope = re.match(r"^\w+\(([^)]*)\)", pull["title"])
    scoped = [s for s in re.split(r"[,/\s]+", scope[1].lower()) if s in NAMES] if scope else []
    if scoped:
        wanted = set().union(*(NAMES[s] for s in scoped))
        return wanted & changed or wanted
    return changed


def compose(pulls: list, app: str, folders: dict, limit: int = MAX_BYTES) -> dict:
    """Whole notes in the given order while both languages fit, the same notes in both; {} when there are none."""
    chosen = {"en": [], "ar": []}
    for pull in pulls:
        note = parse(pull["body"])
        if is_none(note) or problems(pull["body"]) or app not in apps_for(pull, folders) or note["en"] in chosen["en"]:
            continue
        # Four bytes for the bullet and its space, one for the line break
        if all(sum(len(n.encode("utf-8")) + 5 for n in chosen[lang] + [note[lang]]) <= limit + 5 for lang in chosen):
            for lang in chosen:
                chosen[lang].append(note[lang])
    return {lang: "\n".join(f"• {n}" for n in notes) if len(notes) > 1 else notes[0]
            for lang, notes in chosen.items() if notes}


def run(*args: str) -> str:
    return subprocess.run(args, cwd=ROOT, check=True, stdout=subprocess.PIPE, text=True,
                          env={**os.environ, "TZ": "UTC"}).stdout


def merged(since: str, until: str) -> list:
    """The pull requests merged after `since`, up to `until`, newest first."""
    order = {sha: i for i, sha in enumerate(run("git", "rev-list", f"{since}..{until}").split())}
    if not order:
        return []
    start = run("git", "log", "-1", "--format=%cd", "--date=format-local:%Y-%m-%d", since).strip()
    pulls = json.loads(run("gh", "pr", "list", "--state", "merged", "--base", "main", "--limit", "300",
                           "--search", f"merged:>={start}", "--json", "number,title,body,files,mergeCommit"))
    pulls = [p for p in pulls if (p["mergeCommit"] or {}).get("oid") in order]
    return sorted(pulls, key=lambda p: order[p["mergeCommit"]["oid"]])


def previous(until: str, describe=None) -> str:
    """The release tag before `until` on the same history. A rebuild (v1.2.3-2) replaces the texts of v1.2.3, so it
    says what is new since the version before."""
    describe = describe or (lambda ref: run("git", "describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", f"{ref}^").strip())
    tag = describe(until)
    while tag.split("-")[0] == until.split("-")[0]:
        tag = describe(tag)
    return tag


def write(since: str, until: str, store: pathlib.Path = STORE) -> None:
    folders = {app: built_from(scheme) for app, scheme in SCHEMES.items()}
    pulls = merged(since, until)
    print(f"{since}..{until}: {len(pulls)} pull requests")
    for pull in pulls:
        note = parse(pull["body"])
        if is_none(note):
            continue
        errors = problems(pull["body"])
        if errors:
            print(f"::warning title=#{pull['number']} has no usable release note::{' '.join(errors)}")
        elif not apps_for(pull, folders) and "admin" not in apps_line(note) and "(admin)" not in pull["title"]:
            print(f"::warning title=#{pull['number']}'s release note goes to no app::Add `Release note apps: …` to it.")
    for app in SCHEMES:
        text = compose(pulls, app, folders)
        for lang, locale in LOCALES.items():
            file = store / app / "metadata" / locale / "release_notes.txt"
            if text:
                file.write_text(text[lang] + "\n", encoding="utf-8")
            print(f"\n{app} {locale}{'' if text else ' (checked-in text)'}:\n{file.read_text(encoding='utf-8').strip()}")


def main() -> int:
    parser = argparse.ArgumentParser()
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("check")
    writer = commands.add_parser("write")
    writer.add_argument("--since", help="default: the last release tag of another version before --until")
    writer.add_argument("--until", required=True)
    args = parser.parse_args()
    if args.command == "check":
        errors = problems(os.environ.get("PR_BODY", ""))
        for error in errors:
            print(f"::error title=Release note::{error}")
        return 1 if errors else 0
    write(args.since or previous(args.until), args.until)
    return 0


if __name__ == "__main__":
    sys.exit(main())
