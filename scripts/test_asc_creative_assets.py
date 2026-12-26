import contextlib
import copy
import io
import json
import os
import re
import struct
import tempfile
import unittest
import urllib.error
import urllib.parse
import zlib
from pathlib import Path
from unittest import mock

import asc_creative_assets as creative

SECRETS = {"ASC_KEY_ID": "k", "ASC_ISSUER_ID": "i", "ASC_KEY_P8": "p"}
UPLOAD_HOST = "https://upload.example/"
API = "https://api.appstoreconnect.apple.com"
HEADER, SEARCH = "PRODUCT_PAGE_HEADER_ASSET", "APP_STORE_SEARCH_RESULTS_ASSET"


def png(width, height, colour=2, extra=b""):
    def chunk(name, data):
        return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, colour, 0, 0, 0)) + extra
            + chunk(b"IDAT", b"") + chunk(b"IEND", b""))


def spec(name, sizes, kinds):
    return {"specId": name, "shortName": name, "alphaAllowed": False, "fileExtensions": [".png"], "maxFileSize": 10_000,
            "dimensions": dict(zip(("minWidth", "maxWidth", "minHeight", "maxHeight"), sizes)),
            "compatiblePlacementTypes": kinds}


CATALOG = {
    "features": [{"featureId": "APP_STORE_VERSIONS", "placementPolicies": [
        {"placementType": kind, "groupLimits": [{"groupIds": ["PHONE", "PAD", "MAC"], "maxCount": 1}]}
        for kind in (HEADER, SEARCH)]}],
    "placementProfileGroups": [{"placementProfileGroupId": "PHONE", "platform": "IPHONE_APP_STORE"},
                               {"placementProfileGroupId": "PAD", "platform": "IPAD_APP_STORE"},
                               {"placementProfileGroupId": "MAC", "platform": "MAC_APP_STORE"}],
    "imageSpecs": [spec("wide", (3840, 3840, 1646, 1646), [HEADER]), spec("three-two", (1920, 3840, 1280, 2560), [SEARCH]),
                   spec("mac", (100, 4000, 100, 4000), [HEADER, SEARCH])],
    "placementTypes": [
        {"placementTypeId": kind, "acceptsAssetCategories": ["CREATIVE_ASSETS"], "specMappings": [
            {"placementGroupId": "PHONE", "specs": [name]}, {"placementGroupId": "PAD", "specs": [name]},
            {"placementGroupId": "MAC", "specs": ["mac"]}]}
        for kind, name in ((HEADER, "wide"), (SEARCH, "three-two"))],
}


class Answer(io.BytesIO):
    pass


class AppStoreConnect:
    """The part of App Store Connect the script talks to, with what it refuses."""

    def __init__(self, state="PREPARE_FOR_SUBMISSION", locales=("en-US", "ar-SA")):
        self.versions = [["v1", "0.1.29", state]] if state else []
        self.locales, self.catalog = list(locales), copy.deepcopy(CATALOG)
        self.images, self.placements, self.requests, self.received = {}, {}, [], {}
        self.process_as, self.refuse_part, self.on_commit = "PREPARE_FOR_SUBMISSION", None, lambda: None
        self.count = 0

    def new_id(self, kind):
        self.count += 1
        return f"{kind}{self.count}"

    def changes(self):
        return [(method, path) for method, path, _ in self.requests if method != "GET"]

    def refuse(self, url, code, detail):
        body = json.dumps({"errors": [{"code": "STATE_ERROR", "detail": detail}]}).encode()
        raise urllib.error.HTTPError(url, code, detail, {}, io.BytesIO(body))

    def urlopen(self, request, timeout):
        url, method = request.full_url, request.get_method()
        if url.startswith(UPLOAD_HOST):
            assert not request.has_header("Authorization"), "the upload address gets no token"
            if self.refuse_part:
                self.refuse(url, self.refuse_part, "no")
            image, offset = url.removeprefix(UPLOAD_HOST).split("?secret=")[0].split("/")
            self.received.setdefault(image, {})[int(offset)] = request.data
            return Answer(b"")
        assert url.startswith(API) and request.get_header("Authorization") == "Bearer jwt", url
        path = urllib.parse.urlsplit(url).path
        body = json.loads(request.data) if request.data else None
        self.requests.append((method, path, body))
        query = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
        answer = self.answer(method, path, query, body, url)
        return Answer(b"" if answer is None else json.dumps({"data": answer}).encode())

    def answer(self, method, path, query, body, url):
        image = re.fullmatch(r"/v1/appAssetLibraryImages/(\w+)", path)
        if method == "GET" and path == "/v1/apps":
            return [{"id": "app", "attributes": {"bundleId": app["bundle"]}} for app in json.loads(
                (creative.STORE / "apps.json").read_text())["apps"]]
        if method == "GET" and path == "/v1/apps/app/appStoreVersions":
            assert query["filter[platform]"] == "IOS"
            return [{"id": i, "attributes": {"versionString": n, "appVersionState": s}} for i, n, s in self.versions]
        if method == "GET" and path == "/v1/apps/app/assetLibrary":
            return {"id": "library", "type": "appAssetLibraries"}
        if method == "GET" and path == "/v1/appAssetLibraryRefData":
            return [{"id": "ref", "attributes": self.catalog}]
        if method == "GET" and path == "/v1/appAssetLibraries/library/images":
            return [{"id": i, "attributes": a} for i, a in self.images.items()]
        if method == "GET" and path == "/v1/appStoreVersions/v1/appStoreVersionLocalizations":
            return [{"id": f"loc-{locale}", "attributes": {"locale": locale}} for locale in self.locales]
        placed = re.fullmatch(r"/v1/appStoreVersionLocalizations/loc-([\w-]+)/placements", path)
        if method == "GET" and placed:
            return [{"id": i, "attributes": {"placementType": kind, "placementGroup": group},
                     "relationships": {"image": {"data": {"type": "appAssetLibraryImages", "id": picture}}}}
                    for i, (locale, kind, group, picture) in self.placements.items()
                    if locale == placed[1] and kind == query["filter[placementType]"]]
        if method == "GET" and image:
            attributes = self.images[image[1]]
            if attributes["state"] == "UPLOAD_COMPLETE":  # seen once as still processing
                self.images[image[1]] = {**attributes, "state": self.process_as,
                                         "specId": "wide" if "header" in attributes["fileName"] else "three-two",
                                         "stateDetails": [{"code": "BAD", "description": "not a picture"}]}
            return {"id": image[1], "attributes": attributes}
        if method == "POST" and path == "/v1/appAssetLibraryImages":
            new, attributes = self.new_id("image"), body["data"]["attributes"]
            assert body["data"]["relationships"]["assetLibrary"]["data"]["id"] == "library"
            self.images[new] = {**attributes, "state": "AWAITING_UPLOAD"}
            half = attributes["fileSize"] // 2
            return {"id": new, "attributes": {"uploadOperations": [
                {"method": "PUT", "url": f"{UPLOAD_HOST}{new}/{at}?secret=signature", "offset": at, "length": length,
                 "requestHeaders": [{"name": "Content-Type", "value": "image/png"}]}
                for at, length in ((0, half), (half, attributes["fileSize"] - half))]}}
        if method == "PATCH" and image:
            assert body["data"]["attributes"] == {"uploaded": True}
            got = b"".join(part for _, part in sorted(self.received[image[1]].items()))
            if len(got) != self.images[image[1]]["fileSize"]:
                self.refuse(url, 409, "bytes missing")
            self.images[image[1]]["state"] = "UPLOAD_COMPLETE"
            self.on_commit()
            return {"id": image[1]}
        if method == "DELETE" and image:
            if any(p[3] == image[1] for p in self.placements.values()):
                self.refuse(url, 409, "ASSET_HAS_PLACEMENTS")
            del self.images[image[1]]
            return None
        if method == "POST" and path == "/v1/appAssetLibraryPlacements":
            data = body["data"]
            locale = data["relationships"]["appStoreVersionLocalization"]["data"]["id"].removeprefix("loc-")
            spot = (locale, data["attributes"]["placementType"], data["attributes"]["placementGroup"])
            picture = data["relationships"]["image"]["data"]["id"]
            if self.versions[0][2] != "PREPARE_FOR_SUBMISSION" or any(p[:3] == spot for p in self.placements.values()):
                self.refuse(url, 409, "the version is held or the place is full")
            assert self.images[picture]["state"] == "PREPARE_FOR_SUBMISSION", "placed before it was processed"
            new = self.new_id("placement")
            self.placements[new] = (*spot, picture)
            return {"id": new}
        gone = re.fullmatch(r"/v1/appAssetLibraryPlacements/(\w+)", path)
        if method == "DELETE" and gone:
            del self.placements[gone[1]]
            return None
        raise AssertionError(f"unexpected request: {method} {url}")


class Base(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.store = Path(folder.name)
        (self.store / "apps.json").write_text((creative.STORE / "apps.json").read_text())
        for locale in creative.LOCALES:
            for kind, (_, size) in creative.KINDS.items():
                self.write(locale, kind, png(*size, extra=self.note(f"{locale} {kind}")))

    @staticmethod
    def note(text):
        data = b"Comment\0" + text.encode()
        return struct.pack(">I", len(data)) + b"tEXt" + data + struct.pack(">I", zlib.crc32(b"tEXt" + data))

    def write(self, locale, kind, data, app="viewer-ios"):
        path = self.store / app / "creative" / locale / f"{kind}.png"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return path


class RunTests(Base):
    def go(self, apple, *arguments, app="viewer-ios", secrets=SECRETS):
        output, self.summary = io.StringIO(), self.store / "summary.md"
        self.summary.write_text("")
        with mock.patch.dict(os.environ, {**secrets, "GITHUB_STEP_SUMMARY": str(self.summary)}, clear=True), \
                mock.patch.object(creative, "STORE", self.store), mock.patch.object(creative, "token", return_value="jwt"), \
                mock.patch.object(creative.pictures, "__defaults__", (self.store,)), \
                mock.patch("urllib.request.urlopen", apple.urlopen), mock.patch("time.sleep"), \
                contextlib.redirect_stdout(output):
            code = creative.main([app, *arguments])
        self.assertNotIn("secret=", output.getvalue())
        self.assertNotIn(UPLOAD_HOST, output.getvalue())
        self.assertFalse([r for r in apple.requests if "eview" in r[1]], "never touches a review submission")
        return code, output.getvalue()

    def test_dry_run_reads_only_and_says_what_would_change(self):
        apple = AppStoreConnect()
        code, output = self.go(apple)
        self.assertEqual((code, apple.changes(), apple.received), (0, [], {}))
        self.assertIn("nothing was changed; a real run would:", output)
        self.assertEqual(output.count("upload it to the asset library as `viewer-ios-"), 4)
        self.assertEqual(output.count("place it in PAD; place it in PHONE"), 4)
        self.assertIn("no version was released yet", output)
        self.assertIn("ar-SA search (3840×2560)", self.summary.read_text())

    def test_upload_places_every_picture_then_a_second_run_changes_nothing(self):
        apple = AppStoreConnect()
        code, output = self.go(apple, "--upload")
        self.assertEqual(code, 0, output)
        self.assertEqual(len(apple.images), 4)
        self.assertEqual(sorted((p[0], p[1], p[2]) for p in apple.placements.values()), sorted(
            (locale, kind, group) for locale in creative.LOCALES for kind in (HEADER, SEARCH) for group in ("PAD", "PHONE")))
        for locale, kind, _, image in apple.placements.values():
            name = apple.images[image]["fileName"]
            self.assertIn(locale, name)
            self.assertIn("header" if kind == HEADER else "search", name)
        path = self.store / "viewer-ios/creative/en-US/header.png"
        sent = next(i for i, a in apple.images.items() if "header-en-US" in a["fileName"])
        self.assertEqual(b"".join(part for _, part in sorted(apple.received[sent].items())), path.read_bytes())
        before = len(apple.changes())
        code, output = self.go(apple, "--upload")
        self.assertEqual((code, len(apple.changes())), (0, before))
        self.assertIn("already in place; nothing was changed", output)

    def test_changed_picture_replaces_the_old_one_which_stays_in_the_library(self):
        apple = AppStoreConnect()
        self.go(apple, "--upload")
        old = {i for i, a in apple.images.items() if "header-ar-SA" in a["fileName"]}
        self.write("ar-SA", "header", png(3840, 1646, extra=self.note("new")))
        self.assertIn("replace the picture in PAD; replace the picture in PHONE", self.go(apple)[1])
        code, output = self.go(apple, "--upload")
        self.assertEqual(code, 0, output)
        self.assertEqual((len(apple.images), len(apple.placements)), (5, 8))
        self.assertTrue(old <= set(apple.images))
        self.assertFalse(old & {p[3] for p in apple.placements.values()})

    def test_held_version_is_left_alone_and_the_dry_run_still_compares(self):
        for state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE"):
            apple = AppStoreConnect(state)
            code, output = self.go(apple, "--upload")
            self.assertEqual((code, apple.changes()), (0, []), state)
            self.assertIn(f"::notice title=viewer-ios creative assets not changed::version 0.1.29 is {state}", output)
            code, output = self.go(apple)
            self.assertEqual((code, apple.changes()), (0, []), state)
            self.assertIn("after that, a real run would:", output)

    def test_no_version_being_prepared(self):
        apple = AppStoreConnect("READY_FOR_DISTRIBUTION")
        for arguments in ([], ["--upload"]):
            code, output = self.go(apple, *arguments)
            self.assertEqual((code, apple.changes()), (0, []))
            self.assertIn("There is no version to put the pictures on", output)
            self.assertNotIn("no version was released yet", output)

    def test_unknown_state_fails(self):
        apple = AppStoreConnect("SOMETHING_NEW")
        code, output = self.go(apple, "--upload")
        self.assertEqual((code, apple.changes()), (1, []))
        self.assertIn("SOMETHING_NEW", output)

    def test_version_submitted_during_the_upload_gets_no_placement(self):
        apple = AppStoreConnect()
        apple.on_commit = lambda: apple.versions[0].__setitem__(2, "WAITING_FOR_REVIEW")
        code, output = self.go(apple, "--upload")
        self.assertEqual((code, apple.placements), (1, {}))
        self.assertIn("were not placed; run this again", output)

    def test_broken_upload_is_red_without_the_address_and_the_next_run_repairs_it(self):
        apple = AppStoreConnect()
        apple.refuse_part = 403
        code, output = self.go(apple, "--upload")
        self.assertEqual((code, apple.placements), (1, {}))
        self.assertIn("part 1 of the picture was not taken: HTTP 403", output)
        self.assertEqual([a["state"] for a in apple.images.values()], ["AWAITING_UPLOAD"])
        apple.refuse_part = None
        code, output = self.go(apple, "--upload")
        self.assertEqual((code, len(apple.images), len(apple.placements)), (0, 4, 8), output)

    def test_failed_processing_says_why_and_places_nothing(self):
        apple = AppStoreConnect()
        apple.process_as = "FAILED"
        code, output = self.go(apple, "--upload")
        self.assertEqual((code, apple.placements), (1, {}))
        self.assertIn("BAD: not a picture", output)

    def test_rejected_picture_is_not_sent_again(self):
        apple = AppStoreConnect()
        self.go(apple, "--upload")
        next(iter(apple.images.values()))["state"] = "REJECTED"
        before = len(apple.changes())
        code, output = self.go(apple, "--upload")
        self.assertEqual((code, len(apple.changes())), (1, before))
        self.assertIn("REJECTED", output)

    def test_any_problem_stops_before_the_first_change(self):
        cases = {"no ar-SA text": lambda a: a.locales.remove("ar-SA"),
                 "no specification for iPhone or iPad": lambda a: a.catalog["imageSpecs"][0].update(maxFileSize=10),
                 "has no APP_STORE_SEARCH_RESULTS_ASSET": lambda a: a.catalog["placementTypes"].pop(),
                 "no longer takes": lambda a: a.catalog["placementTypes"][0].update(acceptsAssetCategories=[])}
        for message, change in cases.items():
            apple = AppStoreConnect()
            change(apple)
            for arguments in ([], ["--upload"]):
                code, output = self.go(apple, *arguments)
                self.assertEqual((code, apple.changes()), (1, []), message)
                self.assertIn(message, output)

    def test_without_secrets_pictures_or_an_iphone_app_it_is_red_and_asks_nothing(self):
        apple = AppStoreConnect()
        self.assertIn("missing secret(s): ASC_KEY_P8", self.go(apple, secrets={**SECRETS, "ASC_KEY_P8": ""})[1])
        for app in ("studio-ios", "viewer-tv", "nothing"):
            self.assertEqual(self.go(apple, "--upload", app=app)[0], 1, app)
        (self.store / "viewer-ios/creative/ar-SA/search.png").unlink()
        self.assertEqual(self.go(apple, "--upload")[0], 1)
        self.assertEqual(apple.requests, [])

    def test_a_dry_run_connection_cannot_change_anything(self):
        with self.assertRaises(AssertionError):
            creative.Connection(SECRETS, upload=False).change("DELETE", "/v1/appAssetLibraryImages/x")


class PictureTests(Base):
    def problems(self):
        return creative.pictures("viewer-ios", self.store)[1]

    def test_complete_set_and_an_app_without_pictures(self):
        self.assertEqual(self.problems(), [])
        self.assertEqual(creative.pictures("viewer-tv", self.store), ([], []))

    def test_what_is_refused(self):
        good = (self.store / "viewer-ios/creative/ar-SA/header.png").read_bytes()
        for data, message in ((png(3840, 1640), "is 3840×1640, not 3840×1646"), (png(3840, 1646, colour=6), "transparency"),
                              (good[:-6], "cut off"), (b"\xff\xd8\xff jpeg", "not a PNG"),
                              (png(3840, 1646, extra=struct.pack(">I", 0) + b"tRNS" + bytes(4)), "transparency")):
            self.write("ar-SA", "header", data)
            self.assertEqual(len(self.problems()), 1, message)
            self.assertIn(message, self.problems()[0])
        self.write("ar-SA", "header", good).unlink()
        self.assertIn("is missing", self.problems()[0])
        self.write("ar-SA", "header", good)
        self.write("fr-FR", "header", good)
        self.assertIn("not one of the pictures", self.problems()[0])

    def test_the_pictures_in_the_repository(self):
        for app in ("viewer-ios", "studio-ios"):
            found, problems = creative.pictures(app)
            self.assertEqual((len(found), problems), (4, []), app)
            self.assertEqual(len({p.name for p in found}), 4)


if __name__ == "__main__":
    unittest.main()
