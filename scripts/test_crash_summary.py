import json
import unittest

from crash_summary import summary


class CrashSummaryTests(unittest.TestCase):
    def report(self, **body):
        return json.dumps({"app_name": "ViewerIOS"}) + "\n" + json.dumps(body)

    def test_names_the_reason_and_the_crashed_thread(self):
        lines = summary(
            self.report(
                exception={"type": "EXC_BREAKPOINT", "signal": "SIGTRAP"},
                asi={"libswiftCore.dylib": ["Fatal error: no file"]},
                usedImages=[{"name": "ViewerIOS", "path": "/Users/someone/ViewerIOS"}],
                threads=[
                    {"frames": [{"imageIndex": 0, "symbol": "idle"}]},
                    {"triggered": True, "queue": "main", "frames": [{"imageIndex": 0, "symbol": "start", "sourceFile": "App.swift", "sourceLine": 7}]},
                ],
            )
        )
        self.assertEqual(
            lines,
            ["exception: EXC_BREAKPOINT SIGTRAP", "libswiftCore.dylib: Fatal error: no file", "thread main:", "  ViewerIOS start App.swift:7"],
        )

    def test_a_report_without_symbols_still_prints(self):
        lines = summary(self.report(exception={}, threads=[{"triggered": True, "frames": [{"imageOffset": 16, "imageIndex": 9}]}]))
        self.assertEqual(lines[-1], "  ? 0x10")


if __name__ == "__main__":
    unittest.main()
