import argparse
import base64
import collections
import http.server
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import threading
import unittest
import zlib
from unittest.mock import patch


path = Path(__file__).resolve().parents[1] / "review-maps.py"
spec = importlib.util.spec_from_file_location("review_maps", path)
maps = importlib.util.module_from_spec(spec)
spec.loader.exec_module(maps)


class ReviewTest(unittest.TestCase):
    def setUp(self):
        self.tile = {
            "heights": [12.5] * 4225, "objects": [{"kind": "tree", "points": [[0, 0]]}],
            "credit": "untrusted fixture", "x": 400, "y": 550, "style": "game"
        }
        self.pair = {"id": 29, "currentID": 23, "candidate": self.tile, "current": self.tile}
        self.token = "synthetic" * 5
        self.calls = []
        calls = self.calls
        responses = self.responses = collections.deque()

        class Handler(http.server.BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_GET(self):
                raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
                calls.append((self.path, self.headers.get("Authorization"), json.loads(raw) if raw else None))
                status, body = responses.popleft()
                self.send_response(status)
                self.end_headers()
                if body is not None:
                    self.wfile.write(json.dumps(body).encode())

            do_POST = do_GET

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        self.addCleanup(server.server_close)
        thread = threading.Thread(target=server.serve_forever, args=(.01,))
        thread.start()
        self.addCleanup(thread.join)
        self.addCleanup(server.shutdown)
        port = server.server_port
        self.args = argparse.Namespace(server=f"http://127.0.0.1:{port}", port=port,
                                       model="fixture", save=None, vision=False, full=False, bundle=None)
        self.opinion = {"choices": [{"message": {"content": "approve"}}]}

    def test_operator_decides(self):
        self.responses.extend([(200, self.pair), (200, self.opinion), (200, {"ok": True}), (204, None)])
        with tempfile.TemporaryDirectory() as output:
            self.args.save = output
            with patch("builtins.input", return_value="reject"), patch("sys.stdout", new=io.StringIO()):
                maps.review(self.args, self.token)
            file = Path(output) / "pair-29-23.json"
            self.assertEqual(file.stat().st_mode & 0o777, 0o600)
            self.assertEqual(json.loads(file.read_text()), self.pair)
        self.assertEqual(self.calls[0], ("/v1/map-reviews?after=0", "Bearer " + self.token, None))
        path, token, body = self.calls[1]
        self.assertEqual(path, "/v1/chat/completions")
        self.assertIsNone(token)
        self.assertNotIn(self.token, str(body))
        self.assertNotIn(self.tile["credit"], str(body))
        self.assertIn("candidate", str(body))
        self.assertIn("current", str(body))
        self.assertEqual(self.calls[2], ("/v1/map-reviews", "Bearer " + self.token,
                                         {"id": 29, "currentID": 23, "decision": "reject"}))
        self.assertEqual(self.calls[3][0], "/v1/map-reviews?after=29")

    def test_empty_input_never_publishes(self):
        self.responses.extend([(200, self.pair), (200, self.opinion)])
        with patch("builtins.input", return_value=""), patch("sys.stdout", new=io.StringIO()):
            maps.review(self.args, self.token)
        self.assertEqual(len(self.calls), 2)

    def test_photo_and_empty_baseline(self):
        self.responses.append((200, self.opinion))
        self.tile.update(style="realistic", photo=base64.b64encode(bytes(256*256*3)).decode())
        self.pair.update(current=None, currentID=0)
        maps.recommendation(self.pair, "fixture", self.args.port, True, full=True)
        content = self.calls[0][2]["messages"][1]["content"]
        summary = json.loads(content[0]["text"].removeprefix("candidate "))
        self.assertEqual(summary["objects"], self.tile["objects"])
        self.assertEqual(summary["heights"], self.tile["heights"])
        self.assertTrue(content[1]["image_url"]["url"].startswith("data:image/png;base64,iVBOR"))
        self.assertEqual(content[2]["text"], "current null")

    def test_bundled_baseline_keeps_server_id_zero(self):
        with tempfile.TemporaryDirectory() as output:
            self.args.bundle = Path(output)
            path = self.args.bundle / "400-550.map"
            encoder = zlib.compressobj(wbits=-zlib.MAX_WBITS)
            source = dict(self.tile, version=1, credit="Local scenery")
            path.write_bytes(encoder.compress(json.dumps(source).encode()) + encoder.flush())
            self.assertIs(maps.with_bundled_baseline(self.pair, self.args.bundle), self.pair)
            self.pair.update(current=None, currentID=0)
            local = maps.with_bundled_baseline(self.pair, self.args.bundle)
            self.assertEqual(local["current"], source)
            self.tile.update(style="realistic", photo=base64.b64encode(bytes(256*256*3)).decode())
            self.assertIs(maps.with_bundled_baseline(self.pair, self.args.bundle), self.pair)
            path.with_suffix(".jpg").write_bytes(b"synthetic-image")
            self.args.vision = True
            self.responses.extend([(200, self.pair), (200, self.opinion), (200, {"ok": True}), (204, None)])
            with patch("builtins.input", return_value="approve"), patch("sys.stdout", new=io.StringIO()):
                maps.review(self.args, self.token)
            content = self.calls[1][2]["messages"][1]["content"]
            self.assertTrue(content[-1]["image_url"]["url"].startswith("data:image/jpeg;base64,"))
            self.assertEqual(self.calls[2][2], {"id": 29, "currentID": 0, "decision": "approve"})

    def test_damaged_bundled_candidate_cannot_be_approved_or_reach_model(self):
        road = {"kind": "road", "points": [[0, 0], [1, 1]]}
        building = {"kind": "building", "height": 20, "points": [[0, 0], [0, 1], [1, 0]]}
        source = dict(self.tile, version=1, objects=[road, building])
        candidate = dict(self.tile, objects=[], heights=list(self.tile["heights"]))
        candidate["heights"][32*65 + 32] = 8500
        self.pair.update(current=None, currentID=0, candidate=candidate)
        with tempfile.TemporaryDirectory() as output:
            self.args.bundle = Path(output)
            encoder = zlib.compressobj(wbits=-zlib.MAX_WBITS)
            data = encoder.compress(json.dumps(source).encode()) + encoder.flush()
            (self.args.bundle / "400-550.map").write_bytes(data)
            self.responses.append((200, self.pair))
            with patch("builtins.input", return_value="approve") as answer, patch("sys.stdout", new=io.StringIO()) as log:
                maps.review(self.args, self.token)
        self.assertEqual(len(self.calls), 1)
        self.assertNotIn("approve", answer.call_args.args[0])
        for message in ("Approval blocked", "(32, 32)", "8500.0 m", "resubmit", "road length", "building footprint"):
            self.assertIn(message, log.getvalue())

    def test_blocked_candidate_can_be_rejected(self):
        self.pair.update(current=None, currentID=0)
        self.tile["heights"] = [1900] * 4225
        self.tile["heights"][65*63 + 13] = -500  # missed by the model's 9x9 grid
        self.assertIn("Approval blocked", maps.recommendation(self.pair, "fixture", self.args.port, False))
        self.responses.extend([(200, self.pair), (200, {"ok": True}), (204, None)])
        with patch("builtins.input", return_value="reject"), patch("sys.stdout", new=io.StringIO()):
            maps.review(self.args, self.token)
        self.assertEqual(self.calls[1], ("/v1/map-reviews", "Bearer " + self.token,
                                         {"id": 29, "currentID": 0, "decision": "reject"}))

    def test_warned_approval_requires_acknowledgment(self):
        self.pair["current"] = dict(self.tile, objects=[{"kind": "road", "points": [[0, 0], [1, 0]]}])
        self.tile["objects"] = [{"kind": "road", "points": [[0, 0], [0.2, 0]]}]
        self.responses.extend([(200, self.pair), (200, self.opinion)])
        with patch("builtins.input", return_value="approve"), patch("sys.stdout", new=io.StringIO()) as log:
            maps.review(self.args, self.token)
        self.assertEqual(len(self.calls), 2)
        self.assertIn("Lost 80%", self.calls[1][2]["messages"][0]["content"])
        self.assertIn("Lost 80%", log.getvalue())
        self.responses.extend([(200, self.pair), (200, self.opinion), (200, {"ok": True}), (204, None)])
        with patch("builtins.input", return_value="approve despite warnings"), patch("sys.stdout", new=io.StringIO()):
            maps.review(self.args, self.token)
        self.assertEqual(self.calls[4][2], {"id": 29, "currentID": 23, "decision": "approve"})

    def test_coherent_mountains_and_merged_roads(self):
        mountain = [8500 - 15*(abs(y-32) + abs(x-32)) for y in range(65) for x in range(65)]
        self.tile.update(heights=mountain, objects=[{"kind": "road", "points": [[0, 0], [1, 0]]}])
        sections = [{"kind": "road", "points": [[i/8, 0], [(i+1)/8, 0]]} for i in range(8)]
        self.pair["current"] = dict(self.tile, objects=sections)
        self.assertEqual(maps.quality_checks(self.pair), ([], []))
        self.pair.update(current=None, currentID=0)
        self.assertEqual(maps.quality_checks(self.pair), ([], []))
        mountain[0] = 0  # isolated corner
        self.assertTrue(maps.quality_checks(self.pair)[0])
        for grid in ([9100] * 4225, [400 if i % 65 < 32 else 0 for i in range(4225)]):
            self.tile["heights"] = grid
            blockers, warnings = maps.quality_checks(self.pair)
            self.assertFalse(blockers)
            self.assertTrue(warnings)

    def test_fail_closed(self):
        for url in ("http://example.invalid", "https://foo@example.invalid", "https://example.invalid/log"):
            with self.assertRaises(ValueError):
                maps.request(url, "/v1/map-reviews", token=self.token)
        self.responses.extend([(200, self.pair), (200, self.opinion), (409, None)])
        with patch("builtins.input", return_value="approve"), patch("sys.stdout", new=io.StringIO()):
            with self.assertRaisesRegex(ValueError, "409"):
                maps.review(self.args, self.token)
        self.assertEqual(len(self.calls), 3)
