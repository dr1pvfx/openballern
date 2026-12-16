import sqlite3
import unittest
from unittest.mock import Mock, patch

from scripts.world_tiles import pair, solo, spiral, sync


class SoloTests(unittest.TestCase):
    def setUp(self):
        self.host = sqlite3.connect(":memory:")
        self.helper = sqlite3.connect(":memory:")
        self.addCleanup(self.host.close)
        self.addCleanup(self.helper.close)
        self.origin = (5, 6)
        plan = pair.assignment(self.origin, 0, [(14, 14), (3, 5)])
        pair.configure(self.host, plan, False)
        pair.configure(self.helper, plan, True)
        spiral.save(self.helper, (None, 14, 14), b"scene", True)
        for i in [0, 1, 3, 4]:
            spiral.save(self.host, spiral.next_cell(self.origin, i), b"old", False)

    @patch("scripts.world_tiles.solo.queue.valid_result")
    def test_fill_gaps_then_continue_and_skip_imports(self, validate):
        db = self.host
        self.assertEqual(solo.migrate(db, self.helper, [[8, 8], [5, 6], [8, 8]]), 1)
        validate.assert_called_once_with(b"scene", 14, 14)
        self.assertEqual(db.execute("SELECT total,classified FROM progress").fetchone(), (5, 1))
        first = pair.next_job(db, self.origin, 0)
        batch = solo.batch_for(db, self.origin, first)
        self.assertEqual(batch, [(None, 8, 8), (None, 3, 5)])
        for cell in batch:
            spiral.save(db, cell, b"new", False)
        self.assertEqual(db.execute("SELECT cursor FROM progress").fetchone(), (0,))
        gap = pair.next_job(db, self.origin, 0)
        self.assertEqual([c[0] for c in solo.batch_for(db, self.origin, gap)], [2, 5])
        # Drop the second result on pause and reconstruct it from the cursor.
        spiral.save(db, gap, b"new", False)
        self.assertEqual(pair.next_job(db, self.origin, 3)[0], 5)
        with self.assertRaises(ValueError):
            solo.migrate(db, self.helper, [])

    @patch("scripts.world_tiles.solo.queue.valid_result")
    def test_wrong_role_and_rollback(self, _):
        with self.assertRaises(ValueError):
            solo.migrate(self.helper, self.host, [])
        with self.assertRaises(ValueError):
            solo.migrate(self.host, self.helper, [[0, 16384]])
        self.assertEqual(self.host.execute("SELECT count(*) FROM results").fetchone(), (4,))
        self.assertEqual(self.host.execute("SELECT count(*) FROM reserved").fetchone(), (2,))
        self.assertIsNone(self.host.execute("SELECT 1 FROM sqlite_master WHERE name='solo'").fetchone())

    @patch("scripts.world_tiles.sync.ride.pack", return_value=b"tile")
    def test_outbox_fresh_first_failure_and_restart(self, _):
        db = self.host
        sync.setup(db, "https://example.org")
        spiral.save(db, (None, 3, 5), b"new", True)
        publisher = Mock()
        publisher.send.side_effect = TimeoutError
        self.assertFalse(sync.deliver(db, publisher, ""))
        publisher.send.assert_called_once_with(3, 5, b"tile")
        publisher.send.side_effect = None
        self.assertTrue(sync.deliver(db, publisher, ""))
        sync.setup(db, "https://example.org")
        self.assertEqual(db.execute("SELECT count(*),sum(attempts) FROM outbox").fetchone(), (4, 1))
        db.execute("UPDATE outbox SET due=0")
        db.commit()
        self.assertTrue(sync.deliver(db, publisher, ""))
        publisher.send.assert_called_with(3, 5, b"tile")
        with self.assertRaises(ValueError):
            sync.setup(db, "https://other.example.org")

    def test_tls_and_receipts(self):
        for url in ["http://localhost", "https://user@example.com", "https://example.com/a"]:
            with self.assertRaises(ValueError):
                sync.Publisher(dict(origin=url, token="a"*64))
        client = sync.Publisher(dict(origin="https://example.org", token="a"*64))
        client.conn = Mock()
        response = client.conn.getresponse.return_value
        response.status = 302
        response.read.return_value = b"{}"
        with self.assertRaises(RuntimeError):
            client.send(1, 2, b"tile")
        response.status = 200
        with self.assertRaises(ValueError):
            client.send(1, 2, b"tile")
