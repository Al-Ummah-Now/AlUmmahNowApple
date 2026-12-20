import json
import unittest
from pathlib import Path

from asc_store_info import QUESTIONS, Unanswerable, declaration, differences, editable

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


class EditableTests(unittest.TestCase):
    def test_prefers_the_version_being_prepared(self):
        infos = [{"id": "live", "attributes": {"state": "READY_FOR_DISTRIBUTION"}},
                 {"id": "next", "attributes": {"state": "PREPARE_FOR_SUBMISSION"}}]
        self.assertEqual(editable(infos)["id"], "next")
        self.assertIsNone(editable(infos[:1]))


if __name__ == "__main__":
    unittest.main()
