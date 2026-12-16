// Run against a local openballernd -site Website instance with Playwright
// available to Node. Headless Chrome provides the H.264 decoder for the clips.
const assert = require("node:assert/strict");
const { chromium } = require("playwright");

const origin = new URL(process.argv[2] || "http://127.0.0.1:8787").origin;

async function checkWidth(page, width) {
  const size = await page.evaluate(async () => {
    await document.fonts.ready;
    return document.documentElement.scrollWidth;
  });
  assert.equal(size, width, `Horizontal overflow at ${width}px`);
}

async function checkImage(page, selector, filename) {
  await page.locator(selector).scrollIntoViewIfNeeded();
  await page.waitForFunction(([selector, file]) => {
    const img = document.querySelector(selector);
    return img?.complete && img.naturalWidth > 0 && img.currentSrc.endsWith("/assets/" + file);
  }, [selector, filename]);
}

async function closePreview(page, escape = false) {
  if (escape) await page.keyboard.press("Escape");
  else await page.getByRole("button", { name: "Close preview" }).click();
  await page.locator("dialog[open], dialog .media > *").waitFor({ state: "detached" });
}

async function checkLanding(browser, width, height, mobile) {
  const page = await browser.newPage({
    viewport: { width, height }, hasTouch: mobile, isMobile: mobile, reducedMotion: "reduce",
  });
  page.setDefaultTimeout(7500);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  page.on("response", response => {
    const path = new URL(response.url()).pathname;
    if (response.status() >= 400) errors.push(`${response.status()} ${path}`);
  });
  await page.goto(origin);
  await checkWidth(page, width);
  await checkImage(page, "#scene", "azure.png");
  assert.equal(await page.locator("#course-name").textContent(), "Azure Coast");
  assert(await page.locator('header a[href="/signup"]').isVisible());
  const connections = page.locator('#sections a[href="/connections"]');
  assert.equal(await page.locator('#setup a[href="/connections"]').count(), 1);
  if (mobile) {
    const menu = page.getByRole("button", { name: "Main menu" });
    await menu.tap();
    assert(await page.locator("#sections").isVisible());
    assert(await connections.isVisible());
    await checkWidth(page, width);
    await page.keyboard.press("Escape");
    assert.equal(await menu.getAttribute("aria-expanded"), "false");
  } else {
    assert(await connections.isVisible());
  }

  const next = page.getByRole("button", { name: "Next world preview" });
  const previous = page.getByRole("button", { name: "Previous world preview" });
  await previous.click();
  await checkImage(page, "#scene", "midnight.png");
  const names = new Set();
  for (let i = 1; i <= 8; i++) {
    await next.click();
    await page.waitForFunction(i => Number(document.querySelector("#course-index").textContent) === i, i);
    names.add(await page.locator("#course-name").textContent());
    await checkWidth(page, width);
  }
  assert.equal(names.size, 8);
  await next.click();
  await checkImage(page, "#scene", "azure.png");
  await page.locator("#worlds [data-zoom]").click();
  await checkImage(page, "dialog img", "azure.png");
  await closePreview(page, true);

  assert.equal(await page.locator('#ultra [data-clip]').count(), 2);
  assert.match(await page.locator('#ultra a.btn').getAttribute("href"),
    /^https:\/\/github\.com\/dr1pvfx\/openballern\/releases\/download\/v[\w.-]+\/openballern-ULTRA-macOS-arm64\.zip$/);
  assert.equal(await page.locator(".intro a.btn").getAttribute("href"), "/download");
  await page.locator("#ultra-worlds summary").click();
  await checkWidth(page, width);
  const shots = await page.locator("#ultra [data-full]").all();
  assert.equal(shots.length, 11);
  for (const shot of shots) {
    await shot.click();
    await checkImage(page, "dialog img", await shot.getAttribute("data-full"));
    assert.deepEqual(await page.locator("dialog img").evaluate(img => [img.naturalWidth, img.naturalHeight]), [3840, 2160]);
    await closePreview(page);
  }
  const clips = await page.locator("#gameplay [data-clip], #ultra [data-clip]").all();
  assert(clips.length >= 6);
  for (const clip of clips) {
    const name = await clip.getAttribute("data-clip");
    await clip.click();
    await page.waitForFunction(name => {
      const video = document.querySelector("dialog[open] video");
      return video?.controls && video.playsInline && video.videoWidth > 0 && video.currentTime > 0 &&
        !video.paused && video.currentSrc.endsWith("/" + name + ".mp4");
    }, name);
    if (name === "traffic") assert.match(await page.locator("dialog p").textContent(), /Anzeigen.*5 XP/);
    if (name.startsWith("ultra-")) {
      assert.deepEqual(await page.locator("dialog video").evaluate(v => [v.videoWidth, v.videoHeight]), [3840, 2160]);
    }
    await checkWidth(page, width);
    await closePreview(page);
  }
  await page.locator("[data-reward]").click();
  await checkImage(page, "dialog img", "traffic-rewards.webp");
  await closePreview(page);

  await page.getByRole("button", { name: "Show Custom wheels" }).click();
  await checkImage(page, "#garage .shot img", "wheels.webp");
  for (const section of ["#garage", "#training"]) {
    const choices = await page.locator(section + " [data-image]").all();
    assert(choices.length >= 5);
    for (const choice of choices) {
      if (!(await choice.evaluate(item => item.open))) await choice.locator("summary").click();
      await checkImage(page, section + " .shot img", await choice.getAttribute("data-image"));
      await checkWidth(page, width);
    }
    await page.locator(section + " [data-zoom]").click();
    await checkImage(page, "dialog img", await choices.at(-1).getAttribute("data-image"));
    await closePreview(page);
  }
  await page.locator("#compare summary").click();
  await checkWidth(page, width);
  assert.deepEqual(errors, [], "Landing page errors");
  await page.close();
  console.log(`Passed ${width}×${height} · ${names.size} worlds · ${clips.length} videos · garage and training galleries`);
}

async function checkAtlas(browser) {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  // Overlapping sources must produce a single fill, even with a stale worker report.
  const cells = [[8192, 8192], [8193, 8192], [8194, 8192], [8195, 8192], [8196, 8192]];
  const routes = [{ name: "Test circuit", country: "France", category: "Loop", metres: 8000, cells }];
  await page.route("**/assets/atlas.json", r => r.fulfill({ json: { land: [], bundled: [cells[0]] } }));
  await page.route("**/assets/previews.json", r => r.fulfill({ json: { routes, tiles: cells.map(c => [...c, 1, 2, "M0 0 64 64"]) } }));
  await page.route("**/v1/atlas-coverage", r => r.fulfill({ json: [cells[1]], headers: { "X-Atlas-Streaming": "1" } }));
  await page.route("**/v1/atlas-classics", r => r.fulfill({ json: [] }));
  let work = { active: [cells[1], cells[2]], queued: [cells[2], cells[3]], recent: [] };
  await page.route("**/v1/atlas-status", r => r.fulfill({ json: work }));
  let approved = [];
  await page.route("**/v1/coverage", r => r.fulfill(approved ? { json: approved } : { status: 503 }));
  await page.goto(origin + "/atlas");
  await page.waitForSelector("#status.ok");
  await checkWidth(page, 390);
  assert.equal(await page.locator("#total").textContent(), "2");
  await page.getByRole("searchbox").fill("france");
  await page.locator(".place").click();
  assert.equal(await page.locator("#focus").textContent(), "Test circuit");
  await page.waitForFunction(() => document.querySelector("#counts").textContent === "1 generating · 1 queued");
  assert.match(await page.locator("#detail").textContent(), /2\/5 playable/);
  const pixels = await page.locator("canvas").evaluate(canvas => {
    const ctx = canvas.getContext("2d");
    const size = (canvas.width - 64) / 5;
    return [0,1,2,3,4].map(i => [0.2,0.8].map(y => {
      const px = ctx.getImageData(32+(i+0.5)*size,canvas.height/2-34+(y-0.5)*size,1,1);
      return Array.from(px.data.slice(0,3));
    }));
  });
  const mint = [103,231,196], orange = [255,100,46], grey = [160,173,178];
  assert.deepEqual(pixels.slice(0,4), [mint,mint,orange,grey].map(rgb => [rgb,rgb]));
  assert.deepEqual(pixels[4], [[0,0,0],[0,0,0]]);
  await page.locator("#now").click();
  assert.equal(await page.locator("#focus").textContent(), "Generating");
  work = { active: [], queued: [], recent: [cells[2]] };
  await page.waitForFunction(() => document.querySelector("#focus").textContent === "Playable · Live Atlas");
  assert.match(await page.locator("#detail").textContent(), /Test circuit/);
  approved = [[9000, 9000]];
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.waitForFunction(() => document.querySelector("#total").textContent === "4");
  approved = null;
  await page.evaluate(() => window.dispatchEvent(new Event("online")));
  await page.waitForSelector("#status.ok", { state: "detached" });
  assert.equal(await page.locator("#total").textContent(), "4");
  await page.locator("#world").click();
  assert(await page.locator(".report").isHidden());
  await page.close();
  console.log("Passed Atlas search, overlap, refresh and offline fallback");
}

(async () => {
  const browser = await chromium.launch({ channel: "chrome" });
  try {
    await checkAtlas(browser);
    await checkLanding(browser, 320, 720, true);
    await checkLanding(browser, 390, 844, true);
    await checkLanding(browser, 921, 900, false);
    await checkLanding(browser, 1440, 900, false);
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
