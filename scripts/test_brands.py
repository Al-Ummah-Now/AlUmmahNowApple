#!/usr/bin/env python3
"""Tests of scripts/brands.py: Al Ummah Now's build settings never change, and the checks refuse what they must."""
import pathlib
import re
import unittest

import brands


def settings(brand_id: str, config: str) -> dict:
    text = brands.xcconfig(brand_id, config).replace("$(SLASH)", "/")
    return dict(re.findall(r"^(\w+) = (.*)$", text, re.M))


class Default(unittest.TestCase):
    """App IDs, links and sign-in as they were before there were brands. An update that changes one of these signs people
    out, loses downloads or breaks links, so it must not pass as a brand edit."""

    def test_release(self):
        s = settings("default", "Prod")
        self.assertEqual(
            {k: v for k, v in s.items() if k.endswith("BUNDLE_ID")},
            {"AUN_VIEWER_BUNDLE_ID": "net.alummahnow.viewer", "AUN_VIEWER_CLIP_BUNDLE_ID": "net.alummahnow.viewer.clip",
             "AUN_VIEWER_TV_BUNDLE_ID": "net.alummahnow.viewer.tv", "AUN_VIEWER_MAC_BUNDLE_ID": "net.alummahnow.viewer.mac",
             "AUN_STUDIO_BUNDLE_ID": "net.alummahnow.studio", "AUN_STUDIO_MAC_BUNDLE_ID": "net.alummahnow.studio.mac",
             "AUN_STUDIO_WIDGETS_BUNDLE_ID": "net.alummahnow.studio.widgets",
             "AUN_STUDIO_MAC_WIDGETS_BUNDLE_ID": "net.alummahnow.studio.mac.widgets"})
        self.assertEqual(s["AUN_API_BASE_URL"], "https://videos.api.alummahnow.net")
        self.assertEqual(s["AUN_ADMIN_API_BASE_URL"], "https://admin.api.alummahnow.net")
        self.assertEqual(s["AUN_AUTH_ISSUER"], "https://auth.alummahnow.net")
        self.assertEqual((s["AUN_LINK_HOST"], s["AUN_SHORT_LINK_HOST"]), ("videos.alummahnow.net", "alummahnow.link"))
        self.assertEqual(s["AUN_PASSKEY_RP_DOMAIN"], "alummahnow.net")
        self.assertEqual(s["AUN_VIEWER_CLIENT_ID_IOS"], "567a2cbc-dab8-4d5c-9437-a9e61c7120f5")
        self.assertEqual((s["AUN_VIEWER_NAME"], s["AUN_STUDIO_NAME"]), ("Ummah Now", "Studio"))

    def test_qa(self):
        s = settings("default", "QA")
        self.assertEqual(s["AUN_API_BASE_URL"], "https://videos.api.qa.alummahnow.net")
        self.assertEqual((s["AUN_LINK_HOST"], s["AUN_SHORT_LINK_HOST"]), ("videos.qa.alummahnow.net", "qa.alummahnow.link"))
        self.assertEqual(s["AUN_PASSKEY_RP_DOMAIN"], "qa.alummahnow.net")
        # The App Clip belongs to net.alummahnow.viewer.qa, so its app ID starts with that one.
        self.assertEqual(s["AUN_VIEWER_CLIP_BUNDLE_ID"], "net.alummahnow.viewer.qa.clip")
        # So do the widget extensions of the Studio apps.
        self.assertEqual(s["AUN_STUDIO_WIDGETS_BUNDLE_ID"], "net.alummahnow.studio.qa.widgets")
        self.assertEqual(s["AUN_STUDIO_MAC_WIDGETS_BUNDLE_ID"], "net.alummahnow.studio.mac.qa.widgets")


class Brands(unittest.TestCase):
    def test_a_clip_that_is_not_the_viewers_is_refused(self):
        entry = {"id": "x", "apps": {"apple": {"viewer": "example.viewer", "viewerClip": "example.clip"}}}
        with self.assertRaises(brands.BrandError):
            brands.clip_app_id({"qaAppIdSuffix": ".qa"}, entry, True)

    def test_no_value_is_shared_between_brands(self):
        ids = brands.brand_ids()
        self.assertIn("testbrand", ids)
        for config in brands.CONFIGS:
            every = [v for b in ids for v in settings(b, config).values()]
            self.assertEqual(len(every), len(set(every)) + same_names(ids, config))

    def test_icons_are_the_brands_own(self):
        own = {p.read_bytes() for p in (brands.BRANDS / "default/assets").rglob("*.png") if "Front" not in str(p)}
        for brand_id in brands.brand_ids():
            assets = brands.BRANDS / brand_id / "assets"
            self.assertEqual({p.stem for p in assets.glob("*.xcassets")}, set(brands.TARGET_APPS))
            if brand_id != "default":
                for icon in assets.rglob("*.png"):
                    self.assertNotIn(icon.read_bytes(), own, icon)

    def test_the_admin_app_lists_the_platforms_brands_only(self):
        self.assertEqual([b["brand"]["id"] for b in brands.admin_brands()], [b["id"] for b in brands.platform()["brands"]])

    def test_the_admin_app_has_the_platforms_ids(self):
        shared = brands.platform()["sharedApps"]
        swift = (brands.ROOT / "Packages/AUNCoreBridge/Sources/AUNCoreBridge/Admin/AdminBrands.swift").read_text()
        self.assertIn(f'bundleID = "{shared["apple"]["admin"]}"', swift)
        self.assertIn(f'urlScheme = "{shared["urlSchemes"]["admin"]}"', swift)


def same_names(ids: list[str], config: str) -> int:
    """A brand may use one Arabic name on the Home Screen and in its strings."""
    return sum(len(v) - len(set(v)) for v in (list(settings(b, config).values()) for b in ids))


class Scan(unittest.TestCase):
    def scan(self, path: str, line: str) -> list[str]:
        return brands.scan(path, line, brands.brand_words())

    def test_a_name_domain_or_app_id_is_refused(self):
        for line in ('let a = "Al Ummah Now"', 'let a = "الأمة الآن"', 'URL(string: "https://videos.alummahnow.net")',
                     'let id = "net.alummahnow.viewer"', 'let s = "alummahnow-studio"', 'let u = "AlUmmahNow-Viewer-iOS"',
                     'let a = "Nimbus Video"', 'let h = "qa.nimbus-video.example"'):
            self.assertTrue(self.scan("Packages/X/Sources/X/A.swift", line), line)
        self.assertTrue(self.scan("project.yml", "PRODUCT_BUNDLE_IDENTIFIER: net.alummahnow.viewer"))

    def test_comments_and_the_platforms_repositories_pass(self):
        for line in ("/// Al Ummah Now's own", "let a = 1  // alummahnow.net", 'package: "AlUmmahNowCore"',
                     'let a = AppBrand.current.name.en'):
            self.assertEqual(self.scan("Packages/X/Sources/X/A.swift", line), [], line)

    def test_arabic_letters_are_never_joined_to_the_name(self):
        path = "Packages/AUNDesign/Sources/AUNDesign/Resources/ar.lproj/Localizable.strings"
        for text in ("ل{brand}", "لـ{brand}", "ب{brand}", "و{brand}"):
            self.assertTrue(self.scan(path, f'"a" = "{text}";'), text)
        for text in ("في {brand}", "فريق {brand}، ثم", "{brand}."):
            self.assertEqual(self.scan(path, f'"a" = "{text}";'), [], text)


if __name__ == "__main__":
    unittest.main()
