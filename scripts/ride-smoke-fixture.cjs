// Only the Playwright page receives this module override. The hosted client
// and launchers have no test switch, even when served from localhost.
const assert = require("node:assert/strict");
const pattern = "**/ride.js";
async function simulation(route) {
  const response = await route.fetch();
  const script = await response.text();
  const check = "const hasPowerSource = () => !!bike.device;";
  assert.ok(script.includes(check), "Expected measured-only ride setup");
  await route.fulfill({response, body:script.replace(check, "const hasPowerSource = () => true;")});
}

exports.install = page => page.route(pattern, simulation);
exports.remove = page => page.unroute(pattern, simulation);
