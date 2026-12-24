import json
import unittest
from pathlib import Path
from unittest import mock

import asc_store_info
from asc_store_info import QUESTIONS, Unanswerable, choose, declaration, differences

RATINGS = json.loads((Path(__file__).resolve().parent.parent / "store/apple/age-rating.json").read_text())


class DeclarationTests(unittest.TestCase):
    def test_every_question_has_an_attribute(self):
        asked = {q for group in RATINGS["questions"].values() for q in group}
        self.assertEqual(asked, set(QUESTIONS))

    def test_every_app_maps_without_a_guess(self):
        for name, answers in RATINGS["apps"].items():
            wanted = declaration(answers)
            self.assertEqual(len(wanted), len(QUESTIONS) + 1, name)

    def test_viewer_answers(self):
        wanted = declaration(RATINGS["apps"]["viewer-ios"])
        self.assertIs(wanted["socialMedia"], True)
        self.assertIs(wanted["socialMediaAgeRestricted"], False)
        self.assertEqual(wanted["violenceRealistic"], "INFREQUENT")
        self.assertIs(wanted["healthOrWellnessTopics"], True)
        self.assertEqual(wanted["contests"], "NONE")
        self.assertEqual(wanted["gamblingSimulated"], "NONE")
        self.assertEqual(wanted["ageRatingOverrideV2"], "NONE")
        self.assertNotIn("developerAgeRatingInfoUrl", wanted)

    def test_studio_override(self):
        wanted = declaration(RATINGS["apps"]["studio-ios"])
        self.assertEqual(wanted["ageRatingOverrideV2"], "THIRTEEN_PLUS")
        self.assertIs(wanted["healthOrWellnessTopics"], False)

    def test_yes_to_a_frequency_question_is_not_guessed(self):
        answers = json.loads(json.dumps(RATINGS["apps"]["viewer-tv"]))
        answers["capabilities"]["contests"] = True
        with self.assertRaises(Unanswerable):
            declaration(answers)

    def test_differences_only_changed(self):
        self.assertEqual(differences({"a": 1, "b": "NONE"}, {"a": 1, "b": "INFREQUENT"}), {"b": "INFREQUENT"})

    def test_deprecated_names_read_back_are_the_same_answer(self):
        current = {"violenceRealistic": "INFREQUENT_OR_MILD", "gunsOrOtherWeapons": "FREQUENT_OR_INTENSE"}
        self.assertEqual(differences(current, {"violenceRealistic": "INFREQUENT", "gunsOrOtherWeapons": "FREQUENT"}), {})
        self.assertEqual(differences(current, {"violenceRealistic": "NONE"}), {"violenceRealistic": "NONE"})


def info(state):
    return {"id": state, "attributes": {"state": state}}


class ChooseTests(unittest.TestCase):
    def test_prefers_the_version_being_prepared(self):
        infos = [info("READY_FOR_DISTRIBUTION"), info("PREPARE_FOR_SUBMISSION")]
        self.assertEqual(choose(infos), (infos[1], True))

    def test_a_locked_record_is_read_only_and_beats_the_live_one(self):
        for state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "PENDING_RELEASE", "READY_FOR_REVIEW", "ACCEPTED"):
            infos = [info("READY_FOR_DISTRIBUTION"), info(state)]
            self.assertEqual(choose(infos), (infos[1], False), state)

    def test_only_live_is_read_only(self):
        self.assertEqual(choose([info("READY_FOR_DISTRIBUTION")])[1], False)

    def test_unknown_state_or_no_app_information_fails(self):
        for infos in ([info("SOMETHING_NEW"), info("PREPARE_FOR_SUBMISSION")], [info(None)], []):
            with self.assertRaises(RuntimeError):
                choose(infos)


class SyncTests(unittest.TestCase):
    """sync() against a record that only answers GETs unless it is editable."""

    def sync(self, state, stale=False, dry_run=False, error=None):
        answers = RATINGS["apps"]["viewer-ios"]
        attributes = declaration(answers) | ({"violenceRealistic": "NONE"} if stale else {})
        record = info(state) | {"relationships": {
            k: {"data": {"id": answers[k]}} for k in ("primaryCategory", "secondaryCategory")}}
        self.sent = []

        def call(method, path, jwt, body=None):
            if error:
                raise RuntimeError(error)
            if method != "GET":
                self.sent.append(path)
                attributes.update(body["data"]["attributes"])
                return {}
            if "ageRatingDeclaration" in path:
                return {"data": {"id": "rating", "attributes": dict(attributes)}}
            return {"data": [] if "territory" in path else record}

        with mock.patch.object(asc_store_info, "call", call), \
                mock.patch.object(asc_store_info, "get_all", lambda path, jwt: [record]):
            lines, ok = asc_store_info.sync("viewer-ios", answers, "42", "jwt", dry_run)
        return "\n".join(lines), ok

    def test_locked_and_matching_is_a_notice(self):
        text, ok = self.sync("WAITING_FOR_REVIEW")
        self.assertTrue(ok)
        self.assertNotIn("::error", text)
        self.assertIn("::notice title=viewer-ios: category and age rating not updated::", text)
        self.assertIn("WAITING_FOR_REVIEW", text)
        # The run summary leaves out the workflow commands, so the skip is said there too.
        self.assertIn("not updated", "\n".join(x for x in text.splitlines() if not x.startswith("::")))
        self.assertEqual(self.sent, [])

    def test_locked_with_other_answers_is_an_error_and_sends_nothing(self):
        text, ok = self.sync("WAITING_FOR_REVIEW", stale=True)
        self.assertFalse(ok)
        self.assertIn("::error", text)
        self.assertIn("violenceRealistic", text)
        self.assertEqual(self.sent, [])

    def test_editable_is_set_as_before(self):
        text, ok = self.sync("PREPARE_FOR_SUBMISSION", stale=True)
        self.assertTrue(ok)
        self.assertEqual(self.sent, ["/v1/ageRatingDeclarations/rating"])
        self.assertNotIn("not updated", text)

    def test_dry_run_sends_nothing(self):
        _, ok = self.sync("PREPARE_FOR_SUBMISSION", stale=True, dry_run=True)
        self.assertTrue(ok)
        self.assertEqual(self.sent, [])

    def test_api_error_on_a_locked_record_is_raised(self):
        with self.assertRaises(RuntimeError):
            self.sync("WAITING_FOR_REVIEW", error="HTTP 500")


if __name__ == "__main__":
    unittest.main()
