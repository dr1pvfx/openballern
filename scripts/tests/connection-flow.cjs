"use strict";

// Driven by TestConnectionWebsite against an isolated loopback server.
const assert = require("node:assert/strict");
const { chromium } = require("playwright");
const [site, data] = process.argv.slice(2);

async function flow(browser) {
  const context = await browser.newContext();
  context.setDefaultTimeout(8000);
  await context.route("**/*", route => {
    const url = new URL(route.request().url());
    if (url.origin === site) return route.continue();
    if (url.origin !== "https://www.strava.com" || url.pathname !== "/oauth/authorize") return route.abort();
    const callback = new URL(url.searchParams.get("redirect_uri"));
    assert.equal(callback.origin, site);
    callback.searchParams.set("state", url.searchParams.get("state"));
    assert.equal(url.searchParams.get("scope"), "activity:write,activity:read");
    callback.searchParams.set("scope", url.searchParams.get("scope"));
    callback.searchParams.set("code", "fixture");
    return route.fulfill({status: 302, headers: {Location: callback.href}});
  });

  const page = await context.newPage();
  page.on("dialog", dialog => dialog.accept());
  const headers = {"X-Companion": "web"};
  const session = await context.request.get(site + "/v1/session", {headers});
  if (session.ok()) {
    const signIn = await context.request.post(site + "/v1/login", {
      headers, data: {username: "companion_rider", password: "example login"}
    });
    assert.equal(signIn.status(), 200);
  } else {
    assert.equal(session.status(), 404);
  }
  await page.goto(site + "/connections");
  if (!session.ok()) {
    await page.click("#switch-mode");
    await page.fill("#username", "test_rider");
    await page.fill("#password", "example login");
    await page.click("#submit-auth");
  }

  await page.waitForSelector('[aria-label="Connect Strava"]');
  await page.route("**/v1/connections", async route => {
    await route.fulfill({json: {providers: [{id: "strava", name: "Strava", available: false, connected: false}]}});
  }, {times: 1});
  await page.click("#refresh");
  await page.getByText("Unavailable on this server.", {exact: false}).waitFor();
  assert.match(await page.innerText("#providers"), /Real Life → Import GPX/);
  assert.equal(await page.isVisible("#browse-rides"), false);
  await page.click("#refresh");
  const popup = page.waitForEvent("popup");
  await page.click('[aria-label="Connect Strava"]');
  const approval = await popup;
  await approval.waitForURL(site + "/connections/result?status=connected");
  await approval.close();
  await page.bringToFront();
  await page.click("#refresh");
  await page.waitForSelector('[aria-label="Disconnect Strava"]');
  const toggle = page.getByRole("switch", {name: "Auto-upload to Strava"});
  assert.equal(await toggle.getAttribute("aria-checked"), "false");
  await toggle.click();
  await page.getByText("Automatic uploads are on for new trainer rides.").waitFor();
  await page.click("#refresh");
  await page.locator('[role="switch"][aria-checked="true"]').waitFor();
  await toggle.click();
  await page.getByText("Automatic uploads are off.").waitFor();
  assert.equal(await toggle.getAttribute("aria-checked"), "false");
  await page.click("#browse-rides");
  await page.click("#older-rides");
  await page.waitForSelector("#older-rides", {state: "hidden"});
  await page.click('[aria-label="Save route River loop"]');
  await page.getByText("River loop saved.", {exact: false}).waitFor();
  const library = await context.request.get(site + "/v1/companion", {headers});
  assert.equal((await library.json()).routes[0].name, "River loop");
  await page.setInputFiles("#fit", {name: "ride.fit", mimeType: "application/octet-stream", buffer: Buffer.from(data, "hex")});
  await page.click("#send");
  await page.click("#check");
  assert.equal(await page.getAttribute("#receipt a", "href"), "https://www.strava.com/activities/35");

  await page.click("#generate");
  await page.waitForSelector("#feed");
  const url = await page.inputValue("#feed");
  assert.equal(new URL(url).origin, site);
  assert.match(await (await context.request.get(url)).text(), /BEGIN:VCALENDAR/);
  await page.click("#revoke");
  await page.waitForSelector("#feed", {state: "hidden"});
  assert.equal((await context.request.get(url)).status(), 404);
  await page.click('[aria-label="Disconnect Strava"]');
  await page.getByText("Strava disconnected.").waitFor();
  await page.click("#logout");
  await page.waitForSelector("#member", {state: "hidden"});
}

(async () => {
  const browser = await chromium.launch({channel: "chrome"});
  try { await flow(browser); } finally { await browser.close(); }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
