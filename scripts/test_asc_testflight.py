import contextlib
import io
import pathlib
import tempfile
import unittest

from asc_testflight import fmt_counts, tester_counts, uploaded_builds, what_to_test


class TesterCountTests(unittest.TestCase):
    def test_counts_states_and_invites_without_personal_fields(self):
        testers = [{"attributes": {"state": "INVITED", "inviteType": "EMAIL"}},
                   {"attributes": {"state": "INSTALLED", "inviteType": "EMAIL"}},
                   {"attributes": {"state": "INVITED", "inviteType": "PUBLIC_LINK"}},
                   {"attributes": {}}]
        states, invites = tester_counts(testers)
        self.assertEqual(states, {"INSTALLED": 1, "INVITED": 2, "UNKNOWN": 1})
        self.assertEqual(invites, {"EMAIL": 2, "PUBLIC_LINK": 1, "UNKNOWN": 1})
        self.assertEqual(fmt_counts({}), "none")


class WhatToTest(unittest.TestCase):
    """Against a stand-in for App Store Connect: no network."""

    def setUp(self):
        self.now, self.changes, self.appears, self.refuse = 0, [], {"a.viewer": 0}, 0
        self.localizations = [{"id": "L1", "attributes": {"locale": "en-US", "whatsNew": None}}]

    def request(self, method, path, body=None):
        if method != "GET":
            if self.refuse:
                self.refuse -= 1
                raise RuntimeError("HTTP 409")
            self.changes.append((method, path, body["data"]))
            return {}
        if path.startswith("/v1/apps?"):
            # Apple's filter may also return ids that only start the same
            return {"data": [{"id": b, "attributes": {"bundleId": b}} for b in ("a.viewer.tv", "a.viewer")]}
        if path.startswith("/v1/builds?"):
            app = path.split("filter[app]=")[1].split("&")[0]
            self.assertIn("filter[version]=11800", path)
            return {"data": [{"id": "B1"}] if self.now >= self.appears.get(app, 10**9) else []}
        self.assertTrue(path.startswith("/v1/builds/B1/betaBuildLocalizations"))
        return {"data": self.localizations}

    def run_it(self, builds, wait=600):
        def sleep(seconds):
            self.now += seconds
        with contextlib.redirect_stdout(io.StringIO()):
            return what_to_test(self.request, builds, "11800", wait, lambda: self.now, sleep)

    def test_waits_then_updates_english_and_adds_arabic(self):
        self.appears["a.viewer"] = 180
        self.assertEqual(self.run_it({"a.viewer": "viewer-ios"}), {})
        self.assertEqual(self.now, 180)
        self.assertEqual([c[:2] for c in self.changes], [("PATCH", "/v1/betaBuildLocalizations/L1"), ("POST", "/v1/betaBuildLocalizations")])
        self.assertEqual(self.changes[1][2]["attributes"]["locale"], "ar-SA")
        self.assertEqual(self.changes[1][2]["relationships"]["build"]["data"]["id"], "B1")
        self.assertTrue(all(c[2]["attributes"]["whatsNew"] for c in self.changes))

    def test_stops_at_the_bound_and_names_only_the_missing_build(self):
        left = self.run_it({"a.viewer.tv": "viewer-tv", "a.viewer": "viewer-ios"})
        self.assertEqual(left, {"a.viewer.tv": "the build has not appeared"})
        self.assertEqual((self.now, len(self.changes)), (600, 2))

    def test_a_refusal_is_tried_again(self):
        self.refuse = 1
        self.assertEqual(self.run_it({"a.viewer": "viewer-ios"}), {})
        self.refuse = 99
        self.assertEqual(self.run_it({"a.viewer": "viewer-ios"}), {"a.viewer": "HTTP 409"})

    def test_only_what_was_uploaded(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(uploaded_builds(tmp), {})
            for name in ("ViewerTV-upload.txt", "StudioIOS-qa-upload.txt", "ViewerMac-dry-run.txt"):
                (pathlib.Path(tmp) / name).write_text("x")
            self.assertEqual(sorted(uploaded_builds(tmp).values()), ["studio-ios", "viewer-tv"])
            self.assertEqual(sum(b.endswith(".qa") for b in uploaded_builds(tmp)), 1)


if __name__ == "__main__":
    unittest.main()
