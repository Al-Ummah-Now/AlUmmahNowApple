"""release_notes.py without GitHub."""
import contextlib
import io
import json
import pathlib
import tempfile
import unittest
from unittest import mock

import release_notes as notes

AR = "صار التشغيل أسرع."
FOLDERS = {app: notes.built_from(scheme) for app, scheme in notes.SCHEMES.items()}
VIEWER, STUDIO = {"viewer-ios", "viewer-tv", "viewer-mac"}, {"studio-ios", "studio-mac"}


def pull(title="fix: x", en="Playback is faster.", ar=AR, files=("Packages/AUNFeatures/Sources/AUNFeatures/A.swift",), extra="",
         number=1, sha="a"):
    return {"number": number, "title": title, "body": f"Text\r\n\r\nRelease note: {en}\r\nRelease note (ar): {ar}\r\n{extra}",
            "files": [{"path": f} for f in files], "mergeCommit": {"oid": sha}}


class Check(unittest.TestCase):
    def test_accepts(self):
        for body in (pull()["body"], "Release note: none", "Release note: None — review frames only.",
                     "Release note: none (CI only).", pull(extra="Release note apps: viewer, studio-mac, tv")["body"]):
            self.assertEqual(notes.problems(body), [], body)

    def test_refuses(self):
        for body in ("No note", "Release note: Faster.", "Release note: none\nRelease note (ar): شيء",
                     "<!-- Release note: none -->", pull(ar="صار 10 مرات")["body"], pull(ar="استوديو Mac")["body"],
                     pull(en="x" * 4001)["body"], pull(ar="ب" * 2001)["body"], pull(en="Faster 🎉")["body"],
                     pull(en="a < b")["body"], pull(en="See your library.")["body"], pull(ar="افتح مكتبة")["body"],
                     pull(extra="Release note apps: phone")["body"]):
            self.assertTrue(notes.problems(body), body)
        self.assertFalse(notes.is_none({"en": "None of your drafts are lost."}))


class WhichApp(unittest.TestCase):
    def apps(self, **kwargs):
        return notes.apps_for(pull(**kwargs), FOLDERS)

    def test_folders_follow_the_project(self):
        self.assertIn("Packages/AUNViewerClip/Sources/", FOLDERS["viewer-ios"])
        self.assertNotIn("Packages/AUNViewerClip/Sources/", FOLDERS["viewer-mac"])
        for app in STUDIO:
            self.assertIn("Packages/AUNBrand/Sources/", FOLDERS[app])
            self.assertNotIn("Packages/AUNFeatures/Sources/", FOLDERS[app])
        for app in VIEWER:
            self.assertIn("Packages/AUNFeatures/Sources/", FOLDERS[app])
            self.assertNotIn("Packages/AUNStudio/Sources/", FOLDERS[app])  # only its tests are in the viewer's scheme

    def test_changed_files(self):
        self.assertEqual(self.apps(), VIEWER)
        self.assertEqual(self.apps(files=["Packages/AUNDesign/Sources/A.swift"]), VIEWER | STUDIO)
        self.assertEqual(self.apps(files=["Apps/ViewerTV/A.swift"]), {"viewer-tv"})
        self.assertEqual(self.apps(files=["Packages/AUNFeatures/Tests/A.swift", "Packages/AUNAdmin/Sources/A.swift"]), set())

    def test_scope(self):
        design = ["Packages/AUNDesign/Sources/A.swift"]
        self.assertEqual(self.apps(title="fix(studio): x"), STUDIO)
        self.assertEqual(self.apps(title="fix(studio-mac): x", files=design), {"studio-mac"})
        self.assertEqual(self.apps(title="fix(mac): x", files=design), {"viewer-mac", "studio-mac"})
        self.assertEqual(self.apps(title="fix(mac): x"), {"viewer-mac"})
        self.assertEqual(self.apps(title="fix(ios, tv)!: x"), {"viewer-ios", "viewer-tv"})
        self.assertEqual(self.apps(title="fix(admin): x", files=design), set())
        self.assertEqual(self.apps(title="fix(live): x"), VIEWER)

    def test_the_apps_line_wins(self):
        self.assertEqual(self.apps(title="fix(studio): x", extra="Release note apps: Viewer-TV, studio"), STUDIO | {"viewer-tv"})


class Compose(unittest.TestCase):
    def compose(self, *pulls):
        return notes.compose(pulls, "viewer-ios", FOLDERS)

    def test_notes(self):
        self.assertEqual(self.compose(), {})
        self.assertEqual(self.compose(pull(en="none"), pull(title="fix(studio): x")), {})
        self.assertEqual(self.compose(pull(), pull()), {"en": "Playback is faster.", "ar": AR})
        self.assertEqual(self.compose(pull(), pull(en="Two."))["en"], "• Playback is faster.\n• Two.")

    def test_whole_notes_that_fit_in_both_languages(self):
        many = self.compose(*(pull(en=f"Note {i}", ar="ب" * 900) for i in range(4)), pull(en="Last", ar="ب"))
        self.assertEqual(many["en"].splitlines(), ["• Note 0", "• Note 1", "• Last"])
        self.assertEqual(len(many["ar"].splitlines()), 3)
        self.assertEqual(self.compose(pull(en="x" * 4000))["en"], "x" * 4000)
        self.assertLessEqual(max(len(t.encode("utf-8")) for t in many.values()), notes.MAX_BYTES)


class Write(unittest.TestCase):
    def test_a_rebuild_starts_from_the_version_before(self):
        before = {"v1.2.4": "v1.2.3-2", "v1.2.3-2": "v1.2.3", "v1.2.3": "v1.2.2"}.__getitem__
        self.assertEqual(notes.previous("v1.2.4", before), "v1.2.3-2")
        self.assertEqual(notes.previous("v1.2.3-2", before), "v1.2.2")

    def test_only_this_release_newest_first_and_the_fallback(self):
        pulls = [pull(en="Old.", sha="z"), pull(en="First.", sha="b"), pull(en="Second.", sha="a"),
                 pull(title="chore: x", files=["project.yml"], sha="b", number=8), {**pull(sha="b", number=9), "body": ""}]

        def run(*args):
            if args[0] == "gh":
                return json.dumps(pulls)
            return "a\nb\n" if args[1] == "rev-list" else "2026-12-21\n"

        with tempfile.TemporaryDirectory() as tmp, mock.patch.object(notes, "run", run):
            store, out = pathlib.Path(tmp), io.StringIO()
            files = [store / app / "metadata" / loc / "release_notes.txt" for app in notes.SCHEMES for loc in notes.LOCALES.values()]
            for file in files:
                file.parent.mkdir(parents=True)
                file.write_text("Fallback\n")
            with contextlib.redirect_stdout(out):
                notes.write("v1", "v2", store)
            self.assertEqual((store / "viewer-tv/metadata/en-US/release_notes.txt").read_text(), "• Second.\n• First.\n")
            self.assertEqual((store / "studio-ios/metadata/ar-SA/release_notes.txt").read_text(), "Fallback\n")
        self.assertIn("#8's release note goes to no app", out.getvalue())
        self.assertIn("#9 has no usable release note", out.getvalue())


if __name__ == "__main__":
    unittest.main()
