// Run through scripts/heavy after scripts/ride-lab.sh, with Playwright available.
const assert = require("node:assert/strict");
const simulation = require("./ride-smoke-fixture.cjs");
const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { createInterface } = require("node:readline");
const { chromium, firefox, webkit } = require("playwright");

function launch() {
  switch (process.env.RIDE_BROWSER || "chrome") {
    case "chrome": return chromium.launch({ channel: "chrome", args: ["--enable-unsafe-swiftshader"] });
    case "firefox": return firefox.launch();
    case "webkit": return webkit.launch();
    default: throw Error("Set RIDE_BROWSER to chrome, firefox or webkit");
  }
}

async function smoke(browser, url) {
  const page = await browser.newPage({ reducedMotion: "reduce", viewport: { width: 1280, height: 720 } });
  page.setDefaultTimeout(15000);
  // Headless browsers can still play through the host speakers. Exercise the
  // real Web Audio graph, but render a half second into memory on demand.
  await page.addInitScript(() => {
    window.AudioContext = class extends OfflineAudioContext {
      constructor() {
        super(2, 24000, 48000);
        window.rideAudio = this;
      }
      async resume() {} // The test starts the offline clock with startRendering().
      async close() {} // Offline contexts close when rendering completes.
    };
  });
  const errors = [];
  page.on("pageerror", e => errors.push(e.message));
  page.on("console", m => { if (m.type() === "error") errors.push(m.text()); });
  page.on("request", r => {
    // WebKit reports same-origin blob reads for local JPEGs and downloads.
    if (r.url().startsWith("https://api.open-meteo.com/v1/forecast?")) return;
    if (r.url().startsWith("blob:"+new URL(url).origin+"/")) return;
    if (!r.url().startsWith(url.split("#")[0])) errors.push("Unexpected request to " + r.url());
  });
  let weatherRequests=0;
  await page.route("https://api.open-meteo.com/v1/forecast?*",async route=>{
    const params=new URL(route.request().url()).searchParams;
    assert.equal(params.get("latitude"),"-0.01");
    assert.equal(params.get("longitude"),"0.02");
    weatherRequests++;
    const current={time:Date.now()/1000,temperature_2m:8,surface_pressure:1007,precipitation:1,
      wind_speed_10m:5,wind_direction_10m:180,weather_code:61,is_day:1,cloud_cover:95};
    await route.fulfill({json:{current},headers:{"Access-Control-Allow-Origin":"*"}});
  });
  await page.goto(url);
  await page.locator("#welcome").waitFor();
  await page.keyboard.press("Escape");
  assert.ok(await page.isVisible("#welcome"));
  assert.equal(await page.isVisible("main"), false);
  await page.click("#offline");
  await page.locator("#setup").waitFor();
  assert.equal(await page.inputValue("#graphics"),"auto");
  assert.match(await page.textContent("#graphics option:checked"),/Auto · (Standard|UHD)/);
  await page.selectOption("#graphics","standard");
  assert.equal(await page.locator("#simulate, #demo-choice").count(), 0);
  assert.doesNotMatch(await page.innerText("#setup"), /demo|simulated power/i);
  assert.ok(await page.isDisabled("#start"));
  assert.equal(await page.locator("#worlds button:visible").count(), 8);
  assert.equal(await page.evaluate(()=>performance.getEntriesByType("resource").some(r=>
    /\/(?:world-|road-|bike-|rider\.gz|v1\/)/.test(new URL(r.name).pathname))),false);
  assert.equal(await page.locator("#worlds button").count(), 186);
  const routes = page.locator("#route-groups button");
  await routes.filter({hasText:"Rollers & climbs"}).click();
  assert.equal(await page.locator("#worlds button:visible").count(), 8);
  assert.match(await page.innerText('[data-id="summitpass"]'), /501 m up/);
  await page.setViewportSize({width:375,height:720});
  await routes.filter({hasText:"Grand Prix"}).click();
  assert.equal(await page.locator("#worlds button:visible").count(), 161);
  await page.fill("#gp-search","Nordschleife");
  assert.equal(await page.locator("#worlds button:visible").count(), 2);
  assert.match(await page.innerText('[data-id="gpnordschleife"]'),/20\.832 km/);
  assert.match(await page.innerText('[data-id="gpnurburgring1"]'),/22\.835 km/);
  await page.fill("#gp-search","Green Hell");
  await page.click('[data-id="gpnordschleife"]');
  await page.selectOption("#plan","replay");
  await page.click("#start");
  await page.locator("#course").filter({hasText:"Nordschleife · T13"}).waitFor();
  assert.equal(await page.textContent("#length"),"20832");
  await page.click("#menu");
  await page.fill("#gp-search","");
  await page.selectOption("#gp-era","current");
  assert.equal(await page.locator("#worlds button:visible").count(), 23);
  await page.fill("#gp-search","Suzuka");
  assert.equal(await page.locator("#worlds button:visible").count(), 1);
  await page.click('[data-id="gpsuzuka2"]');
  assert.ok(await page.locator("#setup").evaluate(el=>el.scrollWidth<=el.clientWidth));
  await page.selectOption("#plan","replay");
  await page.click("#start");
  await page.locator("#course").filter({hasText:"Suzuka"}).waitFor();
  await page.locator("#mode").filter({hasText:"One-lap replay"}).waitFor();
  assert.equal(await page.getAttribute("body","data-world"),"grandPrix");
  assert.match(await page.textContent("#course"),/Suzuka/);
  await page.click("#menu");
  await routes.filter({hasText:"Track"}).click();
  assert.equal(await page.locator("#worlds button:visible").count(), 1);
  assert.match(await page.innerText('[data-id="glenmore"]'), /400 m · 29° banks · 0% · Flying 200 m/);
  assert.ok(await page.locator("#setup").evaluate(el=>el.scrollWidth<=el.clientWidth));
  await page.selectOption("#plan", "replay");
  await page.click("#start");
  await page.locator("#mode").filter({hasText:"One-lap replay"}).waitFor();
  await page.locator('body[data-world="glenmore"] #length').filter({hasText:"400"}).waitFor();
  assert.equal(await page.textContent("#length"),"400");
  assert.equal(await page.getAttribute("body","data-world"),"glenmore");
  await page.click("#menu");
  await page.selectOption("#plan", "free");
  await routes.filter({hasText:"Flat"}).click();
  assert.equal(await page.locator("#worlds button:visible").count(), 8);
  assert.equal(await page.locator("#worlds button:visible span").filter({hasText:"Straight · 0%"}).count(),4);
  assert.equal(await page.locator("#worlds button:visible span").filter({hasText:"Bends · 0%"}).count(),4);
  assert.ok(await page.locator("#setup").evaluate(el=>el.scrollWidth<=el.clientWidth));
  await page.click('[data-id="desertstraight"]');
  await page.setViewportSize({width:1280,height:720});
  // Check the shipped client before substituting the test power source.
  for (const mode of ["free", "0"]) {
    await page.selectOption("#plan", mode);
    assert.ok(await page.isDisabled("#start"));
    await page.locator("#settings").evaluate(form => form.requestSubmit());
    assert.ok(await page.isVisible("#setup"));
    assert.equal(await page.isVisible("main"), false);
  }
  await page.selectOption("#plan", "replay");
  await page.click("#start");
  // Both courses use the same replay label. Wait for the new scene.
  await page.locator("#course").filter({hasText:"Desert Straight"}).waitFor();
  await page.locator("#mode").filter({hasText:"One-lap replay"}).waitFor();
  assert.equal(await page.isVisible("#power"), false);
  assert.equal(await page.textContent("#length"),"40000");
  assert.equal(await page.getAttribute("body","data-world"),"dunes");
  assert.doesNotMatch(await page.getAttribute("#profile path","d"),/NaN|Infinity/);
  await page.click("#menu");
  await page.selectOption("#plan", "free");
  assert.ok(await page.isDisabled("#start"));
  console.log("Unpaired rides blocked, recorded lap available without hardware.");

  await simulation.install(page);
  await page.reload();
  await page.click("#offline");
  await page.locator("#setup").waitFor();
  assert.equal(await page.inputValue("#graphics"),"standard");
  await page.selectOption("#graphics","auto");
  await page.click("#start");
  await page.waitForFunction(() => !document.querySelector("main").hidden ||
    document.querySelector("[role=status]").textContent.startsWith("Could not"));
  assert.deepEqual(errors, []);
  assert.ok(await page.isVisible("main section"), await page.textContent("[role=status]"));
  assert.equal(await page.locator("#photos").count(), 0);
  assert.equal(await page.textContent("#play"), "Play");
  assert.equal(await page.textContent("#distance"), "0");
  assert.equal(await page.textContent("#speed"), "28.8");
  assert.equal(await page.textContent("#calories"), "0");
  assert.equal(await page.textContent("#length"), "8000");
  assert.equal(await page.textContent("#lap"), "1");
  const live = await page.isVisible("#power");
  if (process.env.RIDE_REQUIRE_PHYSICS) assert.ok(await page.locator("body[data-physics]").count(), "Missing Swift physics");
  assert.ok(live, "Power slider missing");
  if (live) {
    await page.locator("#effort").press("ArrowRight");
    assert.equal(await page.textContent("#watts"), "210");
  }
  await page.click("#play");
  await page.waitForFunction(() => Number(document.querySelector("#distance").textContent) >= 2);
  await page.waitForFunction(() => Number(document.querySelector("#calories").textContent) > 0);
  assert.equal(await page.isVisible("#workout-callout"),false);
  if (process.env.RIDE_METRICS) {
    const metrics = await page.evaluate(async () => {
      const ms = [];
      let prev = await new Promise(requestAnimationFrame);
      for (let i = 0; i < 120; i++) {
        const now = await new Promise(requestAnimationFrame);
        ms.push(now - prev);
        prev = now;
      }
      ms.sort((a,b) => a - b);
      const assets = performance.getEntriesByType("resource");
      return {
        medianFrameMs: ms[60].toFixed(1), p95FrameMs: ms[113].toFixed(1),
        resourceBytes: assets.reduce((sum, item) => sum + item.encodedBodySize, 0),
        blocks: assets.filter(item => item.name.includes("road-")).length
      };
    });
    assert.equal(metrics.blocks, 5);
    console.log("Initial ride", metrics);
  }
  await page.click("#play");
  const paused = await page.textContent("#distance");
  if (process.env.RIDE_CAPTURE) await page.screenshot({path: process.env.RIDE_CAPTURE});
  for (const camera of ["Wide", "First person", "Drive side", "Chase"]) {
    const result = await page.evaluate(() => {
      // Read pixels in the same task as the draw. WebGL can discard afterwards.
      document.querySelector("#camera").click();
      const gl = document.querySelector("canvas").getContext("webgl2");
      // Sample the same field of view at Standard and UHD. In first person
      // a fixed 64-pixel square can contain only asphalt at double resolution.
      const w = gl.drawingBufferWidth, h = gl.drawingBufferHeight;
      const side = Math.floor(Math.min(w, h) / 4);
      const pixels = new Uint8Array(side * side * 4);
      gl.readPixels((w - side) / 2, (h - side) / 2, side, side, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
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
  assert.equal(await page.textContent("#calories"), "0");
  await page.setViewportSize({ width: 390, height: 844 });
  if (process.env.RIDE_MOBILE_CAPTURE) await page.screenshot({path: process.env.RIDE_MOBILE_CAPTURE});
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
  await page.setViewportSize({width: 1280, height: 720});
  await page.click("#erg");
  assert.equal(await page.textContent("#watts"), "130");
  await page.click("#up");
  assert.equal(await page.textContent("#watts"), "135");
  await page.keyboard.press("e");
  await page.click("#up");
  assert.equal(await page.textContent("#watts"), "210");

  await page.click("#menu");
  assert.equal(await page.locator("#worlds button:visible").count(), 8);
  await page.click('[data-id="alpine"]');
  await page.fill("#ftp", "240");
  await page.locator("#settings summary").filter({hasText:"Garage"}).click();
  assert.equal(await page.locator("#model option").count(),14);
  assert.equal(await page.locator("#stock-build option").count(),27);
  assert.ok(await page.locator("#stock-build option:disabled").count()>0);
  await page.selectOption("#stock-build","ballern67");
  assert.ok(await page.textContent("#stock-detail"));
  await page.selectOption("#model","12");
  assert.equal(await page.inputValue("#stock-build"),"");
  await page.click("#designer > summary");
  await page.locator("#styles summary").filter({hasText:"Rider · Hair"}).click();
  await page.selectOption("#style-hair","Braid");
  await page.locator("#styles summary").filter({hasText:"Rider · Cut"}).click();
  await page.selectOption("#style-jerseyPattern","Raceway");
  await page.locator("#styles summary").filter({hasText:"Bike · Gear"}).first().click();
  await page.selectOption("#style-lights","Rear");
  await page.click("#designer > summary");
  assert.equal(await page.locator("#rider-fit option").count(),5);
  await page.selectOption("#rider-fit","2");
  await page.evaluate(async()=>{
    const canvas=document.createElement("canvas");
    canvas.width=canvas.height=64;
    const c=canvas.getContext("2d");
    c.fillStyle="#33ffcc";
    c.fillRect(0,0,64,64);
    const files=new DataTransfer();
    files.items.add(new File([await new Promise(r=>canvas.toBlob(r))],"club.png"));
    const input=document.querySelector("#print-file");
    input.files=files.files;
    input.dispatchEvent(new Event("change"));
  });
  await page.locator("#clear-print").waitFor();
  await page.selectOption("#wheels","light");
  await page.selectOption("#gear-pack","Tour");
  await page.check("#custom-body");
  await page.fill("#height","171");
  await page.check("#auto-load");
  await page.locator("#garage summary").filter({hasText:"Print layout"}).click();
  await page.fill("#print-name","TEAM");
  await page.fill("#chest-name","CLUB");
  await page.selectOption("#print-panel","Dark");
  await page.selectOption("#position","Drops");
  await page.selectOption("#surface","loose");
  await page.selectOption("#power-source","crank");
  await page.selectOption("#print-side","both");
  await page.locator("#garage summary").filter({hasText:"Saved looks"}).click();
  await page.fill("#look-name","Touring");
  await page.click("#save-look");
  await page.selectOption("#gear-pack","Bare");
  await page.click("#undo-look");
  assert.equal(await page.inputValue("#gear-pack"),"Tour");
  await page.click("#redo-look");
  assert.equal(await page.inputValue("#gear-pack"),"Bare");
  await page.click("#apply-look");
  assert.equal(await page.inputValue("#gear-pack"),"Tour");
  assert.equal(await page.inputValue("#style-hair"),"Braid");
  assert.equal(await page.inputValue("#chest-name"),"CLUB");
  assert.equal(await page.inputValue("#position"),"Drops");
  await page.click("#inspect");
  await page.locator("#spin").waitFor();
  await page.waitForFunction(()=>document.querySelector("#spin").width>350);
  if (process.env.RIDE_STUDIO_CAPTURE) await page.screenshot({path:process.env.RIDE_STUDIO_CAPTURE});
  await page.click("#preview-close");
  await page.locator("#settings summary").filter({hasText:"Garage"}).click();
  await page.getByText("Road, traffic and drafting").click();
  assert.ok(await page.evaluate(() => AudioContext.prototype instanceof OfflineAudioContext));
  assert.equal(await page.isChecked("#sound"), false);
  assert.ok(await page.isChecked("#show-callouts"));
  await page.check("#sound");
  assert.ok(await page.isChecked("#sound"));
  await page.getByText("Road, traffic and drafting").click();
  await page.selectOption("#plan", "library");
  const rides = page.locator("#training-choice option");
  const allRides = await rides.count();
  assert.ok(allRides >= 500);
  const featured = page.locator("#featured-rides button");
  assert.equal(await featured.count(),3);
  assert.match(await featured.first().textContent(),/Classic pick.*Base miles/);
  for (const width of [390,1280]) {
    await page.setViewportSize({width,height:720});
    assert.ok(await page.evaluate(() => {
      const bounds = selector => document.querySelector(selector).getBoundingClientRect();
      const list = bounds("#featured-rides");
      const minimum = bounds("#training-min"), maximum = bounds("#training-max");
      return bounds("#training-search").bottom <= bounds("#training-intensity").top &&
        bounds("#training-intensity").bottom <= maximum.top && minimum.right <= maximum.left &&
        document.querySelector("#training-library").scrollWidth <= document.querySelector("#training-library").clientWidth &&
        maximum.bottom <= list.top && list.bottom <= bounds("#training-choice").top &&
        [...document.querySelectorAll("#featured-rides button")].every(button => {
          const box = button.getBoundingClientRect();
          return box.left >= 0 && box.right <= innerWidth && button.scrollWidth <= button.clientWidth;
        });
    }));
  }
  await page.selectOption("#training-min", "60");
  await page.selectOption("#training-max", "90");
  await page.fill("#ftp", "220");
  const inRange = await rides.count();
  const counts = [];
  for (const level of ["Easy", "Medium", "Hard"]) {
    await page.selectOption("#training-intensity", level);
    const results = await rides.allTextContents();
    assert.ok(results.length && results.every(label => label.includes(" · " + level + " · ")));
    assert.ok((await featured.allTextContents()).every(label => label.includes(level)));
    counts.push(results.length);
  }
  assert.equal(counts.reduce((sum,n) => sum+n), inRange);
  console.log("60–90 minutes at 220 W FTP (easy, medium, hard)", counts);
  await page.selectOption("#training-focus", "Fixed watts");
  await page.fill("#training-search", "Steady 180 W");
  await page.selectOption("#training-intensity", "Easy");
  await page.fill("#ftp", "240"); // Exactly 75%.
  assert.equal(await rides.count(), 3);
  await page.fill("#ftp", "239");
  assert.equal(await rides.count(), 0);
  await page.selectOption("#training-intensity", "Medium");
  assert.equal(await rides.count(), 3);
  await page.fill("#ftp", "189");
  assert.equal(await rides.count(), 0);
  await page.selectOption("#training-intensity", "Hard");
  assert.equal(await rides.count(), 3);
  await page.fill("#ftp", "240");
  await page.click("#training-reset");
  assert.equal(await rides.count(), allRides);
  await page.selectOption("#training-focus", "Heart rate");
  await page.selectOption("#training-max", "45");
  await page.fill("#training-search","Aerobic pulse");
  assert.equal(await rides.count(),3);
  assert.equal(await featured.count(),3);
  for (const name of await featured.allTextContents()) assert.match(name,/Aerobic pulse · (30|40|45) min/);
  await featured.last().click();
  assert.equal(await featured.last().getAttribute("aria-pressed"),"true");
  assert.equal(await page.inputValue("#training-choice"),await featured.last().getAttribute("value"));
  assert.ok(!(await page.locator("#threshold-hr").evaluate(el=>el.validity.valid)));
  await page.fill("#threshold-hr","170");
  assert.match(await page.textContent("#pulse-goal"),/134 bpm/);
  assert.match(await page.getAttribute("#training-source","href"),/trainingpeaks/);
  await page.selectOption("#training-min", "60");
  assert.equal(await page.inputValue("#training-max"), "");
  assert.equal(await rides.count(), 5);
  await page.selectOption("#training-max", "90");
  assert.deepEqual(await rides.allTextContents(), [
    "1:00:00 · Easy · Aerobic pulse · 60 min", "1:15:00 · Easy · Aerobic pulse · 75 min", "1:30:00 · Easy · Aerobic pulse · 90 min"
  ]);
  assert.equal(await featured.count(), 3);
  for (const name of await featured.allTextContents()) assert.match(name, /Aerobic pulse · (60|75|90) min/);
  const savedRide = await page.inputValue("#training-choice");
  if (!process.env.RIDE_URL) {
    await page.selectOption("#training-intensity", "Easy");
    await page.getByRole("button", {name:"Add to My Workouts"}).click();
    await page.getByRole("button", {name:"Remove from My Workouts"}).waitFor();
    await page.click("#training-mine");
    assert.equal(await rides.count(), 1);
    assert.match(await rides.first().textContent(), / · Saved$/);
    assert.equal(await featured.count(), 1);
    await page.selectOption("#training-intensity", "Hard");
    assert.equal(await rides.count(), 0);
    assert.ok(await page.isHidden("#training-save"));
    await page.selectOption("#training-intensity", "Easy");
    assert.equal(await page.inputValue("#training-choice"), savedRide);
    await page.click("#training-mine");
  }
  if (process.env.RIDE_FEATURED_CAPTURE) await page.locator("#training-library").screenshot({path:process.env.RIDE_FEATURED_CAPTURE});
  await page.selectOption("#training-min", "90");
  assert.equal(await rides.count(), 1);
  assert.match(await page.textContent("#preview"), /1:30:00/);
  await page.selectOption("#training-max", "30");
  assert.equal(await page.inputValue("#training-min"), "");
  assert.equal(await featured.count(),1);
  assert.match(await page.textContent("#preview"),/30:00/);
  await page.fill("#training-search","no such ride");
  assert.equal(await rides.count(),0);
  assert.ok(await page.isHidden("#training-featured"));
  assert.equal(await featured.count(),0);
  await page.selectOption("#plan", "winter");
  await page.selectOption("#winter-week", "12");
  assert.equal(await page.locator("#winter-rides button").count(),4);
  await page.locator("#winter-rides button").last().click();
  assert.match(await page.textContent("#preview"),/45:00/);
  assert.match(await page.textContent("#winter-progress"),/0\/52/);
  if (process.env.RIDE_WINTER_CAPTURE) await page.screenshot({path:process.env.RIDE_WINTER_CAPTURE});
  await page.selectOption("#plan", "0");
  if (process.env.RIDE_MENU_CAPTURE) await page.screenshot({path:process.env.RIDE_MENU_CAPTURE});
  await page.click("#start");
  await page.waitForFunction(() => document.getElementById("length").textContent === "24000" &&
    document.getElementById("elapsed").textContent === "00:01");
  assert.ok(await page.isVisible("#workout-callout"));
  assert.match(await page.textContent("#callout-text"), /132 W/);
  if (process.env.RIDE_CALLOUT_CAPTURE) await page.screenshot({path:process.env.RIDE_CALLOUT_CAPTURE});
  for (const [width,height] of [[1280,720],[940,632],[667,375],[390,844]]) {
    await page.setViewportSize({width,height});
    const layout = await page.evaluate(() => {
      const box = selector => document.querySelector(selector).getBoundingClientRect();
      const {left,right,top,bottom} = box(".workout");
      const stats = box("section"), route = box("aside"), controls = box(".controls");
      const skip = box("#skip");
      return {
        fits: left >= 0 && right <= innerWidth && document.documentElement.scrollWidth <= innerWidth,
        clear: innerWidth >= 640
          ? left > stats.right && right < route.left && bottom < innerHeight / 2
          : top > Math.max(stats.bottom,route.bottom) && top > innerHeight / 2,
        controls: bottom < controls.top && controls.bottom <= innerHeight,
        skip: document.elementFromPoint(skip.x+skip.width/2,skip.y+skip.height/2)?.id === "skip"
      };
    });
    assert.deepEqual(layout,{fits:true,clear:true,controls:true,skip:true}, "Workout layout at "+width+" × "+height);
  }
  await page.setViewportSize({width:1280,height:720});
  await page.click("#play");
  assert.equal(await page.isVisible("#workout-callout"),false);
  await page.locator("#trends").waitFor();
  assert.match(await page.textContent("#mean-power"),/ W$/);
  assert.equal(await page.textContent("#watts"), "132");
  await page.click("#up");
  assert.equal(await page.textContent("#watts"), "139");
  await page.click("#play");
  assert.match(await page.textContent("#callout-text"), /139 W/);
  await page.click("#skip");
  assert.match(await page.textContent("#callout-text"), /189 W/);
  assert.ok(await page.evaluate(async () => {
    const mix = await window.rideAudio.startRendering();
    const samples = mix.getChannelData(0);
    return samples.some(sample => Math.abs(sample) > 0.001) &&
      samples.subarray(12000).every(sample => Math.abs(sample) < 0.00001);
  }), "The workout cue should sound briefly and then fall silent");
  assert.equal(await page.textContent("#watts"), "189");
  assert.match(await page.textContent("#step"), /Build/);
  await page.click("#finish");
  await page.locator("#summary").waitFor();
  assert.match(await page.textContent("#description"), /Skipped/);
  assert.equal(await page.textContent("#results dt:text-is('Est. calories') + dd"),
    (await page.textContent("#calories")) + " kcal");
  assert.equal(await page.isVisible("#strava-fit"), false);
  const download = page.waitForEvent("download");
  await page.click("#csv");
  const csv = await download;
  assert.match(csv.suggestedFilename(), /demo-alpine\.csv/);
  const contents = await require("node:fs/promises").readFile(await csv.path(), "utf8");
  assert.match(contents, /\n1,132,\d+,,[\d.]+,[\d.]+,-?[\d.]+,,132\n/);
  await page.click("#again");
  await page.click('[data-id="midnight"]');
  await page.selectOption("#plan", "custom");
  await page.click("#repeat");
  assert.equal(await page.locator("#blocks > div").count(), 4);
  await page.locator("#blocks select").first().selectOption("W");
  await page.locator("#blocks input").nth(1).fill("168");
  await page.click("#save-plan");
  await page.getByText("Saved on device.").waitFor();
  assert.equal(await page.locator("#plan [value=local-0]").count(),1);
  await page.getByText("Road, traffic and drafting").click();
  await page.uncheck("#show-callouts");
  await page.getByText("Road, traffic and drafting").click();
  await page.click("#start");
  await page.waitForFunction(() => document.getElementById("watts").textContent === "168");
  assert.equal(await page.isVisible("#workout-callout"),false);
  await page.click("#play");
  for (let i=0; i<4; i++) await page.click("#skip");
  await page.locator("#summary").waitFor();
  await page.click("#again");
  await page.selectOption("#plan", "replay");
  await page.click("#start");
  await page.waitForFunction(() => document.getElementById("mode").textContent === "One-lap replay");
  assert.equal(await page.isVisible("#power"), false);
  await page.click("#play");
  console.log("Gears, ERG, worlds, workouts, summary, CSV and replay passed.");
  await page.click("#menu");
  for (const file of ["Hamburg","Nikolausfahrt","Hausrunde","Deichrundfahrt","Sonntagsrunde50","Sonntagsrunde100"]) {
    const count=await page.locator("#tracks option").count();
    await page.selectOption("#premade",file);
    await page.waitForFunction(n=>document.querySelector("#tracks").options.length>n,count);
  }
  await page.setInputFiles("#track-file",{name:"Hill.gpx",mimeType:"application/gpx+xml",
    buffer:Buffer.from('<gpx><trk><trkseg><trkpt lat="52" lon="9"><ele>8</ele></trkpt><trkpt lat="52.01" lon="9"><ele>38</ele></trkpt></trkseg></trk></gpx>')});
  await page.getByText(/Hill · Out & back · 2.23 km/).waitFor();
  await page.check("#reverse-route");
  await page.getByText(/Hill · Reverse · Out & back/).waitFor();
  await page.uncheck("#return-route");
  await page.getByText(/Hill · Reverse · 1.11 km · 0 m up/).waitFor();
  await page.uncheck("#reverse-route");
  await page.getByText(/Hill · 1.11 km/).waitFor();
  await page.getByText("Road, traffic and drafting").click();
  await page.check("#traffic");
  await page.uncheck("#sound");
  await page.click("#start");
  await page.waitForFunction(()=>document.getElementById("course").textContent==="Hill" &&
    Number(document.getElementById("distance").textContent)>2);
  assert.equal(await page.textContent("#grade"),"2.7");
  assert.equal(await page.evaluate(()=>document.querySelector("canvas").getContext("webgl2").getError()),0);
  await page.keyboard.press("v");
  await page.waitForFunction(()=>document.querySelector("#course-line").getAttribute("d")?.includes("L"));
  assert.equal(await page.isVisible("#course-map"),true);
  await page.click("#course-map-toggle");
  assert.equal(await page.isVisible("#course-map"),false);
  if (process.env.RIDE_TRACK_CAPTURE) await page.screenshot({path:process.env.RIDE_TRACK_CAPTURE});
  await page.click("#menu");
  await page.click("#roam");
  await page.click("#start");
  await page.locator("#left").waitFor();
  await page.keyboard.down("a");
  await page.waitForFunction(()=>!document.getElementById("split").textContent.endsWith("Heading 0°"));
  await page.keyboard.up("a");
  await page.keyboard.down("b");
  await page.waitForFunction(()=>document.getElementById("speed").textContent==="0.0");
  await page.keyboard.up("b");
  await page.keyboard.down("x");
  await page.keyboard.down("ArrowRight");
  const heading=await page.textContent("#split");
  await page.waitForFunction(initial=>document.querySelector("#split").textContent!==initial,heading);
  await page.keyboard.up("ArrowRight");
  await page.keyboard.up("x");
  await page.keyboard.press("v");
  assert.equal(await page.getAttribute("#streets-map","viewBox"),"-240 -180 480 360");
  await page.click("#play");
  if (process.env.RIDE_ROAM_CAPTURE) await page.screenshot({path:process.env.RIDE_ROAM_CAPTURE});
  console.log("Workout storage, GPX, traffic and free roam controls passed.");
  if (!process.env.RIDE_URL) {
    const addresses=new Set();
    await page.route("**/v1/atlas-tiles/**",async route=>{
      const [x,y]=route.request().url().split("/").slice(-2).map(Number);
      addresses.add(x);
      const tile={version:1,x,y,style:"game",credit:"Atlas "+x,heights:Array(4225).fill(11),
        objects:[{kind:"road",points:[[0,.5],[1,.5]]}]};
      const body=require("node:zlib").deflateRawSync(JSON.stringify({version:1,tile,trees:[[.5,.51,12,4]]}));
      const hash=require("node:crypto").createHash("sha256").update(body).digest("hex");
      await route.fulfill({body,headers:{"X-Atlas-SHA256":hash}});
    });
    await page.click("#menu");
    await page.click("#atlas summary");
    await page.selectOption("#city-start",{label:"Berlin"});
    assert.equal(await page.inputValue("#bearing"),"84");
    assert.equal(await page.inputValue("#lat"),"52.516999");
    await page.fill("#bearing","");
    await page.fill("#lat","-0.010986328");
    await page.fill("#lon","0.02196");
    await page.click("#streets");
    await page.getByText(/Ready · Nearby/).waitFor();
    assert.equal(weatherRequests,0);
    await page.check("#weather");
    await page.click("#start");
    await page.waitForFunction(()=>document.querySelector("#course").textContent==="Atlas streets" &&
      Number(document.querySelector("#distance").textContent)>12);
    await page.click("#play");
    assert.deepEqual([...addresses],[8192,8193]);
    assert.equal(weatherRequests,1);
    assert.match(await page.textContent("#conditions"),/Rain/);
    assert.match(await page.textContent("#credit"),/Atlas 8193/);
    assert.ok((await page.getAttribute("#streets-lines","d")).includes("L"));
    assert.equal(await page.evaluate(()=>document.querySelector("canvas").getContext("webgl2").getError()),0);
    await page.click("#menu");
    const downloading=page.waitForEvent("download");
    await page.click("#download-area");
    const area=await downloading;
    assert.equal(area.suggestedFilename(),"openballern.obarea");
    addresses.clear();
    await page.setInputFiles("#area-file",await area.path());
    await page.getByText(/Local streets ready/).waitFor();
    await page.click("#start");
    await page.waitForFunction(()=>Number(document.querySelector("#distance").textContent)>12);
    await page.click("#play");
    assert.equal(addresses.size,0);
    assert.match(await page.textContent("#credit"),/Atlas 8193/);
    console.log("Online and offline Atlas streaming across a tile seam passed.");
  }
  if (process.env.RIDE_FULL_LAP) {
    // Exercise every block and both sides of the lap seam with the real
    // renderer. A second canvas avoids touching the running ride's state.
    const metrics = await page.evaluate(async () => {
      const {load, readScene, readBike, renderer} = await import("./scene.js");
      const canvas = document.createElement("canvas");
      canvas.style.width = "320px";
      canvas.style.height = "180px";
      document.body.appendChild(canvas);
      const gl = canvas.getContext("webgl2");
      let buffers = 0;
      const create = gl.createBuffer.bind(gl);
      gl.createBuffer = () => { buffers++; return create(); };
      const {worlds, bikes} = await (await fetch("rides.json")).json();
      const model = await load("bike-00.gz").then(readBike);
      const samples = [];
      let sections = 0;
      for (const [index,world] of worlds.entries()) {
        const draw = renderer(gl, readScene(await load("world-" + index + ".gz"), world), model);
        const blocks = Math.ceil(world.length/100);
        for (let i=0; i<=blocks+1; i++) {
          const d = i < blocks ? i*100 : world.length+(i-blocks)*100;
          const deadline = performance.now() + 10000;
          while (!draw(d, d / 500, 0, [{gap:5, distance:d+5, turns:.5}])) {
            if (performance.now() > deadline) throw Error("Road unavailable at " + d);
            await new Promise(resolve => setTimeout(resolve, 10));
          }
          if (d === 0 || d === world.length) {
            const pixels = new Uint8Array(64 * 64 * 4);
            gl.readPixels(128, 58, 64, 64, gl.RGBA, gl.UNSIGNED_BYTE, pixels);
            samples.push(new Set(new Uint32Array(pixels.buffer)).size);
          }
          if (gl.getError()) throw Error("WebGL error at " + d);
          if (d < world.length) sections++;
        }
        draw.dispose();
      }
      return {buffers, samples, sections, expected: worlds.reduce((n,w)=>n+Math.ceil(w.length/100),0)};
    });
    assert.equal(metrics.buffers, 6*24 + 5 + 161);
    assert.equal(metrics.sections, metrics.expected);
    assert.equal(metrics.samples.length, 372);
    assert.ok(metrics.samples.every(n => n > 4));
    console.log("All "+metrics.sections+" blocks and 186 lap seams passed.");
  }
  if (!process.env.RIDE_URL) {
    await page.click("#menu");
    await page.locator("#device > summary").click();
    await page.fill("#new-rider","Second rider");
    await page.click("#create-rider");
    const switchRider=async index=>{
      await Promise.all([page.waitForEvent("load"),page.selectOption("#riders",index)]);
      await page.click("#offline");
      await page.locator("#setup").waitFor();
      assert.equal(await page.inputValue("#riders"),index);
      await page.locator("#device > summary").click();
    };
    await switchRider("1");
    assert.equal(await page.locator("#looks option").count(),0);
    await page.selectOption("#plan", "library");
    await page.click("#training-mine");
    assert.equal(await rides.count(), 0);
    assert.match(await page.textContent("#training-count"), /My Workouts is empty/);
    await switchRider("0");
    assert.equal(await page.locator("#looks option").count(),1);
    await page.selectOption("#plan", "library");
    await page.click("#training-mine");
    // Both the device workout and the library bookmark belong to the first rider.
    const workoutIDs = () => rides.evaluateAll(options => options.map(option => option.value));
    assert.deepEqual(await workoutIDs(), ["local-0", savedRide]);
    assert.match(await rides.first().textContent(), / · Device$/);
    await page.selectOption("#training-choice", savedRide);
    await page.getByRole("button", {name:"Remove from My Workouts"}).click();
    await page.locator("#training-count").filter({hasText:/^Workouts · 1$/}).waitFor();
    assert.deepEqual(await workoutIDs(), ["local-0"]);
    assert.ok(await page.isHidden("#training-save"));
    await page.click("#training-reset");
    assert.equal(await rides.count(), allRides + 1);
    console.log("Local rider, saved workout and saved look isolation passed.");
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
  if (process.env.RIDE_URL) {
    const browser = await launch();
    try { await smoke(browser, process.env.RIDE_URL); } finally { await browser.close(); }
    return;
  }
  const launcher = spawn("./dist/ride-lab/ride-local", ["-no-open","-test-port","1"], { stdio: ["ignore","pipe","inherit"] });
  let browser;
  try {
    const lines = createInterface({input: launcher.stdout});
    const line = await Promise.race([
      once(lines, "line").then(([text]) => text),
      once(launcher, "exit").then(() => { throw Error("Launcher exited early"); })
    ]);
    const url = line.match(/http:\/\/127\.0\.0\.1:\d+\/#launch=[0-9a-f]+/)[0];
    browser = await launch();
    await smoke(browser, url);
  } finally {
    launcher.kill();
    await browser?.close();
  }
}

main().catch(error => { console.error(error); process.exitCode = 1; });
