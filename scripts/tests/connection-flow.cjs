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
    callback.searchParams.set("scope", "activity:write");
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

  const popup = page.waitForEvent("popup");
  await page.click('[aria-label="Connect Strava"]');
  const approval = await popup;
  await approval.waitForURL(site + "/connections/result?status=connected");
  await approval.close();
  await page.bringToFront();
  await page.click("#refresh");
  await page.waitForSelector('[aria-label="Disconnect Strava"]');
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
