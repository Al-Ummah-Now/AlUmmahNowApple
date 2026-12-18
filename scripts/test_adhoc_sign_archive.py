import os
import tempfile
import unittest

from adhoc_sign_archive import bundles_innermost_first, expand, expand_plist, targets


class ExpandTests(unittest.TestCase):
    def test_expands_both_spellings_and_nested_settings(self):
        settings = {"HOST": "$(ENV).example.net", "ENV": "qa"}
        self.assertEqual(expand("applinks:$(HOST) ${ENV}", settings), "applinks:qa.example.net qa")

    def test_unknown_setting_is_an_error_in_entitlements(self):
        with self.assertRaises(KeyError):
            expand_plist({"k": ["applinks:$(MISSING)"]}, {})

    def test_unknown_setting_is_empty_in_paths_like_xcode(self):
        self.assertEqual(expand("Apps/X/X$(VARIANT).entitlements", {}, strict=False), "Apps/X/X.entitlements")

    def test_plist_keeps_non_strings(self):
        self.assertEqual(expand_plist({"a": True, "b": ["$(H)"]}, {"H": "h"}), {"a": True, "b": ["h"]})


class BundleTests(unittest.TestCase):
    def test_innermost_first_and_app_last(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = os.path.join(tmp, "A.app")
            for d in ("Frameworks/F.framework", "PlugIns/E.appex/Frameworks/G.framework", "Clips/C.app"):
                os.makedirs(os.path.join(app, d))
            open(os.path.join(app, "Frameworks", "libx.dylib"), "w").close()
            order = [os.path.relpath(p, tmp) for p in bundles_innermost_first(app)]
            self.assertEqual(order[-1], "A.app")
            self.assertLess(order.index("A.app/PlugIns/E.appex/Frameworks/G.framework"),
                            order.index("A.app/PlugIns/E.appex"))
            self.assertEqual(len(order), 6)

    def test_targets_keep_apps_with_their_entitlements(self):
        settings = [
            {"buildSettings": {"FULL_PRODUCT_NAME": "V.app", "SRCROOT": "/r",
                               "CODE_SIGN_ENTITLEMENTS": "Apps/V/V$(VARIANT).entitlements",
                               "ENABLE_HARDENED_RUNTIME": "YES"}},
            {"buildSettings": {"FULL_PRODUCT_NAME": "Pkg.o", "SRCROOT": "/r"}},
            {"buildSettings": {"FULL_PRODUCT_NAME": "T.app", "SRCROOT": "/r", "CODE_SIGN_ENTITLEMENTS": ""}},
        ]
        found = targets(settings)
        self.assertEqual(sorted(found), ["T.app", "V.app"])
        self.assertEqual(found["V.app"][:2], ("/r/Apps/V/V.entitlements", True))
        self.assertEqual(found["T.app"][:2], (None, False))


if __name__ == "__main__":
    unittest.main()
