"use strict";

// Run scripts/heavy -- node scripts/tests/connections.cjs with Playwright and Chrome installed.
// All network requests are intercepted, including the authorization tab.
const assert = require("node:assert/strict");
const path = require("node:path");
const { chromium } = require("playwright");

async function test(browser) {
  const site = "https://openballern.test";
  const context = await browser.newContext();
  await context.addInitScript(() => {
    Object.defineProperty(navigator, "clipboard", {value: {writeText: async value => { window.copied = value; }}});
  });
  const page = await context.newPage();
  const errors = [];
  page.setDefaultTimeout(4500);
  page.on("pageerror", error => errors.push(error));
  page.on("console", event => {
    if (event.text().includes("Content Security Policy")) errors.push(event.text());
  });
  const strava = {id: "strava", name: "Strava", available: true, connected: false};
  const providers = [
    strava,
    {id: "intervals", name: "Intervals.icu", available: true, connected: true, account: "i44"},
    {id: "ridewithgps", name: "Ride with GPS", available: false, connected: false}
  ];
  let calendar = false;
  const feed = "/calendar.ics?key=" + "a".repeat(43);
  const uploads = [];
  let login = 0;
  let logout = 0;
  let approved = false;
  let expired = false;
  let companion = false;
  let rider = null;
  let authorizeURL = "https://www.strava.com/oauth/authorize?state=demo";
  const csp = "default-src 'none'; script-src 'self'; style-src 'self'; font-src 'self'; img-src 'self' data:; media-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";
  await context.route("**/*", async route => {
    const req = route.request();
    const url = new URL(req.url());
    if (url.href === "https://www.strava.com/oauth/authorize?state=demo") {
      approved = true;
      return route.fulfill({contentType: "text/html", body: "<title>Mock authorization</title>"});
    }
    const endpoint = url.pathname;
    if (url.origin !== site) {
      errors.push("Unexpected external request");
      return route.abort();
    }
    if (!endpoint.startsWith("/v1/")) {
      const file = endpoint === "/" ? "index.html" : endpoint === "/connections" ? "connections.html" : endpoint;
      return route.fulfill({path: path.join(__dirname, "../../Website", file), headers: {"Content-Security-Policy": csp}});
    }
    const respond = (json, status = 200) => route.fulfill({status, json});
    if (endpoint === "/v1/session" || companion) {
      const headers = await req.allHeaders();
      if (headers.authorization || headers["x-companion"] !== "web") errors.push("Invalid session headers");
      if (endpoint === "/v1/session") {
        if (!companion) return respond({error: "Unknown endpoint"}, 404);
        return respond(rider || {guest: true});
      }
      if (!rider || headers["x-rider-id"] !== rider.id || !headers.cookie?.includes("openballern=mock-cookie")) {
        errors.push("Missing rider binding on " + endpoint);
      }
    }
    if (endpoint === "/v1/login" || endpoint === "/v1/register") {
      login++;
      return respond({token: "mock-session"});
    }
    if (expired || (!companion && req.headers().authorization !== "Bearer mock-session")) return respond({error: "Session expired"}, 401);
    switch (endpoint) {
      case "/v1/connections": return respond({providers});
      case "/v1/calendar":
        if (req.method() === "GET") return respond({active: calendar});
        calendar = req.postDataJSON().action === "rotate";
        return respond({active: calendar, path: calendar ? feed : undefined});
      case "/v1/connections/strava/connect": return respond({url: authorizeURL});
      case "/v1/connections/strava/disconnect":
        strava.connected = false;
        return respond({ok: true, revoked: false});
      case "/v1/connections/strava/uploads":
        uploads.push(req.postData());
        return respond({status: "processing", uploadID: "123"}, 202);
      case "/v1/connections/strava/uploads/123": return respond({status: "complete", activityURL: "https://www.strava.com/activities/456"});
      case "/v1/connections/intervals/uploads":
        uploads.push(req.postData());
        return respond({status: "duplicate"});
      case "/v1/logout":
        logout++;
        return respond({ok: true});
      default:
        errors.push(endpoint);
        return respond({error: "Unknown endpoint"}, 404);
    }
  });

  async function fit(width) {
    await page.setViewportSize({width, height: 900});
    if (process.env.PREVIEW && page.url().includes("/connections")) {
      await page.evaluate(() => window.scrollTo({top: 0, behavior: "instant"}));
      await page.screenshot({path: path.join(process.env.PREVIEW, login + "-" + width + ".png"), fullPage: true});
    }
    assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), "Overflow at " + width);
  }
  async function signIn() {
    await page.fill("#username", "demo_rider");
    await page.fill("#password", "example-password");
    await page.click("#submit-auth");
    await page.waitForSelector("#generate:enabled");
  }
  const file = {name: "ride.fit", mimeType: "application/octet-stream", buffer: Buffer.from("mock ride")};
  page.on("dialog", dialog => dialog.accept());
  await page.goto(site);
  await fit(320);
  await page.click(".menu");
  await page.click('a[href="/connections"]');
  await page.waitForSelector("#auth");
  for (const width of [320, 390, 768, 1024, 1440]) await fit(width);
  await signIn();
  assert.equal(await page.inputValue("#password"), "");
  await page.waitForSelector("#upload");
  assert.match(await page.textContent("#providers"), /Unavailable on this server/);
  const popup = page.waitForEvent("popup");
  await page.click('[aria-label="Connect Strava"]');
  const tab = await popup;
  await tab.waitForURL("https://www.strava.com/oauth/authorize?state=demo");
  assert(approved && await tab.evaluate(() => !window.opener));
  Object.assign(strava, {connected: true, account: "55"});
  await tab.close();
  await page.bringToFront();
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await page.waitForSelector('[aria-label="Disconnect Strava"]');
  await page.click("#refresh");
  await page.selectOption("#destination", "strava");
  await page.setInputFiles("#fit", {...file, name: "ride.txt"});
  await page.click("#send");
  assert.equal(uploads.length, 0);
  await page.setInputFiles("#fit", file);
  await page.click("#send");
  await page.click("#check");
  await page.waitForSelector("#receipt a");
  assert.match(uploads[0], /name="account"\r\n\r\n55/);
  assert.match(uploads[0], /name="file"; filename="ride.fit"/);
  assert.equal(await page.getAttribute("#receipt a", "href"), "https://www.strava.com/activities/456");
  await page.selectOption("#destination", "intervals");
  await page.setInputFiles("#fit", file);
  await page.click("#send");
  await page.getByText("already on Intervals.icu", {exact: false}).waitFor();
  assert.equal(uploads.length, 2);
  assert.match(uploads[1], /name="account"\r\n\r\ni44/);
  await page.click('[aria-label="Disconnect Strava"]');
  await page.getByText("Revoke openballern access", {exact: false}).waitFor();
  await page.click("#generate");
  await page.waitForSelector("#feed");
  assert.equal(await page.inputValue("#feed"), site + feed);
  await page.click("#copy");
  await page.getByText("Link copied", {exact: false}).waitFor();
  assert.equal(await page.evaluate(() => window.copied), site + feed);
  for (const width of [320, 780, 820, 1024, 1366]) await fit(width);
  await page.click("#revoke");
  await page.waitForSelector("#feed", {state: "hidden"});
  assert.equal(await page.inputValue("#feed"), "");
  await page.click("#generate");
  await page.click("#logout");
  await page.waitForSelector("#auth");
  assert.equal(logout, 1);
  assert.equal(await page.inputValue("#feed"), "");
  await page.click("#switch-mode");
  await signIn();
  assert.equal(login, 2);
  await page.waitForSelector("#revoke");
  assert.equal(await page.inputValue("#feed"), "");
  assert(await page.evaluate(() => !localStorage.length && !sessionStorage.length));
  await page.evaluate(() => { window.open = () => null; });
  await page.click('[aria-label="Connect Strava"]');
  await page.waitForSelector("#notice a");
  assert.equal(await page.getAttribute("#notice a", "href"), authorizeURL);
  authorizeURL = "https://www.strava.com.fake.test/oauth/authorize";
  await page.click('[aria-label="Connect Strava"]');
  await page.getByText("Unexpected authorization link.").waitFor();
  expired = true;
  await page.click("#refresh");
  await page.waitForSelector("#auth");
  assert(await page.isHidden("#member"));
  await page.reload();
  await page.waitForSelector("#auth");

  // Companion guests authenticate on the existing site. A cookie session must
  // never use the legacy credential form, even when the pinned rider changes.
  companion = true;
  expired = false;
  await page.reload();
  await page.waitForSelector('#companion a[href="/login"]');
  assert(await page.isVisible('#companion a[href="/signup"]'));
  assert(await page.isHidden("#auth"));
  await context.addCookies([{name: "openballern", value: "mock-cookie", url: site, httpOnly: true}]);
  rider = {id: "rider-A", username: "cookie_rider", guest: false};
  await page.evaluate(() => window.dispatchEvent(new Event("focus")));
  await page.waitForSelector("#generate:enabled");
  assert.equal(await page.textContent("#identity"), "@cookie_rider");
  await page.click("#generate");
  await page.waitForSelector("#feed");
  expired = true;
  await page.click("#refresh");
  await page.waitForSelector("#companion");
  assert.equal(await page.inputValue("#feed"), "");
  assert(await page.isHidden("#auth"));
  expired = false;
  await page.reload();
  await page.click("#logout");
  await page.waitForSelector("#companion");
  assert.equal(logout, 2);
  assert.equal(login, 2);
  assert.deepEqual(errors, []);
  console.log("Connections browser checks passed");
}

(async () => {
  const browser = await chromium.launch({channel: "chrome"});
  try { await test(browser); } finally { await browser.close(); }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
