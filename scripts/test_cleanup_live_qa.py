from datetime import datetime, timedelta, timezone
import unittest

from cleanup_live_qa import CleanupProgress, MAX_VIDEOS, QAHTTPError, sweep


class CleanupTests(unittest.TestCase):
    def test_sweep_preserves_other_runs_and_only_purges_eligible_owned_rows(self):
        now = datetime.now(timezone.utc)
        old = (now - timedelta(hours=3)).isoformat()
        new = now.isoformat()
        writes = []

        def request(path, channel=None, params=None, data=None):
            if channel is None:
                return {"data": [{"role": "editor", "id": "other"}, {"role": "owner", "id": "own"}]}
            self.assertEqual(channel, "own")
            if data:
                writes.append((path.split("-")[-1], data["videoIds"]))
                return {"summary": {"succeeded": len(data["videoIds"]), "failed": 0}}
            if path.endswith("/deleted"):
                return {"result": {"items": [
                    {"id": "current", "title": "E2E Native 123-1 upload 1", "deletedAt": new, "status": "deleted"},
                    {"id": "trash", "title": "E2E Native old", "deletedAt": old, "status": "deleted"},
                    {"id": "queued", "title": "E2E Native old", "deletedAt": old, "status": "queued"},
                ]}}
            if "cursor" in params:
                return {"result": {"items": [{"id": "stale", "title": "E2E Native old", "dateCreated": old}]}}
            return {"result": {"cursor": "next", "items": [
                {"id": "current", "title": "E2E Native 123-1 upload 1", "dateCreated": new},
                {"id": "concurrent", "title": "E2E Native 123-10 upload 1", "dateCreated": new},
                {"id": "unrelated", "title": "My E2E Native video", "dateCreated": old},
                {"id": "unknown-age", "title": "E2E Native old", "dateCreated": None},
            ]}}

        self.assertEqual(sweep(request, "123-1", now), 3)
        self.assertEqual(writes, [("delete", ["current", "stale"]), ("purge", ["current", "stale", "trash"])])

    def test_invalid_batches_fail_before_any_request(self):
        def request(*args, **kwargs):
            self.fail("Invalid batches must not make requests")
        now = datetime.now(timezone.utc)
        for batch in ("", "bad"):
            with self.subTest(batch=batch), self.assertRaises(ValueError):
                sweep(request, batch, now)

    def test_reports_stage_and_http_status_without_request_details(self):
        progress = CleanupProgress()
        def request(path, *args, **kwargs):
            if path == "/api/channels/access":
                return {"data": [{"id": "own", "role": "owner"}]}
            raise QAHTTPError(403)
        with self.assertRaises(QAHTTPError) as failure:
            sweep(request, "123-1", datetime.now(timezone.utc), progress)
        self.assertEqual(progress.failure_message(failure.exception), "Native upload cleanup failed at collect (QAHTTPError, HTTP 403).")
        self.assertEqual(progress.failure_message(ValueError("private payload")), "Native upload cleanup failed at collect (ValueError).")

    def test_caps_mutations_and_surfaces_partial_failure(self):
        def request(path, channel=None, params=None, data=None):
            if channel is None:
                return {"data": [{"role": "owner", "id": "own"}]}
            if data:
                self.assertEqual(len(data["videoIds"]), MAX_VIDEOS)
                return {"summary": {"succeeded": MAX_VIDEOS - 1, "failed": 1}}
            return {"result": {"items": [
                {"id": str(i), "title": "E2E Native 123-1 upload clip"} for i in range(MAX_VIDEOS + 10)
            ]}}
        with self.assertRaisesRegex(RuntimeError, "Partial bulk delete"):
            sweep(request, "123-1", datetime.now(timezone.utc))
