import unittest

from asc_testflight import fmt_counts, tester_counts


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


if __name__ == "__main__":
    unittest.main()
