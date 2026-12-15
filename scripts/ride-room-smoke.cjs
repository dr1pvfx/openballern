// Run only against a disposable loopback server with a staged Website/ride.
// Creates two synthetic accounts and a private workout. Never use live data.
const { chromium } = require("playwright");
const { randomBytes, randomUUID } = require("node:crypto");
const assert = require("node:assert/strict");
const target = new URL(process.argv[2]);
assert.equal(target.protocol, "http:");
assert.equal(target.hostname, "127.0.0.1");
const url = target.origin + "/ride/";
const code = randomBytes(5).toString("hex");
const errors = [];

async function post(page, path, data) {
  const res = await page.request.post(target.origin + "/v1/" + path,
    {headers: {"X-Companion":"web"}, data, maxRedirects:0});
  assert.equal(res.status(), 200, path + " failed");
}

async function rider(browser, name) {
  const page = await browser.newPage({reducedMotion:"reduce"});
  page.setDefaultTimeout(9000);
  page.on("pageerror", error => errors.push(error.message));
  page.on("console", msg => { if (msg.type() === "error") errors.push(msg.text()); });
  const username = name + code;
  await post(page, "register", {username, name, email:username+"@example.invalid", password:randomBytes(18).toString("hex")});
  await page.goto(url);
  await page.locator("main section").waitFor();
  return page;
}

async function join(page) {
  await page.click("#online");
  await page.fill("#code", code);
  await page.click("#join button");
  await page.locator("#group").waitFor({state:"hidden"});
}

async function bikeRide(page) {
  // Synthetic notification source. Deliberately exposes no write characteristic.
  await page.addInitScript(() => {
    const device = new EventTarget();
    const channel = new EventTarget();
    channel.startNotifications = async () => {
      channel.value = new DataView(new Uint8Array([0x44,2,0,0,172,0,191,0,145]).buffer);
      channel.dispatchEvent(new Event("characteristicvaluechanged"));
    };
    device.gatt = {
      async connect() { return this; },
      async getPrimaryService(id) {
        if (id !== 0x1826) throw Error();
        return this;
      },
      async getCharacteristic(id) {
        if (id !== 0x2ad2) throw Error();
        return channel;
      },
      disconnect() {}
    };
    Object.defineProperty(navigator,"bluetooth",{value:{requestDevice:async () => device}});
  });
  await page.reload();
  await page.click("#menu");
  await page.click("#bike");
  await page.getByText("191 W · 86 rpm").waitFor();
  await page.click("#start");
  await page.waitForFunction(() => document.getElementById("elapsed").textContent === "00:01");
  assert.equal(await page.textContent("#watts"), "191");
  assert.match(await page.textContent("#signal"),/145 bpm/);
  await page.getByText(/Paused · Check power/).waitFor();
  assert.equal(await page.textContent("#play"), "Play");
  assert.equal(await page.isVisible("#power"),false);
  await page.click("#finish");
  const download = page.waitForEvent("download");
  await page.click("#fit");
  const file = await require("node:fs/promises").readFile(await (await download).path());
  assert.equal(file.subarray(8,12).toString(),".FIT");
  page.once("dialog", dialog => dialog.accept());
  await page.click("#save");
  await page.getByText("Saved to Companion.").waitFor();
  const library = await page.request.get(target.origin+"/v1/companion",{headers:{"X-Companion":"web"}});
  const data = await library.json();
  assert.equal(data.rides.length,1);
  const ride = data.rides[0];
  assert.ok(ride.hasFit && ride.hasCsv);
  assert.equal(ride.average,191);
  const saved = await page.request.get(target.origin+"/v1/companion/rides/"+ride.id+"/fit",{headers:{"X-Companion":"web"}});
  assert.deepEqual(await saved.body(),file);
  console.log("Read-only bike notifications, stale pause and private FIT/CSV upload passed.");
}

async function check(browser) {
  const a = await rider(browser, "Apple");
  const b = await rider(browser, "Pear");
  await post(a, "companion/profile", {name:"Apple", weight:64, ftp:275, height:167, weeklyMinutes:90, preferredWorld:"dunes"});
  await post(a, "companion/workouts", {id:randomUUID(), name:"Club ride",
    blocks:[{id:randomUUID(), name:"Tempo", seconds:90, percent:80, absolute:false}]});
  await a.click("#menu");
  await a.click("#companion");
  await a.locator('button[data-id="dunes"][aria-pressed=true]').waitFor();
  assert.equal(await a.inputValue("#ftp"), "275");
  await a.selectOption("#plan", "saved-0");
  await a.click('[data-id="azure"]');
  await a.click("#start");
  await a.waitForFunction(() => document.getElementById("watts").textContent === "220");
  await b.click("#play");
  await join(a);
  await join(b);
  await a.waitForFunction(() => document.getElementById("online").textContent === "2 in ride");
  await a.click("#online");
  await a.getByText(/Pear · \d+ W/).waitFor();
  await a.click("#peers button:text('Cheer')");
  await b.click("#online");
  await b.getByText("Apple cheered you on!").waitFor();
  await a.click("#peers button:text('Hide')");
  assert.equal(await a.locator("#peers button").count(), 0);
  await b.click("#leave");
  await a.waitForFunction(() => document.getElementById("online").textContent === "1 in ride");
  await join(b);
  await a.waitForFunction(() => document.getElementById("online").textContent === "2 in ride");
  await post(b,"logout",{});
  await b.waitForFunction(() => document.getElementById("online").textContent === "Reconnect");
  await a.click("#leave");
  await bikeRide(a);
  assert.deepEqual(errors, []);
  console.log("Companion setup, shared room, cheers, hiding, rejoin and logout passed.");
}
async function main() {
  const browser = await chromium.launch({channel:"chrome",args:["--enable-unsafe-swiftshader"]});
  try { await check(browser); } finally { await browser.close(); }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
