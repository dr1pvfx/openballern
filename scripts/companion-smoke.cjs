// Run with Playwright and Chrome against a disposable loopback openballernd
// using -site Website, no SMTP and no proxy. Each run creates two test riders.
const assert = require("node:assert/strict");
const { randomBytes, randomUUID } = require("node:crypto");
const { readFile } = require("node:fs/promises");
const { chromium } = require("playwright");

const target = new URL(process.argv[2] || "http://127.0.0.1:19871");
assert.equal(target.protocol, "http:");
assert(["127.0.0.1", "localhost", "[::1]"].includes(target.hostname), "Use a disposable local server");
const { origin } = target;
const errors = [];

async function rider(browser, width, height) {
  const page = await browser.newPage({
    viewport: { width, height }, hasTouch: width < 500, isMobile: width < 500, reducedMotion: "reduce",
  });
  page.setDefaultTimeout(7500);
  // Browsing, saving and reloading in quick succession can exhaust the
  // 30-request burst. Pace this fixture under the four requests/s refill.
  let next = 0;
  await page.route(origin+"/v1/**", async route => {
    const now = Date.now();
    next = Math.max(now - 3000, next + 260);
    if (next > now) await new Promise(resolve => setTimeout(resolve, next - now));
    await route.continue();
  });
  page.on("pageerror", error => errors.push(error.message));
  page.on("response", response => {
    if (response.status() >= 400) errors.push(`${response.status()} ${new URL(response.url()).pathname}`);
  });
  page.on("dialog", dialog => dialog.accept());
  const username = "club_" + randomBytes(6).toString("hex");
  const credentials = { email:username+"@example.invalid", password:randomBytes(18).toString("hex") };
  await page.goto(origin+"/signup");
  await page.locator("input[name=email]").fill(credentials.email);
  await page.locator("input[name=username]").fill(username);
  await page.locator("input[name=password]").fill(credentials.password);
  const registration = page.waitForResponse(origin+"/v1/register");
  await page.getByRole("button", { name: "Create account" }).click();
  assert.equal((await registration).status(), 200, "Use a loopback test server with mail disabled");
  await page.locator("#rider").waitFor();
  return { page, username, credentials };
}

async function fit(page) {
  const overflow = await page.evaluate(async () => {
    await document.fonts.ready;
    return document.documentElement.scrollWidth - window.innerWidth;
  });
  assert(overflow <= 1, `${page.url()} overflowed horizontally by ${overflow}px`);
}

async function tab(page, id) {
  await page.locator(`#tabs a[href="#${id}"]`).click();
  await page.locator(`#tabs a[href="#${id}"][aria-current]`).waitFor();
}

async function commit(page, selector, path, method = "POST") {
  const [response] = await Promise.all([
    page.waitForResponse(r => r.request().method() === method && new URL(r.url()).pathname.startsWith("/v1/" + path)),
    page.locator(selector).click(),
  ]);
  const data = await response.json();
  assert.equal(response.status(), 200, `${method} ${path}: ${data.error || response.status()}`);
  await page.locator("[aria-busy=true]").waitFor({ state:"detached" });
  return data;
}

async function catalogControls(page) {
  const catalog = await (await page.request.get(origin+"/assets/catalog.json")).json();
  for (const section of catalog.sections) {
    await page.locator(`[data-section=${section}]`).click();
    const actual = await page.locator("#fields [name], #frame").evaluateAll(controls =>
      Object.fromEntries(controls.map(el => [el.name || "clubBike",
        el.options ? [...el.options].map(o=>o.value).filter(Boolean) : el.type])));
    for (const field of catalog.fields.filter(f => f.section === section)) {
      assert.deepEqual(actual[field.key],field.options || field.kind,field.key);
    }
    await fit(page);
  }
}

async function garage(page) {
  await tab(page, "garage");
  await catalogControls(page);
  const model = page.locator("#model");
  await model.waitFor();
  await fit(page);
  const image = async () => model.screenshot({ animations:"disabled" });
  const first = await image();
  await page.locator("#right").click();
  assert(!(await image()).equals(first),"The preview must rotate");
  await page.locator("#home").click();
  const box = await model.boundingBox();
  await page.mouse.move(box.x+50,box.y+box.height/2);
  await page.mouse.down();
  await page.mouse.move(box.x+115,box.y+box.height/2,{steps:4});
  await page.mouse.up();
  assert(!(await image()).equals(first),"The preview must rotate");
  await model.press("ArrowRight");
  await page.locator("#toggle-rider").click();
  await page.locator("#focus").selectOption("Head");
  await page.locator("#cadence").selectOption("60");
  await page.locator("#play").click();
  assert.equal(await page.locator("#play").getAttribute("aria-pressed"),"true");
  await page.locator("#play").click();
  await page.locator("#toggle-rider").click();
  await page.locator("#reference").click();
  await page.locator("#frame").selectOption("brff");
  await page.locator("#kit-frameColor").fill("#ff1020");
  await page.waitForFunction(() => {
    const data = document.querySelector("#paint").getContext("2d").getImageData(0,0,960,560).data;
    let painted = 0;
    for (let i=0; i<data.length; i+=4) if (data[i]>145 && data[i+1]<65 && data[i+2]<65) painted++;
    return painted > 5000;
  });
  await page.locator("#reference").click();
  await page.locator("#undo").click();
  assert.equal(await page.locator("#kit-frameColor").inputValue(), "#f9ecc3");
  await page.locator("#redo").click();
  assert.equal(await page.locator("#kit-frameColor").inputValue(), "#ff1020");
  const group = name => page.locator("#fields summary").getByText(name, { exact:true }).click();
  await group("Frames");
  await page.locator("#kit-catalogueBike").selectOption("ballern67");
  await page.locator("#kit-bonusBike").selectOption("brff");
  assert.equal(await page.locator("#kit-catalogueBike").inputValue(), "");
  await page.locator("#kit-catalogueBike").selectOption("ballern67");
  assert.equal(await page.locator("#kit-bonusBike").inputValue(), "");
  assert.equal(await page.locator("#bike-name").textContent(),"ballern67");
  assert.equal(await page.locator("#kit-frameColor").inputValue(), "#282731");
  await page.locator("#kit-frameColor").fill("#ff1020");
  await group("Drive");
  await page.locator("#kit-groupset").selectOption("Baniyes Strata");
  await page.locator("#kit-crankset").selectOption("Larm Blue");
  await page.locator("#kit-crankName").fill("Fast Club");
  await group("Wheels");
  await page.locator("#kit-frontWheel").selectOption("Kivaro D40");
  await page.locator("#kit-rearWheel").selectOption("Velune Arc 60/67");
  await page.locator("#kit-frontRimName").fill("Night Shift");
  await fit(page);
  await page.locator("[data-section=jersey]").click();
  await group("Print");
  await page.locator("#kit-jerseyName").fill("Test & team");
  const editor = page.locator("[data-logo=jerseyLogo]");
  const imported = await page.evaluate(() => {
    const logo = document.createElement("canvas");
    logo.width = logo.height = 32;
    logo.getContext("2d").fillRect(5, 5, 8, 8);
    return logo.toDataURL().split(",")[1];
  });
  await editor.locator("input").setInputFiles({
    name:"team.png", mimeType:"image/png", buffer:Buffer.from(imported,"base64"),
  });
  const logo = editor.locator("select");
  await page.waitForFunction(() => document.querySelector("#kit-jerseyLogo").value.startsWith("mask:"));
  const loaded = await logo.inputValue();
  await editor.locator("canvas").click();
  const drawn = await logo.inputValue();
  assert.notEqual(drawn, loaded);
  assert.equal(Buffer.from(drawn.slice(5), "base64").length, 128);
  await fit(page);
  const kit = await commit(page, "#garage-form button.hot", "companion/garage");
  assert.equal(kit.jerseyLogo, drawn);
  assert.equal(kit.clubBike, "retro");
  assert.equal(kit.catalogueBike, "ballern67");
  assert(!kit.bonusBike);
  assert.equal(kit.crankName, "Fast Club");
  assert.equal(kit.frontRimName, "Night Shift");
  await page.reload();
  await page.locator("#frame").waitFor();
  for (const key of ["frontWheel", "rearWheel", "groupset", "crankset", "frameColor"]) {
    assert.equal(await page.locator("#kit-"+key).inputValue(), kit[key]);
  }
  await group("Drive");
  assert.equal(await page.locator("#kit-crankName").inputValue(), "Fast Club");
  await group("Wheels");
  assert.equal(await page.locator("#kit-frontRimName").inputValue(), "Night Shift");
  await page.locator("[data-section=jersey]").click();
  assert.equal(await logo.inputValue(), drawn);
  assert.equal(await page.locator("#kit-jerseyName").inputValue(), "Test & team");
  await page.locator("[data-section=bike]").click();
  await page.locator("#stock").click();
  assert.equal(await page.locator("#kit-frontWheel").inputValue(), "");
  assert.equal(await page.locator("#kit-catalogueBike").inputValue(), kit.catalogueBike);
  await page.locator("[data-section=jersey]").click();
  assert.equal(await logo.inputValue(), drawn);
  await page.locator("[data-hex=jerseyColor]").fill("aabbcc");
  assert.equal(await page.locator("#kit-jerseyColor").inputValue(), "#aabbcc");
  await group("Originals");
  await page.locator("#kit-jersey").selectOption("gold");
  assert.equal(await page.locator("#kit-jerseyColor").inputValue(), "#ffae28");
  await page.locator("#revert").click();
  assert(await page.locator("#revert").isDisabled());
  console.log("Passed garage · catalogue parity · rotation · paint · components · logo · reload · stock reset");
}

async function bookmarks({ page, credentials }) {
  // The disposable Website/ has no exported ride bundle. Supply just the
  // catalog metadata, keeping both app and browser sessions on the real API.
  const first = randomUUID(), second = randomUUID(), unknown = randomUUID();
  const training = [
    { libraryID:first.toUpperCase(), name:"Soft pedal · 30 min", focus:"Recovery", blocks:[{ seconds:1800, percent:60 }] },
    { libraryID:second.toUpperCase(), name:"VO₂ max repeats", focus:"Intervals", blocks:[{ seconds:4500, percent:110 }] }
  ];
  await page.route(origin+"/ride/rides.json", route => route.fulfill({ json:{ training } }));
  await page.route(origin+"/ride/rides.json", route => route.fulfill({ json:{ training:[] } }), { times:1 });
  const login = await page.request.post(origin+"/v1/login", { data:credentials });
  assert.equal(login.status(), 200);
  const { token, id:accountID } = await login.json();
  const headers = { Authorization:"Bearer "+token };
  const path = origin+"/v1/companion/bookmarks";
  const saved = await page.request.post(path, { headers, data:{ accountID, add:[first, unknown] } });
  assert.equal(saved.status(), 200);

  await tab(page, "workouts");
  await page.locator("#work-name").fill("Unfinished draft");
  const panel = page.locator("#bookmarks");
  await panel.getByRole("button", { name:"Try again" }).click();
  await panel.getByText("Soft pedal · 30 min").waitFor();
  await panel.getByText(/Some saved workouts/).waitFor();
  assert.equal(await panel.locator("article").count(), 1);
  const search = panel.getByRole("searchbox");
  await search.fill("easy");
  await panel.getByText("Recovery · Easy").waitFor();
  await search.fill("vo2");
  await panel.getByText("Intervals · Hard · 01:15:00").waitFor();
  await fit(page);
  const result = await commit(page, "[data-bookmark]", "companion/bookmarks");
  assert.deepEqual(result.ids.sort(), [first, second, unknown].sort());
  await panel.getByRole("button", { name:"Show saved workouts · 3" }).click();
  assert.equal(await panel.locator("article").count(), 2);
  assert.equal(await page.locator("#work-name").inputValue(), "Unfinished draft");
  await page.reload();
  await panel.locator("article").nth(1).waitFor();
  await commit(page, `[data-bookmark="${first}"]`, "companion/bookmarks");
  const updated = await page.request.get(path, { headers });
  assert.deepEqual((await updated.json()).ids.sort(), [second, unknown].sort());
  await panel.getByText("VO₂ max repeats").waitFor();
  console.log("Passed My Workouts · app sync · search · catalog retry · draft preservation · removal");
}

async function training(page) {
  await tab(page, "workouts");
  await page.locator("#template").selectOption("1");
  await page.locator("#work-name").fill("Hill repeats");
  const intervals = page.locator("#blocks .block");
  const second = intervals.nth(1);
  await second.locator("[name=absolute]").selectOption("watts");
  await second.locator("[name=percent]").fill("315");
  await second.locator("[name=seconds]").fill("90");
  await page.locator("#repeat").click();
  assert.equal(await intervals.count(), 5);
  await intervals.last().locator("[data-move=remove]").click();
  await intervals.last().locator('[data-move="-1"]').click();
  assert.equal(await page.locator("#power-chart rect").count(), 4);
  await fit(page);
  const workout = await commit(page, "#save-workout", "companion/workouts");
  const personal = page.locator("#bookmarks article").filter({hasText:"Hill repeats"});
  await personal.getByText("View custom workout").click();
  assert.equal(await personal.locator("[data-bookmark]").count(), 0);
  assert.ok(await page.locator("[data-edit]").evaluate(button => document.activeElement === button));
  assert.equal(new Set(workout.blocks.map(b=>b.id)).size, 4);
  assert.equal(workout.blocks.filter(b=>b.absolute && b.percent===315 && b.seconds===90).length, 2);
  await page.locator("[data-edit]").click();
  await page.locator("#work-name").fill("Updated hills");
  assert.equal((await commit(page, "#save-workout", "companion/workouts")).id, workout.id);
  await tab(page, "plans");
  await page.locator("#plan-name").fill("Base training");
  await page.locator("#sessions [name=world]").selectOption("fjord");
  await page.locator("#more-session").click();
  await page.locator("#next-week").click();
  assert.equal(await page.locator("#sessions .session").count(), 4);
  await fit(page);
  const plan = await commit(page, "#save-plan", "companion/plans");
  assert.equal(plan.sessions.length, 4);
  assert(plan.sessions.every(s=>s.world==="fjord" && s.workoutID===workout.id));
  await page.reload();
  await page.locator("[data-plan]").click();
  await page.locator("#sessions button").last().click();
  assert.equal((await commit(page, "#save-plan", "companion/plans")).sessions.length, 3);
  await commit(page, "[data-delete]", "companion/plans/", "DELETE");
  await page.locator(".shelf .empty").waitFor();
  await tab(page, "workouts");
  await commit(page, "[data-delete]", "companion/workouts/", "DELETE");
  await page.locator(".shelf .empty").waitFor();
  console.log("Passed workouts · mixed units · repeat and reorder · training plan · edits · deletion");
}

async function download(page, selector, ext) {
  const [file] = await Promise.all([page.waitForEvent("download"), page.locator(selector).click()]);
  assert(file.suggestedFilename().endsWith("."+ext));
  return readFile(await file.path());
}

async function rides(host, guest) {
  const { page } = host;
  await tab(page, "friends");
  await page.locator("#friend input").fill(guest.username);
  await commit(page, "#friend button", "friends");
  await fit(page);
  await tab(guest.page, "friends");
  await guest.page.locator("#refresh").click();
  await commit(guest.page, "[data-friend=accept]", "friends");
  await guest.page.locator("[data-friend=remove]").waitFor();
  await page.reload();
  await page.locator("[data-friend=remove]").waitFor();
  assert.match(await page.locator(".shelf article p").textContent(), /Friends/);

  await tab(page, "routes");
  const track = `<gpx><metadata><name>hidden</name></metadata><trk><trkseg>
    <trkpt lat="0" lon="0"><ele>100</ele><time>2023-01-02T03:04:05Z</time></trkpt>
    <trkpt lat="0.01" lon="0"><ele>150</ele></trkpt>
  </trkseg></trk></gpx>`;
  await page.locator("#track").setInputFiles({ name:"Club loop.gpx", mimeType:"application/gpx+xml", buffer:Buffer.from(track) });
  assert.equal(await page.locator("#route input[name=name]").inputValue(), "Club loop");
  const mapping = page.locator("#route [name=map]");
  const enabled = await mapping.count();
  if (enabled) {
    assert(await mapping.isChecked());
    await mapping.uncheck();
  }
  const route = await commit(page, "#route button", "companion/routes");
  assert.equal(route.atlas, undefined);
  if (enabled) {
    const mapped = await commit(page, "[data-map]", "companion/routes/");
    assert.equal(mapped.atlas.split(".").length, 4);
    await page.getByText("Atlas · 0 / 4 tiles mapped").waitFor();
  }
  assert.equal(route.id, "8c814c46eefefdaf221b7593715ad0a1"); // RealTrackTests.swift
  await page.locator("[data-trace]").click();
  await page.locator("canvas.trace").waitFor();
  await fit(page);
  const exported = (await download(page, "[data-gpx]", "gpx")).toString();
  assert.match(exported, /<ele>150<\/ele>/);
  assert.doesNotMatch(exported, /metadata|hidden|2023/);
  await page.locator("[data-schedule]").click();
  const world = page.locator("#schedule [name=world]");
  await world.waitFor();
  assert.equal(await world.inputValue(), "gpx-"+route.id);
  await page.locator("#schedule [name=title]").fill("Lunch ride");
  await page.locator("#schedule [name=band]").check();
  await page.locator("#schedule [name=invite]").check();
  await commit(page, "#schedule button", "schedule");
  await page.locator("[data-rsvp=cancel]").waitFor();
  await fit(page);
  await tab(guest.page, "calendar");
  await guest.page.locator("#refresh").click();
  await commit(guest.page, "[data-rsvp=going]", "schedule");
  await page.reload();
  await page.locator(".shelf").getByText(/going/).waitFor();
  await commit(page, "[data-rsvp=cancel]", "schedule");
  await page.locator(".shelf .empty").waitFor();
  await tab(page, "routes");
  await commit(page, "[data-delete]", "companion/routes/", "DELETE");
  await page.locator(".shelf .empty").waitFor();
  console.log("Passed GPX · private geometry · export · friendship · calendar invitation · RSVP · cancellation");
}

async function history({ page, credentials }) {
  // Simulate the app's separate bearer session and check both download
  // types byte for byte. The short FIT fixture tests file transport only.
  const login = await page.request.post(origin+"/v1/login", { data:credentials });
  assert.equal(login.status(), 200);
  const { token } = await login.json();
  const fitBytes = Buffer.from([14, 32, 0, 0, 1, 0, 0, 0, 46, 70, 73, 84, 0, 0, 0, 0, 0]);
  const csv = "time_s,power_W,cadence_rpm,heart_rate_bpm,distance_m,speed_kph,grade_percent,gear,target_W\n1,200,90,,5.50,19.80,-2.00,10,\n";
  const upload = await page.request.post(origin+"/v1/companion/rides", {
    headers: { Authorization:"Bearer "+token },
    data: {
      id: randomUUID(), date:Math.floor(Date.now()/1000), title:"Club ride", courseName:"Azure Coast",
      duration:1800, distance:15800, ascent:128, average:200, peak:317, kilojoules:360,
      input:"Bluetooth", mode:"Free ride", trafficReports:2, csv, fit:fitBytes.toString("base64"),
    },
  });
  assert.equal(upload.status(), 200);
  await tab(page, "history");
  await page.locator("#refresh").click();
  await page.getByText("Club ride", { exact:true }).waitFor();
  await fit(page);
  assert.deepEqual(await download(page, "[data-file=fit]", "fit"), fitBytes);
  assert.equal((await download(page, "[data-file=csv]", "csv")).toString(), csv);
  const summary = await download(page, "[data-file=summary]", "csv");
  assert.match(summary.toString(), /"Club ride","Azure Coast"/);
  assert.deepEqual(await download(page, "#export-all", "csv"), summary);
  await commit(page, "[data-delete]", "companion/rides/", "DELETE");
  await page.locator("#content .empty").waitFor();
  console.log("Passed native-style upload · ride history · original CSV and FIT downloads · summary export · deletion");
}

(async () => {
  const browser = await chromium.launch({ channel: "chrome" });
  try {
    const primary = await rider(browser, 320, 720);
    await garage(primary.page);
    await bookmarks(primary);
    await training(primary.page);
    const guest = await rider(browser, 1440, 900);
    await rides(primary, guest);
    await history(primary);
    assert.deepEqual(errors, [], "Errors opening rider pages");
  } finally {
    await browser.close();
  }
})().catch(error => {
  if (errors.length) console.error(errors);
  console.error(error);
  process.exitCode = 1;
});
