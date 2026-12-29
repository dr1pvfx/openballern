// Run only against a disposable loopback server with a staged Website/ride.
// Creates two synthetic accounts and a private workout. Never use live data.
const { chromium } = require("playwright");
const simulation = require("./ride-smoke-fixture.cjs");
const { randomBytes, randomUUID } = require("node:crypto");
const assert = require("node:assert/strict");
const target = new URL(process.argv[2]);
assert.equal(target.protocol, "http:");
assert.equal(target.hostname, "127.0.0.1");
const url = target.origin + "/ride/";
const code = randomBytes(5).toString("hex");
const errors = [];
const launchers = [];
const media = process.env.RIDE_MEDIA === "1";
const desktop = process.env.RIDE_DESKTOP === "1";

async function launch() {
  const cmd = require("node:child_process").spawn("./dist/ride-lab/ride-local",
    ["-no-open", "-test-port", target.port], {stdio:["ignore","pipe","inherit"]});
  launchers.push(cmd);
  const once = require("node:events").once;
  const [line] = await Promise.race([
    once(require("node:readline").createInterface({input:cmd.stdout}), "line"),
    once(cmd, "exit").then(() => { throw Error("Launcher exited early"); })
  ]);
  return line.match(/http:\/\/127\.0\.0\.1:\d+\/#launch=[0-9a-f]{64}/)[0];
}

async function post(page, path, data) {
  const res = await page.request.post(target.origin + "/v1/" + path,
    {headers: {"X-Companion":"web"}, data, maxRedirects:0});
  assert.equal(res.status(), 200, path + " failed");
}

async function rider(browser, name) {
  const page = await browser.newPage({reducedMotion:"reduce"});
  await simulation.install(page);
  page.setDefaultTimeout(9000);
  page.on("pageerror", error => errors.push(error.message));
  page.on("console", msg => { if (msg.type() === "error") errors.push(msg.text()); });
  const username = name + code;
  const email = username+"@example.invalid";
  const password = randomBytes(18).toString("hex");
  await post(page, "register", {username, name, email, password});
  await page.goto(desktop && name !== "Plum" ? await launch() : url);
  let sockets=0;
  page.on("websocket", ws=>{ if (ws.url().includes("/v1/ride?")) sockets++; });
  if (name==="Apple" && !desktop) {
    await page.click("#offline");
    await page.click("#start");
    await page.locator("main section").waitFor();
    assert.equal(sockets,0,"A remembered Companion cookie must not override Continue offline");
    await page.reload();
  }
  await page.click("#welcome-login");
  if (desktop && name !== "Plum") {
    assert.equal(new URL(page.url()).hash,"");
    await page.fill("[name=identity]",email);
    await page.fill("[name=password]",password);
    await page.click("#signin .primary");
    await page.locator("#setup").waitFor();
    assert.equal((await page.context().cookies(page.url())).filter(c=>c.name.includes("launcher")).length,0);
  }
  await page.locator("#setup").waitFor();
  assert.match(await page.textContent("#sync"), /saved workouts/);
  assert.equal(await page.isVisible("main"),false);
  assert.equal(await page.locator("#simulate, #demo-choice").count(), 0);
  if (name==="Apple") {
    await page.selectOption("#plan","replay");
    await page.click("#start");
    await page.locator("#mode").filter({hasText:"One-lap replay"}).waitFor();
    assert.equal(sockets,0,"Replaying a lap must not publish a live ride");
    await page.click("#menu");
    await page.selectOption("#plan","free");
  }
  await page.click("#start");
  await page.locator("main section").waitFor();
  await page.locator("#online").filter({hasText:/in ride/}).waitFor();
  return page;
}

async function join(page) {
  await page.click("#online");
  await page.fill("#code", code);
  await page.click("#join button");
  await page.locator("#group").waitFor({state:"hidden"});
}

function simulatedBluetooth() {
  if (window.podPress) return;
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
  const click=new EventTarget(), events=new EventTarget();
  click.name="Zwift Click";
  const subscribed=[];
  window.podWrites=[];
  window.podPress=(v=255)=>{
    events.value=new DataView(Uint8Array.from([0x23,8,v,v===255?223:255,3]).buffer);
    events.dispatchEvent(new Event("characteristicvaluechanged"));
  };
  click.gatt={
    uuid:"00000001-19ca-4651-86e5-fa29dcdd09d1",
    async connect(){return this;},
    async getPrimaryServices(){
      return window.trainerPod?[this,{uuid:"00001826-0000-1000-8000-00805f9b34fb"}]:[this];
    },
    async getCharacteristic(id) {
      const n=Number(id[7]);
      if (n===3) return {properties:{writeWithoutResponse:true},async writeValueWithoutResponse(bytes){
        window.podWrites.push([subscribed.slice(),Array.from(bytes)]);
      }};
      const channel=n===2?events:new EventTarget();
      channel.startNotifications=async()=>subscribed.push(n);
      return channel;
    },
    disconnect(){}
  };
  Object.defineProperty(navigator,"bluetooth",{value:{requestDevice:async ({filters}) =>
    filters.some(f=>f.services.includes(0xfc82)) ? click : device}});
}

async function pairClick(page) {
  await page.locator("#bike-tools summary").filter({hasText:"Click controller"}).click();
  await page.selectOption("#click-mode","left");
  await page.evaluate(()=>{window.trainerPod=true;});
  await page.click("#click-connect");
  await page.locator("#click-status").filter({hasText:"Could not pair"}).waitFor();
  assert.deepEqual(await page.evaluate(()=>window.podWrites),[]);
  await page.evaluate(()=>{window.trainerPod=false;});
  await page.click("#click-connect");
  await page.locator("#click-connect").filter({hasText:"Disconnect Click"}).waitFor();
  assert.deepEqual(await page.evaluate(()=>window.podWrites),[[[2,4],[82,105,100,101,79,110,2,3]]]);
  await page.evaluate(()=>window.podPress());
  await page.locator("#click-status").filter({hasText:"Click ready"}).waitFor();
}

async function bikeRide(page) {
  // Use the unmodified client for all measured rides.
  await simulation.remove(page);
  // Synthetic notification source. Deliberately exposes no write characteristic.
  await page.addInitScript(simulatedBluetooth);
  const uploads = [];
  await page.route("**/v1/connections", r => r.fulfill({json:{providers:[
    {id:"strava",connected:true,available:true,autoUpload:true,account:"fixture"}
  ]}}));
  await page.route("**/v1/connections/strava/uploads", r => {
    uploads.push(r.request());
    return r.fulfill({json:{status:"complete"}});
  });
  await page.reload();
  await page.click("#welcome-login");
  await page.locator("#setup").waitFor();
  assert.equal(await page.inputValue("#ftp"),"275");
  assert.ok(await page.isChecked("#strava-auto"));
  assert.ok(await page.isDisabled("#start"));
  await pairClick(page);
  await page.click("#bike");
  await page.getByText("191 W · 86 rpm").waitFor();
  await page.locator("#tuning > summary").click();
  await page.fill("#trainer-name","Studio trainer");
  await page.fill("#shift-curve label:first-child input","1.2");
  await page.click("#store-trainer");
  await page.getByText("Saved locally · Studio trainer").waitFor();
  await page.click("#reset-shifting");
  await page.click("#use-trainer");
  assert.equal(await page.inputValue("#shift-curve label:first-child input"),"1.2");
  await page.locator("#device > summary").click();
  await page.check("#remember");
  await page.click("#start");
  await page.waitForFunction(() => document.getElementById("elapsed").textContent === "00:01");
  await page.click("#play");
  await page.click("#menu");
  await page.locator("#recover").waitFor();
  await page.reload();
  await page.click("#welcome-login");
  await page.locator("#setup").waitFor();
  assert.equal(await page.inputValue("#ftp"),"275");
  assert.ok(await page.isDisabled("#start"));
  await page.click("#bike");
  await page.getByText("191 W · 86 rpm").waitFor();
  await page.click("#recover");
  await page.waitForFunction(()=>document.getElementById("mode").textContent.includes("Bike"));
  await page.click("#play");
  assert.equal(await page.textContent("#watts"), "191");
  assert.match(await page.textContent("#signal"),/145 bpm/);
  assert.equal(await page.textContent("#mean-pulse"),"145 bpm");
  await page.getByText(/Paused · Check power/).waitFor();
  assert.equal(await page.textContent("#play"), "Play");
  assert.equal(await page.isVisible("#power"),false);
  await page.click("#finish");
  await page.locator("#results").getByText("First spin").waitFor();
  assert.ok(await page.isChecked("#fit-map"));
  assert.equal(uploads.length,0,"Recovered recordings require manual export");
  assert.equal(await page.textContent("#strava-description"),
    "Recorded with openballern · https://ballern.finn.wtf\nVirtual Ride. Speed and distance are simulated from recorded power.");
  const download = page.waitForEvent("download");
  await page.click("#fit");
  const file = await require("node:fs/promises").readFile(await (await download).path());
  assert.equal(file.subarray(8,12).toString(),".FIT");
  const uploadURL = "https://www.strava.com/upload/select";
  await page.context().route("https://www.strava.com/**", route => route.fulfill({ contentType: "text/html", body: "Test upload" }));
  const [copy, tab] = await Promise.all([
    page.waitForEvent("download"), page.context().waitForEvent("page", { timeout: 9000 }), page.click("#strava-fit")
  ]);
  assert.match(copy.suggestedFilename(), /\.fit$/);
  assert.deepEqual(await require("node:fs/promises").readFile(await copy.path()), file);
  await tab.waitForURL(uploadURL);
  assert.equal(await tab.evaluate(() => window.opener === null && !document.referrer), true);
  await tab.close();

  // Companion always stores the coordinate-free FIT, even with mapped downloads on.
  await page.uncheck("#fit-map");
  const plainDownload = page.waitForEvent("download");
  await page.click("#fit");
  const plain = await require("node:fs/promises").readFile(await (await plainDownload).path());
  assert.equal(plain.subarray(8,12).toString(), ".FIT");
  assert.notDeepEqual(plain, file);
  await page.check("#fit-map");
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
  assert.deepEqual(await saved.body(), plain);
  await page.click("#again");
  await page.evaluate(()=>{
    navigator.bluetooth.requestDevice=async ({filters})=>{
      const primary=filters[0].services[0];
      if (![0x1818,0x1816].includes(primary)) throw Error();
      const meter=primary===0x1818,device=new EventTarget(),channel=new EventTarget();
      let pulse;
      device.gatt={
        async connect(){return this;},
        async getPrimaryService(id){if (id!==primary) throw Error();return this;},
        async getCharacteristic(id){if(id!==(meter?0x2a63:0x2a5b)) throw Error();return channel;},
        disconnect(){clearInterval(pulse);}
      };
      channel.startNotifications=async()=>{
        let rev=0;
        const emit=()=>{
          const bytes=meter ? [0,0,204,0] : [2,rev,rev>>8,0,3*rev];
          channel.value=new DataView(Uint8Array.from(bytes).buffer);
          channel.dispatchEvent(new Event("characteristicvaluechanged"));
          rev++;
        };
        emit();
        pulse=setInterval(emit,750);
      };
      return device;
    };
  });
  await page.click("#meter");
  await page.locator("#settings").evaluate(form => form.requestSubmit());
  assert.ok(await page.isVisible("#setup"), "Power without cadence cannot start a ride");
  await page.click("#cadence");
  await page.getByText("204 W · 80 rpm").waitFor();
  await page.click("#start");
  await page.waitForFunction(()=>document.querySelector("#watts").textContent==="204");
  await page.waitForFunction(()=>document.querySelector("#elapsed").textContent!=="00:00");
  assert.equal(await page.isVisible("#control"),false);
  await page.click("#online");
  await page.check("#ranked");
  await page.fill("#code",code);
  await page.click("#join button");
  await page.waitForSelector("#group",{state:"hidden"});
  await page.click("#online");
  await page.locator("#account").filter({hasText:"Measured"}).waitFor();
  await page.click("#leave");
  await page.locator("#group").waitFor({state:"hidden"});
  await page.click("#finish");
  await page.locator("#strava-status").filter({hasText:"Virtual Ride uploaded to Strava."}).waitFor();
  assert.equal(uploads.length,1);
  assert.equal(uploads[0].method(),"POST");
  const headers = uploads[0].headers();
  assert.ok(headers["x-rider-id"]);
  assert.equal(headers["x-companion"],"web");
  assert.equal(headers["x-openballern-auto-upload"],"1");
  assert.match(headers["content-type"],/^multipart\/form-data; boundary=/);
  assert.equal(await page.isVisible("#strava-fit"),false);
  console.log("Bike notifications, recovery, rewards, FIT/CSV upload, measured class and automatic Strava upload passed.");
}

async function check(browser) {
  const a = await rider(browser, "Apple");
  const b = await rider(browser, "Pear");
  await post(a, "companion/profile", {name:"Apple", weight:64, ftp:275, height:167, weeklyMinutes:90, preferredWorld:"dunes"});
  await post(a, "companion/workouts", {id:randomUUID(), name:"Club ride",
    blocks:[{id:randomUUID(), name:"Tempo", seconds:90, percent:80, absolute:false}]});
  const track='<gpx><trk><trkseg><trkpt lat="52" lon="9"><ele>8</ele></trkpt><trkpt lat="52.01" lon="9"><ele>38</ele></trkpt></trkseg></trk></gpx>';
  await post(a,"companion/routes",{name:"Hill",gpx:track});
  await a.click("#menu");
  await a.selectOption("#plan", "library");
  await a.click("#training-mine");
  await a.fill("#training-search", "Club ride");
  await a.locator("#training-choice option").filter({hasText:"Club ride"}).waitFor({state:"attached"});
  assert.ok(await a.isHidden("#training-save"));
  assert.ok(await a.isHidden("#training-source"));
  await a.click("#training-reset");
  await a.click("#companion");
  await a.locator('button[data-id="dunes"][aria-pressed=true]').waitFor();
  assert.equal(await a.inputValue("#ftp"), "275");
  assert.equal(await a.inputValue("#rider-fit"),"1");
  await a.getByText(/Garage ·/).click();
  await a.selectOption("#model","3");
  await a.getByText(/Garage ·/).click();
  const route=await a.locator("#tracks option").last().getAttribute("value");
  await a.selectOption("#tracks",route);
  await a.getByText(/Hill · Out & back/).waitFor();
  await a.uncheck("#return-route");
  await a.getByText(/Hill · 1.11 km/).waitFor();
  assert.equal(await a.inputValue("#tracks"),"gpx-"+route.slice(7));
  await a.route("**/v1/connections",r=>r.fulfill({json:{providers:[
    {id:"strava",connected:true,available:true,readRides:true,account:"fixture"}
  ]}}));
  await a.route("**/v1/connections/strava/rides",r=>{
    const body=r.request().postDataJSON();
    assert.ok(r.request().headers()["x-rider-id"]);
    assert.equal(body.account,"fixture");
    if (body.page===1) return r.fulfill({json:{rides:[],more:true}});
    if (body.page===2) return r.fulfill({json:{rides:[{name:"Hill",distance:1110,selection:"choice"}],more:false}});
    assert.equal(body.selection,"choice");
    return r.fulfill({json:{id:route.slice(7)}});
  });
  await a.click("#strava summary");
  await a.click("#browse-rides");
  await a.click("#older-rides");
  a.once("dialog", dialog=>dialog.accept());
  await a.click("#import-ride");
  await a.locator("#import-message").filter({hasText:"Route ready"}).waitFor();
  assert.equal(await a.inputValue("#tracks"),"gpx-"+route.slice(7));
  console.log("Strava pagination and route import with a synthetic provider passed.");
  await a.selectOption("#plan","custom");
  await a.fill("#plan-name","Saved from ride");
  a.once("dialog", dialog=>dialog.accept());
  await a.click("#push-plan");
  await a.locator("#plan-status").getByText("Saved to Companion.").waitFor();
  await a.selectOption("#plan", {label:"Companion · Club ride"});
  await a.click('[data-id="azure"]');
  await a.click("#start");
  await a.waitForFunction(() => document.getElementById("watts").textContent === "220");
  await b.click("#play");
  await a.click("#online");
  await a.locator("#social summary").click();
  await a.fill("#friend","Pear"+code);
  await a.click("#invite button");
  await a.getByText(/outgoing/).waitFor();
  await a.click("#close-group");
  await b.click("#online");
  await b.locator("#social summary").click();
  await b.click("#friends button:text('Accept')");
  await b.locator("#friends button:text('Join')").waitFor();
  await b.fill("#event-title","Crossplay");
  const starts=new Date(Date.now()+300000);
  starts.setMinutes(starts.getMinutes()-starts.getTimezoneOffset());
  await b.fill("#event-date",starts.toISOString().slice(0,16));
  await b.fill("#guests","Apple"+code);
  await b.click("#schedule button");
  await b.locator("#events").getByText(/Crossplay/).waitFor();
  b.once("dialog",acceptDialog);
  await b.click("#events button:text('Join')");
  await b.locator("#invite-start").filter({hasText:"Invite-only"}).waitFor();
  await b.click("#cancel");
  await b.locator("#online").filter({hasText:/in ride/}).waitFor();
  console.log("Matching native GPX fingerprint, workout save, friends and scheduled ride review passed.");
  const positions=[],tiles=[];
  a.on("request",r=>{if (/\/v1\/(atlas-tiles|maps\/game)\//.test(r.url())) tiles.push(r.url());});
  a.on("websocket",socket=>{
    if (!socket.url().includes("/v1/ride?")) return;
    socket.on("framesent",({payload})=>{
      const data=JSON.parse(payload);
      if (data.type==="tick" && data.publicRide) positions.push(data);
    });
  });
  for (const p of [a,b]) {
    await p.click("#menu");
    if (p===a) {
      await p.selectOption("#premade","Hamburg");
      await p.locator("#route-info").filter({hasText:"Hamburg"}).waitFor();
      assert.equal(await p.isVisible("#atlas-choice"),true);
      assert.equal(await p.isChecked("#atlas-stream"),true);
      await p.uncheck("#atlas-stream");
      await p.check("#reverse-route");
      assert.equal(await p.isChecked("#atlas-stream"),false,"Reversing a public GPX must keep its opt-out");
    }
    await p.setInputFiles("#track-file",{name:"Hill.gpx",mimeType:"application/gpx+xml",buffer:Buffer.from(track)});
    await p.getByText(/Hill · Out & back/).waitFor();
    assert.equal(await p.isChecked("#atlas-stream"),false);
    if (p===b) await p.check("#reverse-route");
    await p.click("#start");
    await p.waitForFunction(()=>document.querySelector("#course").textContent.includes("Hill"));
    await p.click("#course-map-toggle");
  }
  for (const p of [a,b]) {
    await p.waitForFunction(()=>document.querySelector("#online").textContent==="1 in ride" &&
      document.querySelector("#course-peers").getAttribute("d")?.includes("M"));
  }
  assert.ok(positions.length>0 && positions.every(t=>t.liveMap && t.friends &&
    Number.isFinite(t.routeBearing) && t.latitude>=52 && t.latitude<=52.01));
  await join(a);
  await a.click("#play");
  await b.waitForTimeout(600);
  await b.click("#online");
  await b.locator("#social summary").click();
  b.once("dialog", d=>d.accept());
  await b.click("#friends button:text('Join')");
  await b.locator("#setup").waitFor();
  assert.ok(positions.some(t=>t.paused && t.liveMap && t.friends));
  assert.equal(await b.isChecked("#reverse-route"),false,"Join picks the matching local GPX direction");
  await b.click("#start");
  await b.waitForFunction(()=>document.querySelector("#online").textContent==="2 in ride");
  await a.click("#play");
  assert.deepEqual(tiles,[],"Online workouts must not disclose a private GPX to the map service without permission");
  console.log("Public GPX markers, heading, paused coded ride and matching friend route passed.");
  let localPack;
  for (const p of [a,b]) {
    await p.route("**/v1/atlas-tiles/**",async route=>{
      const [x,y]=route.request().url().split("/").slice(-2).map(Number);
      const tile={version:1,x,y,style:"game",credit:"Fixture",heights:Array(4225).fill(10),
        objects:[{kind:"road",points:[[0,.5],[1,.5]]}]};
      const trees=[];
      if (x===8192 && y===8192) {
        tile.objects.push({kind:"road",points:[[.48,.4],[.48,.6]]});
        for (const side of [-1,1]) for (let n=0;n<6;n++) {
          const u=.46+n*.012,v=.5+side*.008,w=v+side*.006;
          tile.objects.push({kind:"building",height:8+2*n,color:side===1?"#995f4a":"#ffc974",
            points:[[u,v],[u+.006,v],[u+.006,w],[u,w]]});
          trees.push([u,.5+side*.004,6,2]);
        }
      }
      const body=require("node:zlib").deflateRawSync(JSON.stringify({version:1,tile,trees}));
      const hash=require("node:crypto").createHash("sha256").update(body).digest("hex");
      if (x===8192 && y===8192 && !localPack) {
        const header=Buffer.from(JSON.stringify({version:1,lat:-.010986328,lon:.01,
          items:[{path:"atlas-tiles/8192/8192",size:body.length,hash}]}));
        const size=Buffer.alloc(4);
        size.writeUInt32LE(header.length);
        localPack=Buffer.concat([size,header,body]);
      }
      await route.fulfill({body,headers:{"X-Atlas-SHA256":hash}});
    });
  }
  // The other rider does not have this file. Keep the current ride and
  // request streets only after confirming the fallback on a second click.
  const unowned='<gpx><trk><trkseg><trkpt lat="-0.010986328" lon="0.01"/><trkpt lat="-0.010986328" lon="0.02"/></trkseg></trk></gpx>';
  await a.click("#menu");
  await a.setInputFiles("#track-file",{name:"Unowned.gpx",mimeType:"application/gpx+xml",buffer:Buffer.from(unowned)});
  await a.getByText(/Unowned · Out & back/).waitFor();
  assert.equal(await a.isChecked("#atlas-stream"),false);
  await a.check("#atlas-stream");
  assert.deepEqual(tiles,[],"Choosing scenery alone must not request tiles");
  await a.click("#start");
  await a.locator("#course").filter({hasText:"Unowned"}).waitFor();
  await a.locator("#credit").filter({hasText:"Fixture"}).waitFor();
  await a.waitForFunction(()=>document.getElementById("watts").textContent==="220");
  assert.ok(tiles.some(url=>url.includes("/atlas-tiles/8192/8192")));
  if (process.env.RIDE_ATLAS_CAPTURE) await a.screenshot({path:process.env.RIDE_ATLAS_CAPTURE});
  console.log("GPX scenery consent, generated terrain, attribution and workout passed.");
  await a.waitForFunction(()=>document.querySelector("#online").textContent==="1 in ride");
  await b.waitForTimeout(600);
  await b.click("#online");
  await b.locator("#social summary").click();
  let prompted=false;
  async function declineTiles(dialog) {
    if (dialog.message().includes("isn’t loaded")) { prompted=true; await dialog.dismiss(); }
    else await dialog.accept();
  }
  b.on("dialog",declineTiles);
  await b.click("#friends button:text('Join')");
  await b.locator("#social-status").filter({hasText:"Choose a friend"}).waitFor();
  b.off("dialog",declineTiles);
  assert.ok(prompted);
  assert.equal(await b.isVisible("#setup"),false);
  b.on("dialog",acceptDialog);
  await b.click("#friends button:text('Join')");
  await b.locator("#setup").waitFor();
  b.off("dialog",acceptDialog);
  await b.locator("#invite-start").filter({hasText:"Atlas streets"}).waitFor();
  await b.click("#start");
  await b.locator("#course").filter({hasText:"Atlas streets"}).waitFor();
  await b.waitForFunction(()=>document.getElementById("map-peers").getAttribute("d")?.includes("M"));
  console.log("Missing GPX asks before loading streets and starts only after review.");
  if (media) {
    await a.addInitScript(simulatedBluetooth);
    await a.reload();
    await a.click("#welcome-login");
    await pairClick(a);
    await a.check("#click-talk");
  } else {
    await a.click("#menu");
    const before=tiles.length;
    await a.setInputFiles("#area-file",{name:"Hill.obarea",mimeType:"application/octet-stream",buffer:localPack});
    await a.locator("#atlas-message").filter({hasText:"GPX scenery ready"}).waitFor({state:"attached"});
    assert.equal(await a.isChecked("#atlas-stream"),false);
    await a.click("#start");
    await a.locator("#credit").filter({hasText:"Fixture"}).waitFor();
    await a.locator("#course").filter({hasText:"Unowned"}).waitFor();
    await a.waitForFunction(()=>document.querySelector("#elapsed").textContent==="00:01");
    assert.equal(tiles.length,before,"Opening a local area must not make any map requests");
    await a.click("#menu");
    console.log("Local GPX scenery with no network fallback passed.");
  }
  await a.click("#atlas summary");
  await a.fill("#lat","-0.010986328");
  await a.fill("#lon","0.01");
  await a.click("#streets");
  await a.getByText(/Ready · Nearby/).waitFor();
  await a.click("#start");
  await a.getByText("Atlas streets",{exact:true}).waitFor();
  // After reloading for the synthetic controller this is the first ride.
  if (media) {
    await a.locator("#play").filter({hasText:"Play"}).click();
  }
  await a.click("#online");
  await a.fill("#code",code);
  assert.equal(await a.locator("#join").evaluate(el=>el.checkValidity()),true);
  await a.check("#band");
  await a.click("#join button");
  await a.waitForFunction(()=>document.querySelector("#online").textContent==="1 in ride");
  // Two independent street starts must share a room, even without a friend invitation.
  await b.click("#menu");
  if (!await b.locator("#atlas").evaluate(el=>el.open)) await b.click("#atlas summary");
  await b.fill("#lat","-0.010986328");
  await b.fill("#lon","0.01010");
  await b.click("#streets");
  await b.getByText(/Ready · Nearby/).waitFor();
  await b.click("#start");
  await b.getByText("Atlas streets",{exact:true}).waitFor();
  await b.click("#online");
  await b.fill("#code",code);
  await b.check("#band");
  await b.click("#join button");
  await b.waitForFunction(()=>document.querySelector("#draft").textContent.includes("Group pace"));
  await a.click("#online");
  await a.locator("#peers").getByText(/Pear · .* m$/).waitFor();
  await a.click("#peers button:text('Cheer')");
  await b.click("#online");
  await b.getByText("Apple cheered you on!").waitFor();
  for (const p of [a,b]) await p.click("#close-group");
  if (media) {
    for (const p of [a,b]) {
      await p.click("#online");
      await p.click("#listen");
      await p.getByText(/Listening within/).waitFor();
      await p.click("#close-group");
    }
    await a.bringToFront();
    await a.evaluate(()=>window.podPress(239));
    await b.locator("#neighbors audio").waitFor({state:"attached"});
    await a.evaluate(()=>window.podPress(191));
    await b.locator("#neighbors audio").waitFor({state:"detached"});
    await b.click("#video");
    await a.locator("#neighbors video").waitFor({state:"attached"});
    await b.click("#play");
    await a.locator("#neighbors video").waitFor({state:"detached"});
    await b.click("#play");
    await a.click("#media-off");
    console.log("Atlas proximity camera, Click push-to-talk and pause teardown passed.");
  }
  await b.click("#online");
  await b.click("#leave");
  await a.waitForFunction(()=>document.querySelector("#online").textContent==="1 in ride");
  console.log("Independent Atlas starts, live range, pacing and cheers passed.");
  await b.click("#online");
  await b.locator("#social summary").click();
  b.on("dialog",acceptDialog);
  function acceptDialog(d) {return d.accept();}
  await b.click("#friends button:text('Join')");
  await b.locator("#setup").waitFor();
  b.off("dialog",acceptDialog);
  await b.click("#start");
  await b.getByText("Atlas streets",{exact:true}).waitFor();
  await b.click("#online");
  assert.equal((await b.inputValue("#code")).toLowerCase(),code);
  await b.click("#close-group");
  for (const p of [a,b]) {
    await p.waitForFunction(()=>document.querySelector("#online").textContent==="2 in ride" &&
      document.getElementById("map-peers").getAttribute("d")?.includes("M"));
  }
  for (const p of [a,b]) {
    await p.click("#online");
    await p.click("#leave");
  }
  for (const p of [a,b]) {
    await p.waitForFunction(()=>document.querySelector("#online").textContent==="2 in ride" &&
      document.getElementById("map-peers").getAttribute("d")?.includes("M"));
  }
  console.log("Public Atlas automatic presence and shared map passed.");
  for (const p of [a,b]) {
    await p.click("#menu");
    await p.click('[data-id="azure"]');
    await p.click("#roam");
    await p.click("#start");
    await p.waitForFunction(()=>document.body.dataset.world==="roam");
    await p.click("#online");
    if (p===a) {
      await p.fill("#code",code);
    } else {
      await p.waitForFunction(()=>document.querySelector("#online").textContent==="1 in ride" &&
        document.querySelector("#map-peers").getAttribute("d")?.includes("M"));
      await p.locator("#social summary").click();
      p.once("dialog",acceptDialog);
      await p.click("#friends button:text('Join')");
      await p.locator("#setup").waitFor();
      await p.click("#start");
      await p.waitForFunction(()=>document.body.dataset.world==="roam");
      await p.click("#online");
      await p.locator("#join").waitFor();
      assert.equal((await p.inputValue("#code")).toLowerCase(),code);
    }
    await p.check("#band");
    await p.click("#join button");
  }
  for (const p of [a,b]) await p.waitForFunction(()=>document.querySelector("#online").textContent==="2 in ride" &&
    document.querySelector("#map-peers").getAttribute("d")?.includes("M") && document.querySelector("#draft").textContent.includes("Group pace"));
  await a.click("#streets-map");
  assert.equal(await a.getAttribute("#streets-map","viewBox"),"-240 -180 480 360");
  if (process.env.RIDE_GROUP_CAPTURE) await b.screenshot({path:process.env.RIDE_GROUP_CAPTURE});
  console.log("Grid multiplayer with friend join, position markers, map zoom and pacing passed.");
  for (const p of [a,b]) {
    await p.click("#online");
    await p.click("#leave");
    await p.click("#menu");
    await p.click('[data-id="azure"]');
    await p.click("#start");
    await p.waitForFunction(()=>document.body.dataset.world==="azure");
  }
  console.log("Public street positions, friend join and map markers passed.");
  let shared,withdrawn=false;
  b.on("websocket",socket=>socket.on("framereceived",({payload})=>{
    if (!socket.url().includes("/v1/ride?")) return;
    const frame=JSON.parse(payload);
    for (const rider of frame.riders||[]) if (rider.name==="Apple") {
      if (rider.design) shared=JSON.parse(Buffer.from(rider.design,"base64").toString("utf8"));
      if (shared && rider.design==="") withdrawn=true;
    }
  }));
  await join(a);
  await join(b);
  await a.waitForFunction(() => document.getElementById("online").textContent === "2 in ride");
  if (media) {
    for (const p of [a,b]) {
      await p.click("#online");
      await p.click("#listen");
      await p.getByText(/Listening within/).waitFor();
      await p.click("#close-group");
    }
    await a.keyboard.down("t");
    await b.locator("#neighbors audio").waitFor({state:"attached"});
    await a.keyboard.up("t");
    await b.locator("#neighbors audio").waitFor({state:"detached"});
    await b.click("#video");
    await a.locator("#neighbors video").waitFor({state:"attached"});
    await b.click("#play");
    await a.locator("#neighbors video").waitFor({state:"detached"});
    await b.click("#play");
    await a.click("#media-off");
    console.log("Proximity audio, camera and pause teardown passed with synthetic devices.");
  }
  await a.click("#online");
  await a.getByText(/Pear · \d+ W/).waitFor();
  assert.equal(shared,undefined);
  await a.check("#share-colors");
  const until=async predicate=>{
    for (let i=0;i<80 && !predicate();i++) await new Promise(resolve=>setTimeout(resolve,75));
    assert.ok(predicate());
  };
  await until(()=>!!shared);
  assert.deepEqual(Object.keys(shared).sort(),["clubBike","frameColor","jerseyColor"]);
  await a.uncheck("#share-colors");
  await until(()=>withdrawn);
  console.log("Opt-in shared colors and withdrawal passed.");
  await a.click("#peers button:text('Cheer')");
  await b.click("#online");
  await b.getByText("Apple cheered you on!").waitFor();
  await a.click("#peers button:text('Hide')");
  assert.equal(await a.locator("#peers button").count(), 0);
  await a.click("#hidden-riders summary");
  await a.click("#hidden-list button");
  await a.locator("#peers button:text('Cheer')").waitFor();
  assert.equal(await a.isVisible("#hidden-riders"),false);
  await b.click("#leave");
  await a.waitForFunction(() => document.getElementById("online").textContent === "1 in ride");
  await join(b);
  await a.waitForFunction(() => document.getElementById("online").textContent === "2 in ride");
  if (desktop) {
    const web = await rider(browser,"Plum");
    await join(web);
    await a.waitForFunction(() => document.getElementById("online").textContent === "3 in ride");
    await b.click("#online");
    await b.click("#logout");
    await b.click("#welcome-login");
    await b.locator("#signin").waitFor();
    await b.keyboard.press("Escape");
    await b.click("#offline");
    await b.locator("#setup").waitFor();
    assert.equal(await b.isVisible("main"), false);
    await web.close();
  } else {
    await post(b,"logout",{});
    await b.waitForFunction(() => document.getElementById("online").textContent === "Reconnect");
  }
  await a.click("#leave");
  await bikeRide(a);
  assert.deepEqual(errors, []);
  console.log("Companion setup, shared room, cheers, hiding, rejoin and logout passed.");
}
async function main() {
  const browser = await chromium.launch({channel:"chrome",args:["--enable-unsafe-swiftshader","--use-fake-device-for-media-stream","--use-fake-ui-for-media-stream","--autoplay-policy=no-user-gesture-required"]});
  try { await check(browser); } finally { await browser.close(); for (const cmd of launchers) cmd.kill(); }
}
main().catch(error => { console.error(error); process.exitCode = 1; });
