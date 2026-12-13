// Run through scripts/heavy after scripts/ride-lab.sh, with Playwright available.
const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { createInterface } = require("node:readline");
const { chromium } = require("playwright");

async function smoke(browser, url) {
  const page = await browser.newPage({ reducedMotion: "reduce", viewport: { width: 1280, height: 720 } });
  page.setDefaultTimeout(15000);
  const errors = [];
  page.on("pageerror", e => errors.push(e.message));
  page.on("console", m => { if (m.type() === "error") errors.push(m.text()); });
  page.on("request", r => {
    if (!r.url().startsWith(url)) errors.push("Unexpected request to " + r.url());
  });
  await page.goto(url);
  await page.waitForFunction(() => !document.querySelector("main").hidden ||
    document.querySelector("[role=status]").textContent.startsWith("Could not"));
  assert.deepEqual(errors, []);
  assert.ok(await page.isVisible("main section"), await page.textContent("[role=status]"));
  assert.equal(await page.textContent("#play"), "Play");
  assert.equal(await page.textContent("#distance"), "0");
  assert.equal(await page.textContent("#speed"), "28.8");
  const live = await page.isVisible("#power");
  if (live) {
    await page.locator("#effort").press("ArrowRight");
    assert.equal(await page.textContent("#watts"), "210");
  }
  await page.click("#play");
  await page.waitForFunction(() => Number(document.querySelector("#distance").textContent) >= 2);
  await page.click("#play");
  const paused = await page.textContent("#distance");
  if (process.env.RIDE_CAPTURE) await page.screenshot({path: process.env.RIDE_CAPTURE});
  for (const camera of ["Wide", "Side", "Chase"]) {
    const result = await page.evaluate(() => {
      // Read pixels in the same task as the draw. WebGL can discard afterwards.
      document.querySelector("#camera").click();
      const gl = document.querySelector("canvas").getContext("webgl2");
      const pixels = new Uint8Array(64 * 64 * 4);
      gl.readPixels(gl.drawingBufferWidth / 2 - 32, gl.drawingBufferHeight / 2 - 32,
        64, 64, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
      return [gl.getError(), new Set(new Uint32Array(pixels.buffer)).size];
    });
    assert.equal(result[0], 0);
    assert.ok(result[1] > 4, "Expected visible scene geometry");
    assert.equal(await page.textContent("#camera span"), camera);
    assert.equal(await page.textContent("#distance"), paused);
  }
  if (live) {
    await page.locator("#effort").press("Home");
    assert.equal(await page.textContent("#rpm"), "0");
    const startSpeed = Number(await page.textContent("#speed"));
    await page.click("#play");
    await page.waitForFunction(speed => Number(document.querySelector("#speed").textContent) < speed, startSpeed);
    await page.click("#play");
    assert.ok(Number(await page.textContent("#distance")) >= Number(paused));
  }
  await page.click("#restart");
  assert.equal(await page.textContent("#distance"), "0");
  await page.setViewportSize({ width: 390, height: 844 });
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth), 390);
  await page.keyboard.press("c");
  assert.equal(await page.textContent("#camera span"), "Wide");
  const lossSupported = await page.evaluate(() => {
    const canvas = document.querySelector("canvas");
    const loss = canvas.getContext("webgl2").getExtension("WEBGL_lose_context");
    if (!loss) return false;
    canvas.addEventListener("webglcontextlost", () => setTimeout(() => loss.restoreContext(), 100),
      { once: true });
    canvas.addEventListener("webglcontextrestored", () => { canvas.dataset.restored = "true"; },
      { once: true });
    loss.loseContext();
    return true;
  });
  if (lossSupported) {
    await page.waitForSelector('canvas[data-restored]');
    await page.locator("main section").waitFor();
    assert.equal(await page.textContent("#play"), "Play");
  }
  assert.deepEqual(errors, []);
  await page.close();

  const fallback = await browser.newPage();
  await fallback.addInitScript(() => { HTMLCanvasElement.prototype.getContext = () => null; });
  await fallback.goto(url);
  await fallback.getByText(/WebGL 2 is unavailable/).waitFor();
  assert.equal(await fallback.isVisible("main section"), false);
  await fallback.close();
  console.log(`WebGL 2 ${live ? "physics" : "replay"} and unavailable-context fallback passed.`);
}

async function main() {
  const launcher = spawn("./dist/ride-lab/ride-local", ["-no-open"], { stdio: ["ignore","pipe","inherit"] });
  let browser;
  try {
    const lines = createInterface({input: launcher.stdout});
    const line = await Promise.race([
      once(lines, "line").then(([text]) => text),
      once(launcher, "exit").then(() => { throw Error("Launcher exited early"); })
    ]);
    const url = line.match(/http:\/\/127\.0\.0\.1:\d+\//)[0];
    browser = await chromium.launch({ channel: "chrome", args: ["--enable-unsafe-swiftshader"] });
    await smoke(browser, url);
  } finally {
    launcher.kill();
    await browser?.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
