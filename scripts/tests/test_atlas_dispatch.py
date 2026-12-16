import sqlite3
import unittest
from unittest.mock import Mock

from scripts.world_tiles import dispatch, spiral, sync


class AtlasDispatchTests(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        spiral.init(self.db, (10, 10))
        self.db.execute("CREATE TABLE reserved(x,y,seq)")
        sync.setup(self.db, "https://example.org")
        dispatch.setup(self.db)

    def test_priority_and_delivery(self):
        db = self.db
        with db:
            db.execute("INSERT INTO reserved VALUES(8,3,1)")
        dispatch.refresh(db, [[8, 3], [7, 2], [6, 1]])
        self.assertEqual(dispatch.batch(db), [(None, 8, 3), (None, 7, 2)])
        for cell in dispatch.batch(db):
            spiral.save(db, cell, b"example", True, requested=True)
        self.assertEqual(dispatch.batch(db), [(None, 6, 1)])
        self.assertFalse(db.execute("SELECT * FROM reserved").fetchone())
        self.assertEqual(db.execute("SELECT count(*) FROM outbox").fetchone()[0], 2)
        self.assertEqual(db.execute("SELECT cursor,total FROM progress").fetchone(), (0, 2))

    def test_retry_reorder_and_deletion(self):
        db = self.db
        dispatch.refresh(db, [[1, 2], [3, 4]])
        dispatch.retry(db, (None, 1, 2))
        dispatch.refresh(db, [[1, 2], [5, 6], [3, 4]])
        for invalid in [None, [[False, 1]], [[0, 16384]], [[1, 2]] * 513]:
            with self.assertRaises(ValueError):
                dispatch.refresh(db, invalid)
        self.assertEqual(dispatch.batch(db), [(None, 5, 6), (None, 3, 4)])
        dispatch.refresh(db, [])
        self.assertFalse(dispatch.batch(db))

    def test_poll(self):
        writer = sync.Publisher(dict(origin="https://example.org", token="a" * 64))
        writer.conn = Mock()
        res = writer.conn.getresponse.return_value
        res.status, res.read.return_value = 200, b"[[1,2]]"
        self.assertEqual(writer.jobs(), [[1, 2]])
        writer.conn.request.assert_called_once_with("GET", "/v1/atlas-jobs",
                                                    headers={"Authorization": "Bearer " + "a" * 64})
        res.status = 302
        with self.assertRaises(RuntimeError):
            writer.jobs()

    def test_activity_separates_spiral_requests_and_local_reservations(self):
        activity = sync.Activity()
        batch = [(0, 10, 10), (1, 11, 10)]
        queued = spiral.upcoming(self.db, (10, 10), batch)
        self.assertEqual([row[0] for row in queued], [2, 3, 4, 5])
        activity.update(batch, queued)
        self.assertEqual(activity.snapshot["active"], [(10, 10), (11, 10)])
        self.assertEqual(len(activity.snapshot["queued"]), 4)
        activity.update(batch[1:], queued)
        self.assertEqual(activity.snapshot["active"], [(11, 10)])
        reserved = [(None, 42, 43)]
        self.assertEqual(spiral.upcoming(self.db, (10, 10), reserved), [])
        activity.update(reserved)
        self.assertEqual(activity.snapshot, {})
        activity.update(reserved, requested=True)
        self.assertEqual(activity.snapshot, {"requested": [(42, 43)]})
        activity.update()
        self.assertEqual(activity.snapshot, {})

    def test_writer_reports_activity(self):
        writer = sync.Publisher(dict(origin="https://example.org", token="a" * 64))
        writer.conn = Mock()
        res = writer.conn.getresponse.return_value
        res.status = 204
        writer.report({"active": [(1, 2)]})
        writer.conn.request.assert_called_once_with("POST", "/v1/atlas-status", '{"active": [[1, 2]]}', {
            "Authorization": "Bearer " + "a" * 64, "Content-Type": "application/json",
        })
        res.status = 503
        with self.assertRaises(RuntimeError):
            writer.report({})
