import json
import pathlib
import plistlib
import tempfile
import unittest

import check_studio_widgets as widgets

TEAM = "TEAM123456"


class Bundles(unittest.TestCase):
    """One iPhone and one Mac build, each with its extension."""

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = pathlib.Path(folder.name)
        self.ios = self.build("StudioIOS.app", "example.studio.qa", "group.example.studio.qa", mac=False)
        self.mac = self.build("StudioMac.app", "example.studio.mac.qa", f"{TEAM}.example.studio.mac.qa", mac=True)

    def build(self, name, app_id, group, mac):
        app = self.root / name
        inside = app / "Contents" if mac else app
        own = inside / "PlugIns" / widgets.NAMES[name]
        self.write(app, mac, app_id, group)
        self.write(own, mac, app_id + ".widgets", group, NSExtension={"NSExtensionPointIdentifier": widgets.POINT})
        return app

    def write(self, bundle, mac, bundle_id, group, version="1.2.3", brand="default", **more):
        inside = bundle / "Contents" if mac else bundle
        resources = inside / "Resources" if mac else inside
        resources.mkdir(parents=True, exist_ok=True)
        (inside / "Info.plist").write_bytes(plistlib.dumps(
            {"CFBundleIdentifier": bundle_id, "CFBundleShortVersionString": version, "CFBundleVersion": "1",
             widgets.KEY: group, **more}))
        (resources / "Brand.json").write_text(json.dumps({"id": brand}))

    def change(self, app, **values):
        path = widgets.contents(widgets.extension(app)) / "Info.plist"
        path.write_bytes(plistlib.dumps({**plistlib.loads(path.read_bytes()), **values}))

    def refused(self, app, words):
        problems = widgets.bundle_problems(app)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn(words, problems[0])

    def test_both_builds_pass(self):
        self.assertEqual(widgets.bundle_problems(self.ios), [])
        self.assertEqual(widgets.bundle_problems(self.mac), [])

    def test_the_qa_suffix_after_the_widgets_part(self):
        self.change(self.ios, CFBundleIdentifier="example.studio.widgets.qa")
        self.refused(self.ios, "app ID")

    def test_another_version_brand_group_or_kind(self):
        self.change(self.mac, CFBundleShortVersionString="1.2.4")
        self.refused(self.mac, "CFBundleShortVersionString")
        self.change(self.mac, CFBundleShortVersionString="1.2.3", AUNWidgetsGroup="other")
        self.refused(self.mac, "AUNWidgetsGroup")
        self.change(self.ios, NSExtension={})
        self.refused(self.ios, widgets.POINT)

    def test_a_mac_group_without_the_team_is_refused(self):
        for app_id, bundle in (("example.studio.mac.qa", self.mac),):
            self.build(bundle.name, app_id, f".{app_id}", mac=True)
            self.refused(bundle, "AUNWidgetsGroup")

    def test_taking_the_extension_out_leaves_nothing(self):
        for app in (self.ios, self.mac):
            self.assertEqual(len(widgets.leftovers(app, {widgets.GROUPS: ["g"]})), 3)
            widgets.remove(app)
            self.assertEqual(widgets.leftovers(app, {}), [])
            self.assertFalse((widgets.contents(app) / "PlugIns").exists())
            self.assertIn("CFBundleIdentifier", widgets.info(app))
            self.assertIn("nothing", widgets.bundle_problems(app)[0])


class Signing(unittest.TestCase):
    def test_both_need_the_group_and_on_the_mac_the_sandbox(self):
        full = {widgets.GROUPS: ["g"], widgets.SANDBOX: True}
        self.assertEqual(widgets.signing_problems("g", full, full, mac=True), [])
        self.assertEqual(len(widgets.signing_problems("g", full, {}, mac=True)), 2)
        self.assertEqual(widgets.signing_problems("g", {widgets.GROUPS: ["g"]}, {widgets.GROUPS: ["g"]}, mac=False), [])
        self.assertEqual(len(widgets.signing_problems("g", {widgets.GROUPS: ["other"]}, full, mac=False)), 1)


if __name__ == "__main__":
    unittest.main()
