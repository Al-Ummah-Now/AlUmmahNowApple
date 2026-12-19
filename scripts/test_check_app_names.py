import pathlib
import plistlib
import tempfile
import unittest

from check_app_names import check


def app(root: pathlib.Path, name: str, info: dict, strings: dict | None = None, mac: bool = True) -> pathlib.Path:
    bundle = root / f"{name}.app"
    base = bundle / "Contents" if mac else bundle
    base.mkdir(parents=True)
    (base / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": name, **info}))
    for language, table in (strings or {}).items():
        lproj = (base / "Resources" if mac else base) / f"{language}.lproj"
        lproj.mkdir(parents=True)
        (lproj / "InfoPlist.strings").write_text("".join(f'"{k}" = "{v}";\n' for k, v in table.items()))
    return bundle


class AppNameTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.dir.name)

    def tearDown(self):
        self.dir.cleanup()

    def test_the_target_name_in_the_menu_bar_fails(self):
        problems = check(app(self.root, "ViewerMac", {"CFBundleName": "ViewerMac", "CFBundleDisplayName": "Ummah Now"}))
        self.assertTrue(any("target name 'ViewerMac'" in p for p in problems), problems)

    def test_the_apps_own_name_passes_in_every_language(self):
        ar = {"CFBundleDisplayName": "الأمة الآن QA", "CFBundleName": "الأمة الآن QA"}
        info = {"CFBundleName": "Ummah Now QA", "CFBundleDisplayName": "Ummah Now QA"}
        self.assertEqual(check(app(self.root, "ViewerMac", info, {"ar": ar})), [])
        self.assertEqual(check(app(self.root, "ViewerIOS", info, {"ar": ar}, mac=False)), [])

    def test_a_language_whose_name_differs_fails(self):
        info = {"CFBundleName": "Studio", "CFBundleDisplayName": "Studio"}
        ar = {"CFBundleDisplayName": "الاستوديو", "CFBundleName": "StudioMac"}
        problems = check(app(self.root, "StudioMac", info, {"ar": ar}))
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("ar.lproj", problems[0])


if __name__ == "__main__":
    unittest.main()
