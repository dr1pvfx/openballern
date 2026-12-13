const assert = require("node:assert/strict");
const fs = require("node:fs");
const wasm = new WebAssembly.Module(fs.readFileSync(process.argv[2]));
assert.deepEqual(WebAssembly.Module.imports(wasm), []);
const { speed, meters } = new WebAssembly.Instance(wasm).exports;

// The same independent speed references as RoadPhysicsTests (km/h).
for (const [watts, grade, kmh] of [
  [200, 0, 34.136433], [200, 5, 15.011634], [200, -5, 57.569111], [0, -5, 49.884431],
]) {
  let v = 0;
  for (let n = 0; n < 3000; ++n) v = speed(v, watts, grade, 0.1);
  assert.ok(Math.abs(v * 3.6 - kmh) < 0.0005, `${watts} W at ${grade}% gave ${3.6 * v} km/h`);
  assert.ok(Math.abs(meters() - v * 0.1) < 0.00001);
}
assert.equal(speed(0.01, 0, 9, 0.1), 0);
assert.ok(meters() > 0 && meters() < 0.0005);
assert.equal(speed(0, 0, 0, 0.1), 0);
assert.equal(meters(), 0);
assert.equal(speed(7, 200, -4, 0), 7);
assert.equal(meters(), 0);
console.log("Wasm road load passed speed, distance, coasting and stop checks");
