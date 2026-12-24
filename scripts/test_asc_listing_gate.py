import contextlib
import io
import json
import os
import tempfile
import unittest
import urllib.error
from pathlib import Path
from unittest import mock

import asc_listing_gate as gate
from asc_listing_gate import EDITABLE, LIVE, LOCKED, UnknownState, decide

# Every value of Apple's AppVersionState (App Store Connect API 4.6).
DOCUMENTED = {
    "ACCEPTED", "DEVELOPER_REJECTED", "IN_REVIEW", "INVALID_BINARY", "METADATA_REJECTED", "PENDING_APPLE_RELEASE",
    "PENDING_DEVELOPER_RELEASE", "PREPARE_FOR_SUBMISSION", "PROCESSING_FOR_DISTRIBUTION", "READY_FOR_DISTRIBUTION",
    "READY_FOR_REVIEW", "REJECTED", "REPLACED_WITH_NEW_VERSION", "WAITING_FOR_EXPORT_COMPLIANCE", "WAITING_FOR_REVIEW",
}


def version(number, state):
    return {"id": number, "attributes": {"versionString": number, "appVersionState": state}}


class DecideTests(unittest.TestCase):
    def test_every_documented_state_is_in_exactly_one_group(self):
        self.assertEqual(EDITABLE | LOCKED | LIVE, DOCUMENTED)
        self.assertEqual(len(EDITABLE) + len(LOCKED) + len(LIVE), len(DOCUMENTED))

    def test_editable_states_upload(self):
        for state in ("PREPARE_FOR_SUBMISSION", "REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED", "INVALID_BINARY"):
            self.assertTrue(decide([version("0.1.25", state)]).upload, state)

    def test_locked_states_skip_and_name_the_version(self):
        for state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE",
                      "PROCESSING_FOR_DISTRIBUTION", "READY_FOR_REVIEW", "ACCEPTED", "WAITING_FOR_EXPORT_COMPLIANCE"):
            decision = decide([version("0.1.25", state)])
            self.assertFalse(decision.upload, state)
            self.assertEqual((decision.version, decision.state), ("0.1.25", state))

    def test_no_version_uploads(self):
        self.assertTrue(decide([]).upload)

    def test_only_live_versions_upload(self):
        self.assertTrue(decide([version("1.1.0", "READY_FOR_DISTRIBUTION"),
                                version("1.0.0", "REPLACED_WITH_NEW_VERSION")]).upload)

    def test_live_version_does_not_hide_a_locked_one(self):
        versions = [version("1.1.0", "READY_FOR_DISTRIBUTION"), version("1.2.0", "IN_REVIEW")]
        self.assertEqual(decide(versions).state, "IN_REVIEW")
        self.assertEqual(decide(versions[::-1]).state, "IN_REVIEW")

    def test_newest_open_version_decides_by_number_not_text(self):
        versions = [version("0.1.9", "PREPARE_FOR_SUBMISSION"), version("0.1.10", "WAITING_FOR_REVIEW")]
        self.assertFalse(decide(versions).upload)
        versions = [version("0.1.9", "PROCESSING_FOR_DISTRIBUTION"), version("0.1.10", "PREPARE_FOR_SUBMISSION")]
        self.assertTrue(decide(versions).upload)

    def test_unknown_or_missing_state_fails_even_beside_an_editable_version(self):
        for state in ("SOMETHING_NEW", None, ""):
            with self.assertRaises(UnknownState):
                decide([version("0.1.27", "PREPARE_FOR_SUBMISSION"), version("0.1.26", state)])


class MainTests(unittest.TestCase):
    """The step as the release job runs it: exit code, `run` output, notice and run summary."""

    def run_gate(self, versions, *args, secrets=True, apps=("net.alummahnow.viewer",)):
        def get_all(path, jwt):
            self.paths.append(path)
            if path.startswith("/v1/apps?"):
                return [{"id": "42", "attributes": {"bundleId": b}} for b in apps]
            if isinstance(versions, list):
                return versions
            raise versions

        self.paths = []
        with tempfile.TemporaryDirectory() as tmp:
            files = {k: str(Path(tmp, k)) for k in ("GITHUB_OUTPUT", "GITHUB_STEP_SUMMARY")}
            env = {k: "x" if secrets else "" for k in ("ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8")} | files
            out = io.StringIO()
            with mock.patch.dict(os.environ, env), mock.patch.object(gate, "get_all", get_all), \
                    mock.patch.object(gate, "token", lambda *a: "jwt"), mock.patch.object(gate.time, "sleep"), \
                    contextlib.redirect_stdout(out):
                code = gate.main(["viewer-ios", *args])
            read = [Path(f).read_text() if Path(f).exists() else "" for f in files.values()]
        return code, out.getvalue(), *read

    def test_editable_goes_on_without_a_summary_line(self):
        code, out, output, summary = self.run_gate([version("0.1.26", "PREPARE_FOR_SUBMISSION")])
        self.assertEqual((code, output, summary), (0, "run=true\n", ""))
        self.assertIn("filter[platform]=IOS", self.paths[-1])

    def test_locked_is_green_and_says_app_state_and_when(self):
        code, out, output, summary = self.run_gate([version("0.1.25", "WAITING_FOR_REVIEW")])
        self.assertEqual((code, output), (0, ""))
        self.assertIn("::notice title=viewer-ios listing not updated::", out)
        for text in (out, summary):
            self.assertIn("viewer-ios", text)
            self.assertIn("0.1.25 is WAITING_FOR_REVIEW", text)
            self.assertIn("first release after the review ends", text)

    def test_locked_before_the_upload_says_the_pictures_were_not_sent(self):
        code, _, output, summary = self.run_gate([version("0.1.25", "IN_REVIEW")], "--before-upload")
        self.assertEqual((code, output), (0, ""))
        self.assertIn("while the pictures were being made", summary)

    def test_unknown_state_is_red(self):
        code, out, output, _ = self.run_gate([version("0.1.25", "SOMETHING_NEW")])
        self.assertEqual((code, output), (1, ""))
        self.assertIn("::error", out)
        self.assertIn("SOMETHING_NEW", out)

    def test_api_failures_are_red(self):
        for error in (urllib.error.HTTPError("u", 403, "Forbidden", {}, io.BytesIO()),
                      urllib.error.HTTPError("u", 503, "Unavailable", {}, io.BytesIO()),
                      urllib.error.URLError("no route"), TimeoutError("timed out"),
                      json.JSONDecodeError("bad", "", 0)):
            code, out, output, summary = self.run_gate(error)
            self.assertEqual((code, output, summary), (1, "", ""), error)
            self.assertIn("::error", out)

    def test_a_passing_outage_is_asked_again_but_a_refusal_is_not(self):
        self.run_gate(urllib.error.HTTPError("u", 503, "Unavailable", {}, io.BytesIO()))
        self.assertEqual(sum("appStoreVersions" in p for p in self.paths), 3)
        self.run_gate(urllib.error.HTTPError("u", 403, "Forbidden", {}, io.BytesIO()))
        self.assertEqual(sum("appStoreVersions" in p for p in self.paths), 1)

    def test_missing_app_record_is_red(self):
        code, out, output, _ = self.run_gate([], apps=("net.alummahnow.viewer.tv",))
        self.assertEqual((code, output), (1, ""))
        self.assertIn("net.alummahnow.viewer", out)

    def test_missing_secrets_skip_with_a_notice(self):
        code, out, output, summary = self.run_gate([], secrets=False)
        self.assertEqual((code, output), (0, ""))
        self.assertIn("ASC_KEY_ID", out)
        self.assertIn("viewer-ios", summary)


if __name__ == "__main__":
    unittest.main()
