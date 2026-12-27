"""The QA read check covers every read of the services: python3 -B -m unittest discover -s scripts -p 'test_*.py'."""
import unittest
import unittest.mock

import qa_read_check
import qa_reads

SERVICE = """
public protocol Reading { func list() async throws -> [Int] }
public struct NativeThings: Reading {
    private func ask() async throws {}
    public func list() async throws -> [Int] { [] }
    func one(
        _ id: String
    ) async throws -> Int { 1 }
    static func path(_ id: String) -> String { id }
}
struct FixtureThings: Reading { }
extension FixtureThings {
    func list() async throws -> [Int] { [] }
}
"""
CHECK = 'await list("NativeThings.list") { try await things.list() }\nawait read("NativeThings.one") { 1 }\n'


class QAReads(unittest.TestCase):
    def test_every_read_is_checked_or_has_a_reason(self):
        self.assertEqual([], qa_reads.problems(qa_reads.calls(), qa_reads.checked(), qa_reads.NOT_CHECKED))

    def test_finds_the_calls_of_a_service_only(self):
        self.assertEqual({"NativeThings": {"list", "one"}}, qa_reads.calls([SERVICE]))

    def test_a_name_without_its_call_does_not_count(self):
        self.assertEqual({"NativeThings": {"list"}}, qa_reads.checked(CHECK))

    def test_a_new_call_is_a_problem_until_it_has_a_place(self):
        offered, asked = qa_reads.calls([SERVICE]), qa_reads.checked(CHECK)
        self.assertEqual(1, len(qa_reads.problems(offered, asked, {})))
        self.assertEqual([], qa_reads.problems(offered, asked, {"writes": {"NativeThings": "one"}}))
        self.assertEqual(1, len(qa_reads.problems(offered, asked, {"writes": {"NativeThings": "one gone"}})))


class QAReadCheck(unittest.TestCase):
    def test_signs_in_to_qa_only(self):
        site, clients, callbacks = qa_read_check.settings()
        self.assertIn(".qa.", site)
        for _, app in qa_read_check.ACCOUNTS.values():
            self.assertTrue(clients[app] and callbacks[app])

    def test_takes_the_secrets_out_of_the_output(self):
        self.assertEqual("a *** b ***", qa_read_check.without("a pass b token", ["pass", "token"]))

    def test_does_not_run_without_the_password(self):
        with unittest.mock.patch.dict("os.environ", {"QA_SEED_PASSWORD": ""}):
            self.assertEqual(1, qa_read_check.main(["false"]))


if __name__ == "__main__":
    unittest.main()
