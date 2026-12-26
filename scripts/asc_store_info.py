#!/usr/bin/env python3
"""Sets each App Store record's categories and age rating answers from store/apple/age-rating.json, then reads them back.

    python3 scripts/asc_store_info.py                  # every app in age-rating.json that has a record
    python3 scripts/asc_store_info.py --app viewer-ios # one app (a store/apple/apps.json "dir")
    python3 scripts/asc_store_info.py --dry-run        # read and compare only, change nothing

App Store Connect API 4.6: PATCH /v1/appInfos/{id} (primaryCategory, secondaryCategory) and
PATCH /v1/ageRatingDeclarations/{id} (every question of the 2025 questionnaire, the override and the Age Suitability
URL). Idempotent: only the values that differ are sent. A bundle without a record (the Mac viewer until it is created)
is skipped with a notice and picked up by the first run after it exists. A record Apple holds (in review) or that is only
live is compared, not changed: a notice when it already matches. Exits 1 when a change is refused, the state is unknown
or the read back differs from age-rating.json. Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_P8; prints no secret and no
personal data.
"""

import argparse
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

from asc_app_records import API, get_all, token

STORE = Path(__file__).resolve().parent.parent / "store" / "apple"

# age-rating.json question → (API attribute, kind). kind: "bool" as is; "freq" none/infrequent/frequent → NONE/…;
# "present" a frequency answered by a Yes/No question in App Store Connect; "never" a Yes/No answer that the API takes
# as a frequency (only No can be mapped without guessing how often).
QUESTIONS = {
    "parentalControls": ("parentalControls", "bool"),
    "ageAssurance": ("ageAssurance", "bool"),
    "unrestrictedWebAccess": ("unrestrictedWebAccess", "bool"),
    "userGeneratedContent": ("userGeneratedContent", "bool"),
    "socialMedia": ("socialMedia", "bool"),
    "socialMediaDisabledUnder13": ("socialMediaAgeRestricted", "bool"),
    "messagingAndChat": ("messagingAndChat", "bool"),
    "sharedLocation": ("sharedLocation", "bool"),
    "advertising": ("advertising", "bool"),
    "datingAndRelationships": ("datingAndRelationships", "bool"),
    "contests": ("contests", "never"),
    "gambling": ("gambling", "bool"),
    "simulatedGambling": ("gamblingSimulated", "never"),
    "lootBoxes": ("lootBox", "bool"),
    "profanityOrCrudeHumor": ("profanityOrCrudeHumor", "freq"),
    "horrorOrFearThemes": ("horrorOrFearThemes", "freq"),
    "alcoholTobaccoDrugs": ("alcoholTobaccoOrDrugUseOrReferences", "freq"),
    "medicalOrTreatment": ("medicalOrTreatmentInformation", "freq"),
    "healthOrWellness": ("healthOrWellnessTopics", "present"),
    "matureOrSuggestive": ("matureOrSuggestiveThemes", "freq"),
    "sexualContentOrNudity": ("sexualContentOrNudity", "freq"),
    "graphicSexualContent": ("sexualContentGraphicAndNudity", "freq"),
    "cartoonViolence": ("violenceCartoonOrFantasy", "freq"),
    "realisticViolence": ("violenceRealistic", "freq"),
    "graphicViolence": ("violenceRealisticProlongedGraphicOrSadistic", "freq"),
    "gunsOrWeapons": ("gunsOrOtherWeapons", "freq"),
}
OVERRIDES = {None: "NONE", "9+": "NINE_PLUS", "13+": "THIRTEEN_PLUS", "16+": "SIXTEEN_PLUS", "18+": "EIGHTEEN_PLUS"}
RATINGS = {"FOUR_PLUS": "4+", "NINE_PLUS": "9+", "THIRTEEN_PLUS": "13+", "SIXTEEN_PLUS": "16+", "EIGHTEEN_PLUS": "18+",
           "SEVENTEEN_PLUS": "17+", "UNRATED": "unrated"}
# Every AppInfo state of App Store Connect API 4.6 (AppInfo.Attributes, `state`). App Information is changed only while a
# version is being prepared or was rejected. In the locked states a version is on its way through review or approved and
# not released yet; it is never changed there. The live states are read-only until the next version exists.
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED"}
LOCKED = {"WAITING_FOR_REVIEW", "IN_REVIEW", "READY_FOR_REVIEW", "ACCEPTED", "PENDING_RELEASE"}
LIVE = {"READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_INFO"}


class Unanswerable(ValueError):
    """age-rating.json's answer cannot be sent without a guess (the question asks for more than it says)."""


def declaration(answers):
    """age-rating.json answers for one app → the ageRatingDeclarations attributes to have."""
    wanted = {}
    for group in ("controls", "capabilities", "content"):
        for question, value in answers[group].items():
            attribute, kind = QUESTIONS[question]
            if kind == "bool":
                wanted[attribute] = bool(value)
            elif kind == "freq":
                wanted[attribute] = value.upper()
            elif kind == "present":
                wanted[attribute] = value != "none"
            elif value:  # "never": a Yes would need the frequency, which age-rating.json doesn't give
                raise Unanswerable(f"{group}.{question} is Yes: App Store Connect asks how often "
                                   f"({attribute}: INFREQUENT or FREQUENT); add the frequency to age-rating.json")
            else:
                wanted[attribute] = "NONE"
    if answers.get("overrideTo") not in OVERRIDES:
        raise Unanswerable(f"overrideTo {answers.get('overrideTo')!r} has no App Store Connect value")
    wanted["ageRatingOverrideV2"] = OVERRIDES[answers.get("overrideTo")]
    url = answers.get("ageSuitabilityUrl")
    if url:
        wanted["developerAgeRatingInfoUrl"] = url
    return wanted


# App Store Connect takes INFREQUENT/FREQUENT (the 2025 names) but reads them back as the deprecated
# INFREQUENT_OR_MILD/FREQUENT_OR_INTENSE (run 50597774106): the same answer, not a change to send again.
SYNONYMS = {"INFREQUENT_OR_MILD": "INFREQUENT", "FREQUENT_OR_INTENSE": "FREQUENT"}


def differences(current, wanted):
    return {k: v for k, v in wanted.items() if SYNONYMS.get(current.get(k), current.get(k)) != v}


def choose(app_infos):
    """The App Information to work on and whether it can be changed: the one being prepared, else the one Apple holds,
    else the live one."""
    states = [i["attributes"].get("state") for i in app_infos]
    unknown = [str(state) for state in states if state not in EDITABLE | LOCKED | LIVE]
    if unknown or not states:
        raise RuntimeError(f"App Information state unknown to scripts/asc_store_info.py: {', '.join(unknown) or 'none'}")
    for group in (EDITABLE, LOCKED, {"READY_FOR_DISTRIBUTION"}, LIVE):
        for info, state in zip(app_infos, states):
            if state in group:
                return info, group is EDITABLE


def call(method, path, jwt, body=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method,
                                 headers={"Authorization": f"Bearer {jwt}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=30) as response:
            answer = response.read()
        return json.loads(answer) if answer else {}  # a DELETE answers 204 with nothing
    except urllib.error.HTTPError as error:
        try:
            errors = json.load(error).get("errors", [])
            detail = "; ".join(f"{e.get('code')}: {e.get('detail')}" for e in errors)
        except Exception:
            detail = error.reason
        raise RuntimeError(f"{method} {path.split('?')[0]} → HTTP {error.code}: {detail}") from None


def relationship_id(app_info, name):
    data = (app_info.get("relationships", {}).get(name) or {}).get("data")
    return data["id"] if data else None


def sync(name, answers, app_id, jwt, dry_run):
    """Returns the lines to print and whether the record matches age-rating.json after the run."""
    lines, ok = [], True
    query = "?include=primaryCategory,secondaryCategory&fields[appInfos]=state,primaryCategory,secondaryCategory"
    infos = get_all(f"/v1/apps/{app_id}/appInfos{query}", jwt)
    info, can_change = choose(infos)
    state = info["attributes"]["state"]
    change = can_change and not dry_run
    if not can_change:
        reason = f"App Information is {state}, so it cannot be changed now"
        lines.append(f"  not updated: {reason}; compared only")

    categories = {"primaryCategory": answers["primaryCategory"], "secondaryCategory": answers.get("secondaryCategory")}
    changes = {k: v for k, v in categories.items() if relationship_id(info, k) != v}
    if changes and change:
        rel = {k: {"data": {"type": "appCategories", "id": v} if v else None} for k, v in changes.items()}
        call("PATCH", f"/v1/appInfos/{info['id']}", jwt, {"data": {"type": "appInfos", "id": info["id"],
                                                                  "relationships": rel}})
    lines.append(f"  categories: {'set ' + ', '.join(changes) if changes and change else 'unchanged'}"
                 + (f" (not set: {', '.join(changes)})" if changes and not change else ""))

    rating = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration", jwt)["data"]
    wanted = declaration(answers)
    diff = differences(rating.get("attributes", {}), wanted)
    if diff and change:
        call("PATCH", f"/v1/ageRatingDeclarations/{rating['id']}", jwt,
             {"data": {"type": "ageRatingDeclarations", "id": rating["id"], "attributes": diff}})
    lines.append(f"  age rating answers: {len(diff)} {'changed' if change else 'to change (not sent)'}"
                 + (f" ({', '.join(sorted(diff))})" if diff else ""))

    # Read back everything from App Store Connect, not from what was sent.
    info = call("GET", f"/v1/appInfos/{info['id']}?fields[appInfos]=state,primaryCategory,secondaryCategory"
                       "&include=primaryCategory,secondaryCategory", jwt)["data"]
    back = call("GET", f"/v1/appInfos/{info['id']}/ageRatingDeclaration", jwt)["data"]["attributes"]
    primary, secondary = relationship_id(info, "primaryCategory"), relationship_id(info, "secondaryCategory")
    lines.append(f"  App Information state: {info['attributes'].get('state')}")
    lines.append(f"  primary category: {primary}   secondary category: {secondary or 'none'}")
    try:
        territories = call("GET", f"/v1/appInfos/{info['id']}/territoryAgeRatings?include=territory&limit=200", jwt)
        usa = [t for t in territories.get("data", [])
               if relationship_id(t, "territory") == "USA"]
        computed = RATINGS.get(usa[0]["attributes"].get("appStoreAgeRating"), "?") if usa else "?"
    except RuntimeError as error:
        computed = f"? ({error})"
    lines.append(f"  App Store age rating (United States): {computed}   expected: {answers['rating']}")
    for key in sorted(set(wanted) | {"kidsAgeBand", "developerAgeRatingInfoUrl", "koreaAgeRatingOverride"}):
        lines.append(f"    {key}: {back.get(key)}")
    if not dry_run:
        mismatched = differences(back, wanted)
        if primary != categories["primaryCategory"] or secondary != categories["secondaryCategory"]:
            mismatched["categories"] = categories
        if not computed.startswith("?") and computed != answers["rating"]:
            mismatched["rating"] = answers["rating"]
        if mismatched:
            ok = False
            hint = "" if can_change else (f". {reason}; run Actions → Category and age rating once the next version is "
                                          "being prepared")
            lines.append(f"::error title={name}: read back differs::{', '.join(sorted(mismatched))}{hint}")
        elif not can_change:
            lines.append(f"::notice title={name}: category and age rating not updated::{name}: {reason}. It already "
                         "matches age-rating.json.")
    return lines, ok


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--app", help="one store/apple/apps.json dir (default: every app in age-rating.json)")
    parser.add_argument("--dry-run", action="store_true", help="read and compare only")
    args = parser.parse_args()
    env = {k: os.environ.get(k, "") for k in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")}
    ratings = json.loads((STORE / "age-rating.json").read_text(encoding="utf-8"))
    bundles = {a["dir"]: a["bundle"] for a in json.loads((STORE / "apps.json").read_text())["apps"]}
    names = [args.app] if args.app else list(ratings["apps"])
    if args.app and args.app not in ratings["apps"]:
        reason = ratings.get("notInStore", {}).get(args.app, "no answers in age-rating.json")
        print(f"::notice::{args.app}: no category or age rating to set ({reason}).")
        return 0
    for name in names:  # every answer must map before anything is sent
        try:
            declaration(ratings["apps"][name])
        except Unanswerable as error:
            print(f"::error title={name}: age-rating.json needs an answer::{error}")
            return 1
    if not all(env.values()):
        print("::notice::Category and age rating not set: the App Store Connect API key secrets are not set.")
        return 0
    jwt = token(env["ASC_KEY_ID"], env["ASC_ISSUER_ID"], env["ASC_KEY_P8"])
    apps = {a["attributes"]["bundleId"]: a["id"] for a in get_all("/v1/apps?fields[apps]=bundleId&limit=200", jwt)}
    report, failed = [], False
    for name in names:
        bundle = bundles[name]
        if bundle not in apps:
            report.append(f"{name} ({bundle}): no App Store Connect record yet, skipped; set on the first run after "
                          "it is created.")
            print(f"::notice title={name} skipped::No App Store Connect record for {bundle} yet.")
            continue
        try:
            lines, ok = sync(name, ratings["apps"][name], apps[bundle], jwt, args.dry_run)
        except RuntimeError as error:
            lines, ok = [f"::error title={name}: App Store Connect refused::{error}"], False
        failed |= not ok
        report.append(f"{name} ({bundle}):")
        report += lines
    text = "\n".join(report)
    print(text)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write("### Category and age rating\n\n```\n" + "\n".join(
                line for line in report if not line.startswith("::")) + "\n```\n")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
