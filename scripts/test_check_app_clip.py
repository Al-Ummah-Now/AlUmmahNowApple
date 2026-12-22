import json
import pathlib
import plistlib
import tempfile
import unittest

import check_app_clip as clip


class Bundle(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.app = pathlib.Path(folder.name) / "ViewerIOS.app"
        self.clip = self.app / "AppClips/ViewerClip.app"
        self.write(self.app, "example.viewer.qa")
        self.write(self.clip, "example.viewer.qa.clip", NSAppClip={})

    def write(self, app, bundle_id, version="1.2.3", build="1020300", brand="default", **more):
        app.mkdir(parents=True, exist_ok=True)
        (app / "Info.plist").write_bytes(plistlib.dumps(
            {"CFBundleIdentifier": bundle_id, "CFBundleShortVersionString": version, "CFBundleVersion": build, **more}))
        (app / "Brand.json").write_text(json.dumps({"id": brand}))

    def refused(self, words):
        problems = clip.bundle_problems(self.app)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn(words, problems[0])

    def test_a_clip_of_its_app_passes(self):
        self.assertEqual(clip.bundle_problems(self.app), [])

    def test_no_clip(self):
        self.clip.rename(self.app / "ViewerClip.app")
        self.refused("AppClips has nothing")

    def test_the_qa_suffix_after_the_clips_part(self):
        self.write(self.clip, "example.viewer.clip.qa", NSAppClip={})
        self.refused("app ID")

    def test_another_version_or_build(self):
        self.write(self.clip, "example.viewer.qa.clip", version="1.2.4", NSAppClip={})
        self.refused("CFBundleShortVersionString")
        self.write(self.clip, "example.viewer.qa.clip", build="1", NSAppClip={})
        self.refused("CFBundleVersion")

    def test_another_brand(self):
        self.write(self.clip, "example.viewer.qa.clip", brand="other", NSAppClip={})
        self.refused("brand")

    def test_too_large(self):
        with open(self.clip / "ViewerClip", "wb") as f:
            f.truncate(clip.MAX_BYTES)
        self.refused("over the limit")


class Signing(unittest.TestCase):
    def setUp(self):
        self.app = {clip.DOMAINS: ["applinks:v.example", "appclips:v.example"], clip.CLIPS: ["TEAM123456.example.viewer.clip"]}
        self.clip = {clip.ON_DEMAND: True, clip.PARENTS: ["TEAM123456.example.viewer"], clip.DOMAINS: ["appclips:v.example"]}

    def problems(self, exported=True):
        return clip.signing_problems("example.viewer", self.app, "example.viewer.clip", self.clip, exported)

    def test_tied_to_each_other(self):
        self.assertEqual(self.problems(), [])

    def test_a_clip_signed_without_entitlements_is_refused(self):
        self.clip = {}
        self.assertEqual(len(self.problems(exported=False)), 3)

    def test_a_parent_without_the_teams_prefix_is_refused(self):
        self.clip[clip.PARENTS] = ["example.viewer"]
        self.assertEqual(len(self.problems(exported=False)), 1)

    def test_only_an_exported_app_names_its_clip(self):
        del self.app[clip.CLIPS]
        self.assertEqual(self.problems(exported=False), [])
        self.assertEqual(len(self.problems()), 1)


if __name__ == "__main__":
    unittest.main()
