// Run with Playwright and Chrome against a disposable loopback openballernd
// using -site Website, no SMTP and no proxy. Each run creates two test riders.
const assert = require("node:assert/strict");
const { randomBytes } = require("node:crypto");
const { chromium } = require("playwright");

const target = new URL(process.argv[2] || "http://127.0.0.1:19871");
assert.equal(target.protocol, "http:");
assert(["127.0.0.1", "localhost", "[::1]"].includes(target.hostname), "Use a disposable local server");
const { origin } = target;

async function checkForm(page, heading, button) {
  await page.getByRole("heading", { name: heading, exact: true }).waitFor();
  await page.getByRole("button", { name: button }).waitFor();
  await page.evaluate(() => document.fonts.ready);
  const overflow = await page.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
  assert(overflow <= 1, `${heading} overflowed horizontally by ${overflow}px`);
}

// Exercise the email-only UI against test responses. The server tests cover
// actual challenge generation, verification, rate limiting and token rotation.
async function checkVerification(browser, width, height, mobile) {
  const page = await browser.newPage({
    viewport: { width, height }, hasTouch: mobile, isMobile: mobile, reducedMotion: "reduce",
  });
  page.setDefaultTimeout(7500);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  const email = "test@example.invalid", code = "012345", token = randomBytes(32).toString("base64url");
  const password = randomBytes(18).toString("hex"), legacy = "éééé";
  const input = name => page.locator(`input[name="${name}"]`);
  const submit = name => page.getByRole("button", { name }).click();
  const pending = route => route.fulfill({ status: 202, json: { verificationRequired: true, email } });
  await page.route(origin+"/v1/register", pending);
  await page.route(origin+"/v1/email", pending);
  await page.route(origin+"/v1/login", route => route.fulfill({ json: { id: "legacy" } }));
  await page.route(origin+"/v1/verify", route => route.fulfill({ status: 400, json: { error: "Test response" } }));
  for (const path of ["reset", "forgot"])
    await page.route(origin+"/v1/"+path, route => route.fulfill({ json: { ok: true } }));
  async function checkSubmit(expected, button, path = "verify") {
    const request = page.waitForRequest(origin+"/v1/"+path);
    await submit(button);
    assert.deepEqual((await request).postDataJSON(), expected);
    if (path === "verify") await page.getByRole("alert").filter({ hasText: "Test response" }).waitFor();
  }
  await page.goto(origin+"/signup");
  await input("email").fill(email);
  await input("username").fill("testrider");
  await input("password").fill(password);
  await submit("Create account");
  await checkForm(page, "Check your email", "Verify email");
  await input("code").fill(code);
  await page.getByLabel("Password you chose at signup").fill(password);
  await checkSubmit({ email, code, password }, "Verify email");
  await page.goto(origin+"/verify#token="+token);
  await checkForm(page, "Verify email", "Confirm email");
  await page.getByLabel("Password you chose at signup").fill(password);
  await checkSubmit({ token, password }, "Confirm email");
  await page.goto(origin+"/login#legacy");
  await input("username").fill("testrider");
  await input("password").fill(legacy);
  await submit("Sign in");
  await checkForm(page, "Link your email", "Link email");
  await input("email").fill(email);
  await submit("Link email");
  await checkForm(page, "Check your email", "Verify email");
  await input("code").fill(code);
  await page.getByLabel("Current rider password").fill(legacy);
  await checkSubmit({ email, code, password: legacy }, "Verify email");
  await page.goto(origin+"/reset#token="+token);
  await input("password").fill(password);
  await checkSubmit({ token, password }, "Save password", "reset");
  await checkForm(page, "Sign in", "Sign in");
  assert.equal(await input("password").getAttribute("minlength"), null);
  await page.getByRole("link", { name: "Forgot password?" }).click();
  await checkForm(page, "Forgot password?", "Send reset link");
  await input("email").fill(email);
  await submit("Send reset link");
  await checkForm(page, "Check your email", "Save password");
  await input("code").fill(code);
  await input("password").fill(password);
  await checkSubmit({ email, code, password }, "Save password", "reset");
  await checkForm(page, "Sign in", "Sign in");
  await page.getByRole("link", { name: "Have a username-only account?" }).click();
  await checkForm(page, "Existing rider", "Sign in");
  assert.deepEqual(errors, [], "Errors opening verification pages");
  await page.close();
  console.log(`Passed ${width}×${height} · email code · confirmation link · legacy migration · password reset forms`);
}

async function checkAccount(browser, width, height, mobile) {
  const page = await browser.newPage({
    viewport: { width, height }, hasTouch: mobile, isMobile: mobile, reducedMotion: "reduce",
  });
  page.setDefaultTimeout(7500);
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  page.on("response", response => {
    if (response.status() >= 400) errors.push(`${response.status()} ${new URL(response.url()).pathname}`);
  });
  const button = name => page.getByRole("button", { name });
  const input = name => page.locator(`input[name="${name}"]`);
  const heading = name => page.getByRole("heading", { name, exact: true });
  const username = "smoke_" + randomBytes(6).toString("hex");
  const email = username + "@example.invalid";
  const password = randomBytes(18).toString("hex");

  const invite = process.env.TEST_COMPANION_INVITE;
  if (invite) {
    await page.goto(origin + "/club-invite#" + invite);
    await button("Sign in and join").waitFor();
    assert(await page.locator('#signin a[href="/signup"][target="_blank"]').isVisible());
  }

  await page.goto(origin+"/login#forgot");
  await checkForm(page, "Forgot password?", "Send reset link");
  assert(await input("email").isVisible());
  assert.equal(await input("password").count(), 0);
  await page.goto(origin+"/login#legacy");
  await checkForm(page, "Existing rider", "Sign in");
  assert(await input("username").isVisible());
  assert(await input("password").isVisible());
  await page.getByRole("link", { name: "Back to sign in" }).click();
  await checkForm(page, "Sign in", "Sign in");
  await page.getByRole("link", { name: "Create an account" }).click();
  await checkForm(page, "Create account", "Create account");
  await input("email").fill(email);
  await input("username").fill(username);
  await input("password").fill(password);
  const registration = page.waitForResponse(origin+"/v1/register");
  await button("Create account").click();
  const response = await registration;
  assert.equal(response.status(), 200, "Use a loopback test server with mail disabled");
  await checkForm(page, "Set up your rider", "Save profile");
  const cookies = await page.context().cookies(origin);
  assert(cookies.some(c => c.httpOnly && c.sameSite === "Lax"), "Missing browser session");
  assert.equal(await input("name").inputValue(), username);
  await input("name").fill("Test rider");
  for (const [field, choice, expected] of [
    ["weight", "70–80", "75"], ["height", "170–180", "175"],
    ["ftp", "2 W/kg", "150"], ["weeklyMinutes", "4", "120"],
  ]) {
    const hint = page.locator(`[aria-controls="help-${field}"]`);
    await hint.click();
    assert(await page.locator("#help-"+field).isVisible());
    await hint.click();
    await page.locator(`[aria-controls="guess-${field}"]`).click();
    await page.locator("#guess-"+field).getByRole("button", { name: choice, exact: true }).click();
    assert.equal(await input(field).inputValue(), expected);
  }
  assert.match(await page.locator("#ratio").textContent(), /2\.00 W\/kg/);
  await input("weight").fill("74.5");
  await page.locator('select[name="preferredWorld"]').selectOption("fjord");
  await input("trafficEnabled").check();
  await input("showGhost").check();
  await page.locator("#speed summary").click();
  await page.locator('[name=position]').selectOption("Drops");
  await page.locator('[name=surface]').selectOption("hardpack");
  await page.locator('[name=meter]').selectOption("Pedals / crank");
  await input("bikeKg").fill("8.5");
  await input("cda").fill("0.29");
  await input("crr").fill("0.004");
  await button("Save profile").click();
  await heading("My profile").waitFor();
  await button("Sign out").click();
  await checkForm(page, "Sign in", "Sign in");
  assert(!(await page.context().cookies(origin)).some(c => c.httpOnly), "Logout left a session cookie");
  await input("email").fill(email.toUpperCase());
  await input("password").fill(password);
  await button("Sign in").click();
  await checkForm(page, "My profile", "Save profile");
  assert.equal(await input("name").inputValue(), "Test rider");
  assert.equal(await input("ftp").inputValue(), "150");
  assert.equal(await input("weight").inputValue(), "74.5");
  assert.equal(await input("height").inputValue(), "175");
  assert.equal(await input("weeklyMinutes").inputValue(), "120");
  assert.equal(await page.locator('select[name="preferredWorld"]').inputValue(), "fjord");
  assert(await input("trafficEnabled").isChecked());
  assert(await input("showGhost").isChecked());
  for (const [key, value] of Object.entries({ position:"Drops", surface:"hardpack", meter:"Pedals / crank",
    bikeKg:"8.5", cda:"0.29", crr:"0.004" })) {
    assert.equal(await page.locator(`[name=${key}]`).inputValue(), value);
  }
  await button("Clear measurements").click();
  for (const key of ["bikeKg","cda","crr"]) assert.equal(await input(key).inputValue(), "");
  await button("Save profile").click();
  await page.locator("#rider [aria-busy]").waitFor({state:"detached"});
  assert.equal(await input("cda").inputValue(), "");
  await button("Sign out").click();
  await heading("Sign in").waitFor();
  // The garage and workout links on the home page can be opened signed out.
  await page.goto(origin+"/companion#garage");
  await checkForm(page, "Sign in", "Sign in");
  await input("email").fill(email);
  await input("password").fill(password);
  await button("Sign in").click();
  await heading("Garage").waitFor();
  await page.locator('#tabs a[href="/connections"]').click();
  await page.locator("#member").waitFor();
  assert.equal(await page.locator("#identity").textContent(), "@" + username);
  assert.equal(await page.locator("#auth").isVisible(), false);
  if (invite) {
    await page.goto(origin + "/club-invite#" + invite);
    await button("Join as @" + username).click();
    await page.getByText("You joined Morning Ride", {exact: false}).waitFor();
    assert.equal(new URL(page.url()).hash, "");
  }
  await page.goto(origin+"/companion#garage");
  await heading("Garage").waitFor();
  await button("Sign out").click();
  await heading("Sign in").waitFor();
  assert.deepEqual(errors, [], "Errors opening rider pages");
  await page.close();
  console.log(`Passed ${width}×${height} · account forms · signup · estimates · profile save · login · logout`);
}

(async () => {
  const browser = await chromium.launch({ channel: "chrome" });
  try {
    await checkVerification(browser, 320, 720, true);
    await checkVerification(browser, 1440, 900, false);
    await checkAccount(browser, 320, 720, true);
    await checkAccount(browser, 1440, 900, false);
  } finally {
    await browser.close();
  }
})().catch(error => {
  console.error(error);
  process.exitCode = 1;
});
