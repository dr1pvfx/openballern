import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from scripts.world_tiles import planner


class PlannerTests(unittest.TestCase):
    def test_only_aggregate_data_leaves_machine(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            group = root / "12345"
            group.mkdir()
            (group / "8765.atlas").write_bytes(b"xyz")
            source = root / "demand.json"
            source.write_text(json.dumps([dict(x=12345, y=8765, visits=77, pending=5)]))
            data = planner.sample(root, source)
            self.assertEqual(data, dict(files=1, mean=3, p95=3, areas=1, visits=5, interest=[]))
            out = root / "plan.html"
            planner.write(out, data)
            self.assertNotIn("__INVENTORY__", out.read_text())
            self.assertNotIn("__CAPACITY__", out.read_text())
            self.assertNotIn(str(group), out.read_text())
            with self.assertRaises(FileExistsError):
                planner.write(out, data)

    def test_touched_cells_deduplicate_and_exclude_ferries(self):
        try:
            import rasterio
        except ImportError:
            self.skipTest("Optional inventory needs rasterio")
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "roads.json"
            def road(kind, lat):
                return dict(properties=dict(featurecla=kind),
                            geometry=dict(type="LineString", coordinates=[[-20, lat], [20, lat]]))
            path.write_text(json.dumps(dict(features=[road("Road", 10), road("Road", 10), road("Ferry", -10)])))
            self.assertEqual(planner.scope(path, True, 8, 2)["count"], 2)

    @unittest.skipUnless(shutil.which("node"), "Requires node")
    def test_capacity_bottlenecks_and_maintenance(self):
        js = Path(planner.__file__).with_name("capacity.js").read_text()
        subprocess.run(["node", "-e", js + """
const assert = require('node:assert/strict');
const p = {mode:'pool', years:5, pcHours:10, macHours:1, pcTime:36, macTime:36, slots:0, hours:1,
           seconds:36, fraction:10, geometry:1500, gate:5000, yieldPct:100,
           target:11000, churn:0, bytes:100000, budget:1};
const base = capacity(p);
assert.equal(base.days, 10);
assert.equal(base.required, 7);
assert.equal(capacity({...p, years:1, target:365*2600}).minSlots,2);
assert.equal(capacity({...p, years:1, target:365*2600, hours:0}).minSlots,Infinity);
assert.equal(capacity({...p, years:1, target:365*2600, fraction:0}).minSlots,0);
assert.equal(base.built(2), 2200);
assert.equal(base.floor, 10000);
assert.equal(capacity({...p, mode:'paired', slots:100}).accepted, 300);
assert.equal(capacity({...p, slots:1}).remote, 1000);
assert.equal(capacity({...p, slots:10}).remote, 1500);
assert.equal(capacity({...p, slots:1, fraction:0}).remote, 1500);
assert.equal(capacity({...p, slots:100, gate:750}).accepted, 750);
assert.equal(capacity({...p, gate:0}).days, Infinity);
assert.equal(capacity({...p, target:401500, churn:100}).days, Infinity);
const steady = capacity({...p, target:1000000, churn:20});
assert(steady.built(steady.days-1)<1000000);
assert.equal(steady.built(steady.days),1000000);
assert(capacity({...p, churn:20, target:1000000, gate:steady.required}).days <= 1825);
assert(capacity({...p, churn:20, target:1000000, gate:steady.required-1}).days > 1825);
let n = 0;
for (let d=0; d<365; d++) n += 1100 - n*0.2/365;
assert(Math.abs(n-steady.built(365)) < 1e-6);
"""], check=True)
