import { ShiftTrial } from "./trainer.js";
import { buildModel, applyLoads, printSheet } from "./garage.js";
import { automaticUHD, cameras, load, readScene, renderer, ridePowerPreference, rideQuality, sample } from "./scene.js";
import { Ride, rideDisplay, rideTrends, gamepadInput, refreshWeather, clamp, clock, targetFor, workoutCallout } from "./session.js";
import { clickController } from "./click.js";
import { Bike } from "./bike.js";
import { fit, saveRide, beginStravaUpload, stravaDescription } from "./activity.js";
import { connected, welcome, request, signedIn } from "./account.js";
import { room } from "./room.js";
import { library, mission, checkpoint, restore, ghostPose, preference, remember } from "./library.js";
import { setup } from "./setup.js";

const get = id => document.getElementById(id);
const canvas = document.querySelector("canvas");
const status = document.querySelector("[role=status]");
const hud = document.querySelector("main");
const progress = document.querySelector("progress");
const play = get("play");
const effort = get("effort");
const menu = get("menu");
const summary = get("summary");
const settings = get("setup");

function message(text) {
  hud.hidden = true;
  status.textContent = text;
  status.hidden = false;
}
function update(id, value) {
  const node = get(id);
  const text = String(value);
  if (node.textContent !== text) node.textContent = text;
}

function courseMap(scene) {
  const button=get("course-map-toggle"), map=get("course-map");
  let project, last=-Infinity;
  function fit() {
    // At most 1,201 points, independent of the GPX sampling density.
    const count=Math.min(scene.length,1200);
    const points=Array.from({length:count+1},(_,i)=>{
      const j=7*Math.round(i*scene.length/count);
      return [scene.route[j],scene.route[j+2]];
    });
    const xs=points.map(p=>p[0]),zs=points.map(p=>p[1]);
    const x=Math.min(...xs),z=Math.min(...zs),w=Math.max(...xs)-x,h=Math.max(...zs)-z;
    const scale=Math.min(180/Math.max(1,w),110/Math.max(1,h));
    project=(a,b)=>[100+(a-x-w/2)*scale,65+(b-z-h/2)*scale];
    get("course-line").setAttribute("d","M"+points.map(p=>project(...p).join(" ")).join("L"));
  }
  button.onclick=()=>{
    const hidden=map.toggleAttribute("hidden");
    button.setAttribute("aria-pressed",String(!hidden));
    last=-Infinity;
  };
  return position=>{
    const now=performance.now();
    if (map.hasAttribute("hidden") || now-last<150) return;
    if (!project) fit();
    last=now;
    const i=7*Math.round(position);
    const [x,z]=project(scene.route[i],scene.route[i+2]);
    get("course-self").setAttribute("cx",x);
    get("course-self").setAttribute("cy",z);
    get("course-peers").setAttribute("d",(scene.markers||[]).map(p=>"M"+project(p.x,p.z).join(" ")+"h.1").join(""));
  };
}

function elevation(scene) {
  get("course-map").setAttribute("hidden","");
  get("course-map-toggle").setAttribute("aria-pressed","false");
  get("course-map-toggle").onclick=null;
  get("course-peers").setAttribute("d","");
  if (scene.world.roam) {
    const trail=[],map=get("streets-map");
    let scale=1,lastDraw=-Infinity;
    map.onclick=()=>{
      scale=scale===1 ? 2 : scale===2 ? 4 : scale===4 ? .5 : 1;
      map.setAttribute("viewBox",[-120*scale,-90*scale,240*scale,180*scale].join(" "));
      lastDraw=-Infinity;
    };
    map.onkeydown=e=>{
      if (e.key==="Enter" || e.key===" ") {
        e.preventDefault();
        e.stopPropagation();
        map.onclick();
      }
    };
    map.setAttribute("viewBox","-120 -90 240 180");
    return ()=>{
      const now=performance.now();
      if (now-lastDraw<100) return;
      lastDraw=now;
      const [x,,z,dx,,dz]=scene.route;
      const last=trail.at(-1);
      if (!last || Math.hypot(last[0]-x,last[1]-z)>2) trail.push([x,z]);
      if (trail.length>240) trail.shift();
      const lines=[];
      if (!scene.cells) {
        const rows=Math.ceil(1.5*scale)+1;
        for (let i=-rows;i<=rows;i++) {
          const u=80*(Math.round(x/80)+i)-x,v=80*(Math.round(z/80)+i)-z;
          lines.push("M"+u+" "+(-90*scale)+"v"+(180*scale)+"M"+(-120*scale)+" "+v+"h"+(240*scale));
        }
      }
      for (const cell of scene.cells?.values() || []) {
        const ox=cell.x-x,oz=cell.z-z;
        for (const [a,b,c,d] of cell.paths) {
          if (Math.min(a,c)+ox>125*scale || Math.max(a,c)+ox< -125*scale ||
              Math.min(b,d)+oz>95*scale || Math.max(b,d)+oz< -95*scale) continue;
          lines.push("M"+(a+ox)+" "+(b+oz)+"L"+(c+ox)+" "+(d+oz));
        }
      }
      get("streets-lines").setAttribute("d",lines.join(""));
      get("trail").setAttribute("d","M"+trail.map(([a,b])=>(a-x)+" "+(b-z)).join("L"));
      get("map-peers").setAttribute("d",(scene.markers||[]).map(p=>"M"+(p.x-x)+" "+(p.z-z)+"h.1").join(""));
      get("direction").setAttribute("transform","rotate("+Math.atan2(dx,-dz)*180/Math.PI+") scale("+scale+")");
      update("credit",scene.world.credit);
    };
  }
  const profile = get("profile"), showMap=courseMap(scene);
  if (scene.world.circuit) {
    get("course-map").removeAttribute("hidden");
    get("course-map-toggle").setAttribute("aria-pressed","true");
  }
  const heights = Array.from({length: 301}, (_, i) => sample(scene.route, 7, scene.length * i / 300, 1));
  const min = Math.min(...heights);
  const range = Math.max(...heights) - min;
  const scale = 38 / Math.max(1, range);
  const y = value => range === 0 ? 24 : 43 - (value-min)*scale;
  profile.querySelector("path").setAttribute("d", "M0 48 " + heights.map((h,i) => "L"+i+" "+y(h)).join(" ") + " V48Z");
  const line = profile.querySelector("line"), dot = profile.querySelector("circle");
  return position => {
    showMap(position);
    const sections = scene.world.circuit?.sections;
    if (sections) {
      const current = sections.findLast(s => s.start <= position % scene.length);
      update("course", "Nordschleife · "+current.name);
    }
    const x = 300 * position / scene.length;
    line.setAttribute("x1", x);
    line.setAttribute("x2", x);
    dot.setAttribute("cx", x);
    dot.setAttribute("cy", y(sample(scene.route, 7, position, 1)));
  };
}

function results(ride) {
  const data = [
    ["Ride time", clock(ride.time)], ["Distance", (ride.distance/1000).toFixed(2)+" km"],
    ["Climbing", Math.round(ride.ascent)+" m"], ["Avg power", ride.average+" W"],
    ["Peak power", Math.round(ride.peak)+" W"], ["Work", Math.round(ride.joules/1000)+" kJ"],
    ["Est. calories", ride.estimatedCalories+" kcal"],
    ["Avg speed", (ride.time ? 3.6 * ride.distance / ride.time : 0).toFixed(1)+" km/h"],
    ["Full laps", ride.laps.length], ["Best sprint", ride.best ? ride.best.toFixed(2)+" s" : "—"]
  ];
  if (ride.rewards) {
    data.push(["Ride rewards","+"+ride.rewards.xp+" XP"]);
    for (const name of ride.rewards.unlocks||[]) data.push(["Unlocked",name]);
    for (const name of ride.rewards.records||[]) data.push(["New best",name]);
    for (const award of ride.rewards.awards) data.push([award.period || "Badge",award.name]);
  }
  const plan = ride.plan;
  const label = plan ? plan.name + (ride.skipped ? " · Skipped intervals" : !ride.block ? " · Complete" : " · Partial")
    : ride.replay ? "One-lap replay" : "Free ride";
  update("description", ride.world.name + " · " + label);
  get("results").replaceChildren(...data.map(([label, value]) => {
    const item = document.createElement("div");
    const dt = document.createElement("dt"), dd = document.createElement("dd");
    dt.textContent = label;
    dd.textContent = value;
    item.append(dt,dd);
    return item;
  }));
  update("splits", ride.laps.map((time,i) => "Lap " + (i+1) + " · " + (ride.world.id === "glenmore" ? time.toFixed(2)+" s" : clock(time))).join("\n"));
  const ftp=ride.sensor && ride.plan?.test && ride.assessment.estimate(ride.ramp);
  update("source", !ride.sensor ? "Excluded from records and FTP" :
    ftp ? "Measured FTP estimate · "+ftp+" W" : ride.plan?.test ? "A continuous measured effort is required for FTP." : ride.ranked ? "Measured class entered" : "Measured ride · unranked");
  get("use-ftp").hidden=!ftp;
  get("use-ftp").textContent="Use "+ftp+" W for new rides";
  get("use-ftp").onclick=()=>{ get("ftp").value=ftp; get("use-ftp").hidden=true; };
  get("csv").disabled = !ride.points.length;
  function download(ext, type, content) {
    const link = document.createElement("a");
    link.download = "openballern-" + (ride.sensor ? "bike-" : ride.replay ? "replay-" : "demo-") + ride.world.id + "." + ext;
    link.href = URL.createObjectURL(new Blob([content], { type }));
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  }
  get("csv").onclick = () => download("csv", "text/csv", ride.csv());
  get("fit").hidden = !ride.sensor || !ride.points.length;
  get("fit-map-option").hidden = get("fit").hidden || !ride.distance;
  get("fit-map").checked = true;
  const downloadFIT = () => download("fit", "application/octet-stream", fit(ride, {includeCourseMap:get("fit-map").checked}));
  get("fit").onclick = () => {
    try { downloadFIT(); }
    catch { update("saved", "Couldn’t export the FIT. Check the route or try without the map."); }
  };
  const manual = get("strava-export");
  manual.hidden = get("fit").hidden || !!ride.uploadStrava;
  get("strava-fit").onclick = () => {
    try {
      downloadFIT();
      document.querySelector("#strava-export a").click();
    } catch {
      update("saved", "Couldn’t prepare the FIT file for Strava.");
    }
  };
  get("strava-description").textContent = stravaDescription;
  get("copy-strava").textContent = "Copy description";
  get("copy-strava").onclick = async function copy() {
    let text;
    try { await navigator.clipboard.writeText(stravaDescription); text = "Copied"; }
    catch { text = "Select the text to copy"; }
    if (get("copy-strava").onclick === copy) get("copy-strava").textContent = text;
  };
  update("strava-status", "");
  if (ride.uploadStrava) {
    const open = get("strava-fit").onclick;
    update("strava-status", "Checking Strava upload…");
    ride.uploadStrava().then(({message, sent}) => {
      if (get("strava-fit").onclick !== open) return;
      update("strava-status", message || "");
      manual.hidden = get("fit").hidden || !!sent;
    });
  }
  get("save").hidden = get("fit").hidden || !connected || ride.saved;
  get("save").disabled = !!ride.saving;
  update("saved", ride.saved ? "Saved to Companion." : "");
  get("save").onclick = async function save() {
    get("save").disabled = ride.saving = true;
    try {
      ride.saved = await saveRide(ride);
      if (ride.saved && summary.open && get("save").onclick === save) {
        update("saved", "Saved to Companion.");
        get("save").hidden = true;
      }
    } catch (error) {
      if (get("save").onclick === save) update("saved", error.message);
    } finally {
      ride.saving = false;
      if (get("save").onclick === save) get("save").disabled = false;
    }
  };
  summary.showModal();
}

async function start() {
  const unavailable = "WebGL 2 is unavailable. Try a browser with hardware acceleration enabled.";
  if (!globalThis.WebGL2RenderingContext) return message(unavailable);
  if (!globalThis.DecompressionStream) return message("This ride needs gzip support. Try a newer browser.");
  const [catalog, wasm] = await Promise.all([
    load("rides.json").then(data => JSON.parse(new TextDecoder().decode(data))),
    document.body.hasAttribute("data-physics") && load("physics.wasm").then(bytes => WebAssembly.instantiate(bytes))
  ]);
  const physics = wasm?.instance?.exports;
  const local = await library(catalog,()=>canDiscard());
  const savedGraphics = preference("graphics");
  const context = {alpha:true,antialias:true};
  const gl = canvas.getContext("webgl2", {...context,powerPreference:ridePowerPreference(savedGraphics)})
    || canvas.getContext("webgl2", context);
  if (!gl) return message(unavailable);
  const callouts = get("show-callouts"), banner = get("workout-callout");
  callouts.checked = preference("workoutCallouts") !== false;
  callouts.onchange = () => remember("workoutCallouts", callouts.checked);
  const sound=rideSound();
  let scene, model, draw, profile, ride, options, frame, last;
  const graphics = get("graphics");
  const quality = rideQuality(automaticUHD(gl),savedGraphics);
  function applyGraphics(target) {
    if (target && target.setUHD(quality.uhd) !== quality.uhd) quality.downgrade();
    graphics.options[0].text = quality.mode === "auto" ? "Auto · " + (quality.uhd ? "UHD" : "Standard") : "Auto";
    update("graphics-note", quality.fallback ? (quality.mode === "uhd"
      ? "Using Standard. Switch to Standard and back to UHD to retry."
      : "Auto switched to Standard for this session. Select UHD to retry.")
      : quality.uhd ? "Soft shadows and richer lighting at up to 3840 × 2160."
      : "Standard reduces GPU load. Choose UHD for soft shadows and richer lighting.");
  }
  graphics.value = quality.mode;
  applyGraphics();
  graphics.onchange = () => {
    quality.select(graphics.value);
    remember("graphics",quality.mode);
    applyGraphics(draw);
    if (ride) resume();
  };
  let nextHUD = 0, buffering = false, loading = false, view = 0;
  let paused = true;
  const keepAwake = rideDisplay(navigator.wakeLock);
  const syncDisplay = () => keepAwake(!paused && !document.hidden);
  function setPaused(value) {
    paused = value;
    syncDisplay();
  }

  const trial=new ShiftTrial();
  let measuredShift;
  const ratings=[];
  get("trial-rate").onchange=e=>{
    if (!measuredShift || !e.target.value) return;
    ratings.unshift(measuredShift+" · "+e.target.value);
    ratings.splice(12);
    get("trial-list").textContent=ratings.join("\n");
    measuredShift=null;
    e.target.selectedIndex=0;
    trial.reset();
  };
  let pairingBusy = false;
  const hasPowerSource = () => !!bike.device;
  const canStart = replay => !pairingBusy && (replay ? !bike.device : hasPowerSource());
  function updatePower() {
    const replay = get("plan").value === "replay";
    get("start").disabled = !canStart(replay);
    update("start", replay ? "Start replay" : hasPowerSource() ? "Start ride" : "Choose a power source");
    update("notice", replay ? (bike.device ? "Disconnect the bike before selecting a replay." : "Watch a recorded lap.")
      : bike.device ? "Reads power, cadence and available heart rate. Set resistance on your bike. Measured tests can estimate FTP."
      : "Connect a bike or power meter to ride.");
  }
  function showReading() {
    const sample = bike.sample();
    get("heart").hidden=get("cadence").hidden=!bike.device;
    get("meter").hidden=!!bike.device;
    get("tuning").hidden=!bike.device || bike.meter;
    if (!bike.device) {
      get("reset-shifting").click();
      ratings.length=0;
      get("trial-list").textContent=get("trainer-name").value=get("trainer-status").textContent="";
    }
    if (ride?.options.observe && !paused && !measuredShift) {
      const result=trial.observe(ride,sample,bike.controller,bike.fields.watts?.at);
      if (result) {
        const {before:a,after:b,ack}=result;
        const summary=v=>v.gear+" ("+v.watts+" W, "+v.rpm+" rpm, "+v.target/100+"%)";
        measuredShift=summary(a)+" → "+summary(b)+" · road "+a.grade.toFixed(1)+"% · "+(ack===null?"same load":ack+" ms");
      }
    }
    update("cadence",bike.cadenceDevice ? "Unpair cadence" : "Pair cadence");
    update("heart",bike.strap ? "Unpair heart rate" : "Pair heart rate");
    update("bike", bike.meter ? "Disconnect power meter" : bike.device ? "Disconnect bike" : "Connect bike");
    update("reading", sample ? sample.watts + " W · " + Math.round(sample.rpm) + " rpm" + (bike.strap && sample.bpm ? " · "+sample.bpm+" bpm" : "") :
      bike.device ? "Waiting for power and cadence…" : "FTMS · read only");
    updatePower();
    if (ride?.sensor && !ride.done && !sample && !paused) {
      setPaused(true);
      release();
      ride.interrupt();
      if (!settings.open) resume();
    }
  }
  const bike = new Bike(showReading);
  let controlError="", heartbeat=0;
  function release() {
    trial.reset();
    bike.release();
    if (ride) ride.control=false;
  }
  function trainerActive() {
    const controller=bike.controller;
    return controller?.running && !controller.closed && !controller.releasing;
  }
  function stopBike() {
    const controller=bike.controller;
    release();
    if (!controller || controller.closed) {bike.disconnect();return;}
    const timer=setInterval(()=>{
      if (!controller.closed) return;
      clearInterval(timer);
      if (controller===bike.controller) bike.disconnect();
    },50);
  }
  get("control").onclick=async()=>{
    if (trainerActive()) {release();return;}
    if (paused || !ride.sensor || ride.done || !bike.sample()) return;
    if (!confirm("Let openballern change resistance on this FTMS trainer? Begin in an easy gear. Pause to release control. Keep the trainer’s physical stop within reach.")) return;
    if (paused || !bike.sample()) return;
    controlError="";
    try { await bike.control(); }
    catch { controlError="Trainer control unavailable · read only"; }
    resume();
  };
  setInterval(()=>{
    if (bike.controller && !bike.controller.closed && (!bike.sample() || performance.now()-heartbeat>1000)) release();
  },250);
  // Detect stale fields in setup and while paused, when no frames are drawn.
  setInterval(() => {
    if (bike.device && (settings.open || paused)) showReading();
  }, 1000);
  get("bike-tools").hidden = !navigator.bluetooth;
  get("no-bluetooth").hidden = !!navigator.bluetooth;
  function pairing(busy) {
    pairingBusy = busy;
    for (const id of ["bike","meter","cadence","heart"]) get(id).disabled=busy;
    updatePower();
  }
  get("cadence").onclick=async()=>{
    pairing(true);
    try {
      if (bike.cadenceDevice) bike.dropCadence();
      else await bike.pairCadence();
      showReading();
    } catch {update("notice","Select a separate Bluetooth cycling cadence sensor.");}
    finally {pairing(false);}
  };
  get("heart").onclick=async()=>{
    pairing(true);
    try {
      if (bike.strap) bike.dropHeart();
      else await bike.pairHeart();
      showReading();
    } catch {update("notice","Heart rate unavailable. Select a separate Bluetooth heart rate monitor.");}
    finally {pairing(false);}
  };
  for (const id of ["bike","meter"]) get(id).onclick = async () => {
    if (bike.device) { stopBike(); return; }
    controlError="";
    pairing(true);
    try {
      await bike.connect(id==="meter");
      if (!bike.meter) await openSetup.trainer(bike.device);
      if (!settings.open) bike.disconnect();
      showReading();
    } catch (error) {
      update("reading", error.name === "NotFoundError" ? "No bike selected." : "Connection failed. Check the selected Bluetooth service.");
    } finally { pairing(false); }
  };
  window.addEventListener("pagehide", () => {
    keepAwake(false);
    bike.disconnect();
  });
  window.addEventListener("pageshow", syncDisplay);
  const input = () => ride?.sensor ? bike.sample() : +effort.value;

  const group = room(() => ({ride, paused: paused || buffering || loading, input: input()}),
    async (reply,valid)=>{
      if (!await openSetup.friend(reply,valid)) return false;
      resetInput();
      setPaused(true);
      group.mute();
      ride.interrupt();
      resume();
      return true;
    },catalog.colors,()=>{
      if (!paused || loading || !scene || document.hidden) return;
      group.nearby(ride,performance.now());
      profile(ride.position);
    });

  const click=clickController(bike,{
    active:()=>ride && !ride.done && !paused && !loading && !buffering && !document.hidden &&
      document.hasFocus() && !document.querySelector("dialog[open]"),
    shift,talkEnabled:group.talkEnabled,talk:group.controllerTalk
  });

  function makeRenderer(config) {
    const hex=catalog.bikes[config.model].paint;
    const target = renderer(gl,scene,model,config.jersey,hex ? parseInt(hex.slice(1),16) : null,config.paint,printSheet(config.print,config.art),catalog.bikes);
    applyGraphics(target);
    return target;
  }
  function reset(offset=0, recovering=false) {
    trial.reset();
    measuredShift=null;
    ride = new Ride(scene, physics, options, offset);
    // Recovery records predate this sign-in and do not prove account ownership.
    if (!recovering) {
      ride.uploadStrava = beginStravaUpload(ride, () => get("strava-auto").checked && signedIn?.id, request);
    }
    if (scene.world.roam) profile=elevation(scene);
    ride.bike = catalog.bikes[options.model].id;
    ride.color = options.jersey;
    effort.value = 200;
    last = undefined;
    buffering = false;
    nextHUD = 0;
  }

  async function begin(index, config, record = null, invite = null) {
    if (record && !bike.sample()) {update("notice","Reconnect a bike with fresh power and cadence to resume.");return;}
    if (loading || !canStart(config.replay)) return;
    if (config.replay && (config.extra || config.plan || record)) return;
    if (bike.device && !bike.sample()) {
      update("notice", "Wait for fresh power and cadence to start.");
      return;
    }
    if (!canDiscard()) return;
    group.leave();
    config.sensor = !!bike.device;
    get("online").disabled = true;
    loading = menu.disabled = true;
    const fit=config.fit || 0;
    const sameModel=config.model===options?.model && fit===(options?.fit || 0) && JSON.stringify(config.design)===JSON.stringify(options?.design);
    const world = config.extra?.world || catalog.worlds[index];
    settings.close();
    cancelAnimationFrame(frame);
    message("Loading " + world.name + "…");
    try {
      if (scene?.world !== world || !sameModel || JSON.stringify(config.art)!==JSON.stringify(options?.art) || config.print!==options?.print || config.jersey !== options?.jersey || config.paint !== options?.paint) {
        const [road, bikeMesh] = await Promise.all([
          config.extra || (scene?.world === world ? scene : load("world-" + index + ".gz").then(data => readScene(data, world))),
          sameModel ? model : buildModel(catalog,config)
        ]);
        draw?.dispose();
        scene = road;
        model = bikeMesh;
        profile = elevation(scene);
        draw = makeRenderer(config);
      }
      get("weather").checked=false;
      // Recovery contains the frozen loads from the interrupted ride.
      if (!record) applyLoads(catalog,config,model.loads);
      options = config;
      const startPaused = !!record || (!ride && !config.sensor && matchMedia("(prefers-reduced-motion: reduce)").matches);
      reset(invite?.offset, !!record);
      if (record) restore(ride,record);
      document.body.dataset.world = world.theme ?? world.id;
      canvas.setAttribute("aria-label", "Animated 3D ride through " + world.name);
      update("course", world.name);
      get("credit").hidden=!world.credit;
      update("credit",world.credit||"");
      document.querySelector("header").hidden = false;
      get("online").disabled = false;
      update("mode", ride.sensor ? "Bike · read only" : ride.replay ? "One-lap replay" : "Simulated ride");
      update("length", scene.length);
      progress.max = scene.length;
      setPaused(startPaused);
    } catch (error) {
      console.error(error);
      loading = menu.disabled = false;
      status.hidden = true;
      openSetup();
      update("sync", "Could not load " + world.name + ". Choose a world or retry.");
      return;
    }
    loading = menu.disabled = false;
    group.start(invite);
    resume();
  }

  const zones=["#a4b9cd","#64b9ff","#58d688","#f4ce51","#ff943e","#ff5747","#bc78ff"];
  const bands=zones.map(fill=>{
    const path=document.createElementNS("http://www.w3.org/2000/svg","path");
    path.setAttribute("fill",fill);
    get("zones").append(path);
    return path;
  });
  let plotted;
  function showTrends() {
    const points=ride.points;
    get("trends").hidden=!get("show-trends").checked || !points.length;
    if (get("trends").hidden || plotted===points.at(-1)) return;
    plotted=points.at(-1);
    const {bars,end,span,watts,bpm,threshold}=rideTrends(points,ride.ftp);
    update("span",end<180?"Average so far":"3 min average");
    update("mean-power",watts+" W");
    update("mean-pulse",bpm ? bpm+" bpm" : "");
    const paths=zones.map(()=>"");
    let pulse="",join=false;
    const width=360/span;
    for (const bar of bars) {
      const x=Math.round(360*bar.right),y=90-Math.max(2,Math.round(88*bar.height));
      paths[bar.zone]+="M"+(x-width)+" 90V"+y+"H"+x+"V90Z";
      if (bar.pulse) pulse+=(join?"L":"M")+(x-width/2)+" "+Math.round(90-bar.pulse*88)+"h.1";
      join=!!bar.pulse;
    }
    bands.forEach((p,i)=>p.setAttribute("d",paths[i]));
    get("threshold").setAttribute("d","M0 "+(90-88*threshold)+"H360");
    get("pulse").setAttribute("d",pulse);
  }
  let lastAction=performance.now();
  function wake() {
    lastAction=performance.now();
    document.body.classList.remove("idle");
  }
  for (const event of ["pointermove","pointerdown","keydown","focusin"]) window.addEventListener(event,wake);
  function paint(now) {
    showTrends();
    document.body.classList.toggle("idle",!paused && !ride.done && !buffering && !ride.world.roam &&
      !get("pin-controls").checked && now-lastAction>5000 && !document.querySelector("dialog[open]"));
    mission(ride);
    const value = input();
    const [watts, rpm] = ride.power(value);
    get("trial").hidden=!ride.control || paused || !ride.options.observe || !!ride.target;
    get("trial-rate").hidden=!measuredShift;
    update("trial-note",measuredShift || (trial.ready ? "Ready · Shift one gear" : "Hold steady cadence"));
    get("sensor-controls").hidden = !ride.sensor || ride.done;
    const releasing=bike.controller?.releasing && !bike.controller.closed;
    get("control").hidden=bike.meter || paused || !value || !!controlError;
    get("control").disabled=!!bike.activating || releasing;
    update("control",releasing ? "Releasing…" : bike.activating ? "Requesting…" : ride.control ? "Release trainer" : "Enable trainer");
    if (ride.sensor) update("mode",ride.control ? "Bike · controlled" : "Bike · read only");
    if (ride.sensor) update("signal", value ? (value.bpm ? value.bpm + " bpm · " : "") + (ride.control ? bike.controller?.recovery?.status || "Trainer active" : releasing ? "Releasing…" : controlError || "Read only · set resistance on bike")
      : "Paused · Check power and cadence in Ride setup");
    update("speed", (ride.speed * 3.6).toFixed(1));
    update("watts", Math.round(watts));
    update("rpm", Math.round(rpm));
    update("conditions",ride.conditions || "");
    canvas.dataset.sky=ride.weather?.sky || "";
    update("grade", ride.grade.toFixed(1));
    update("elapsed", clock(ride.time));
    update("ascent", Math.floor(ride.ascent));
    update("calories", ride.estimatedCalories);
    update("distance", Math.floor(ride.world.roam ? ride.distance : ride.position));
    if (scene.scenery) {
      get("credit").hidden=!ride.world.credit;
      update("credit",ride.world.credit||"");
    }
    get("steering").hidden=!ride.world.roam;
    const drafting=ride.draft>.005 ? "Draft · "+Math.round(100*ride.draft)+"% less drag" : "";
    update("draft",ride.banded && ride.pace>0 ? "Group pace" : drafting);
    get("parked").hidden=paused || ride.done || !ride.canAct;
    update("parked",ride.parked?.scooter ? "Kick scooter" : "Clip mirror");
    get("report").hidden=paused || ride.done || !ride.canReport;
    update("lap", ride.replay ? 1 : 1 + ride.laps.length);
    progress.value = ride.position;
    profile(ride.position);
    get("online").disabled = false;
    update("play", ride.done ? "Again" : paused ? "Play" : "Pause");
    const toGate = Math.ceil(ride.world.sprintStart - ride.position);
    update("split", ride.world.roam ? scene.warning || (ride.obstructed ? "Turn toward the street" :
      (ride.distance/1000).toFixed(2)+" km · Heading "+((Math.round(ride.heading*180/Math.PI)%360+360)%360)+"°") :
      scene.turnAt && ride.courseDistance<scene.turnAt+5 ? (ride.courseDistance>=scene.turnAt ? "Turning around" :
        Math.ceil(scene.turnAt-ride.courseDistance)+" m to turn") :
      ride.world.track ? Math.ceil(scene.length-ride.courseDistance)+" m to finish" : ride.sprint !== null ? "Sprint · " + (ride.time - ride.sprint).toFixed(1) + " s"
      : ride.world.id === "glenmore" && ride.laps.length && ride.time - ride.lapStart < 8
        ? "Lap " + ride.laps.at(-1).toFixed(2) + " s" + (ride.lastSprint ? " · 200 m " + ride.lastSprint.toFixed(2) + " s" : "")
      : toGate > 0 ? "Sprint in " + toGate + " m"
      : ride.best ? "Best sprint · " + ride.best.toFixed(2) + " s" : "Lap time · " + clock(ride.time - ride.lapStart));
    get("power").hidden = (ride.sensor && !ride.target && !ride.control) || ride.replay || ride.done || (!!ride.target && !!ride.plan?.test);
    get("erg").hidden = !ride.freeRide;
    get("erg").setAttribute("aria-pressed", ride.erg);
    effort.hidden = !!ride.target || ride.sensor;
    update("level", ride.erg ? ride.target + " W target" : ride.target ?
      (100 + ride.bias) + "% intensity" : "Power · Gear " + ride.gear);
    const block = ride.block;
    const cue = callouts.checked && !paused && !loading && !buffering && (!ride.sensor || value)
      ? workoutCallout(ride) : null;
    banner.hidden = !cue;
    if (cue) {
      if (banner.dataset.kind !== cue.kind) banner.dataset.kind = cue.kind;
      update("callout-title", cue.title);
      update("callout-text", cue.message);
      update("callout-count", cue.countdown ? cue.countdown+"s" : "");
    }
    const stats = ride.workoutStats;
    get("interval").hidden = !block && !stats;
    if (stats) {
      update("step", "Workout complete · Free ride");
      update("next", clock(stats.time) + " · " + (stats.distance/1000).toFixed(2) + " km · " +
        stats.average + " W avg · " + Math.round(stats.peak) + " W peak");
      get("skip").hidden = true;
    } else if (block) {
      const blocks = ride.plan.blocks;
      const next = blocks[ride.index+1];
      const target = targetFor(next, ride.ftp, ride.bias);
      const left = Math.ceil(block.seconds - ride.blockTime);
      const remaining = blocks.slice(ride.index+1).reduce((sum,b) => sum+b.seconds, left);
      const pulse = ride.heartGoal && (value?.bpm >= 40 && value.bpm <= 240 ? "HR goal " + ride.heartGoal + " bpm" : "Waiting for HR");
      update("step", (pulse || block.name) + " · " + (ride.target ? ride.target+" W" : "Self-paced") + " · " + clock(left));
      update("next", (next ? "Next · " + next.name + (target ? " " + target + " W" : "") : "Final interval") +
        " · " + clock(remaining) + " left");
      get("skip").hidden = !!ride.plan.test;
    }
    nextHUD = now + 100;
  }

  function canDiscard() {
    return !ride?.sensor || !ride.points.length || ride.saved ||
      confirm("Start over and discard this bike recording? Export or save it first to keep a copy.");
  }
  function finish() {
    sound.silence();
    get("group").close();
    group.leave();
    setPaused(true);
    if (ride.sensor) { ride.ended = true; checkpoint(ride,true); stopBike(); }
    ride.sprint=null;
    document.body.classList.remove("quiet");
    paint(performance.now());
    results(ride);
  }

  // Never simulate a backlog after loading, pausing or losing visibility.
  function animate(now) {
    cancelAnimationFrame(frame);
    if (loading || document.hidden || gl.isContextLost() || !ride) { sound.silence();return; }
    const interval = last === undefined || paused || buffering ? 0 : (now-last)/1000;
    const dt = clamp(interval,0,.1);
    last = now;
    const wasDone = ride.done;
    const value = input();
    if (ride.sensor && !ride.done && !value) {
      setPaused(true);
      ride.interrupt();
    }
    if (ride.sensor) {
      heartbeat=now;
      if (paused || buffering || ride.done || !value) release();
      ride.control=!!trainerActive();
      if (ride.control) bike.controller.update(value,ride,now,bike.fields);
    }
    if (options.weather && !paused && !ride.done) refreshWeather(ride);
    if (paused || buffering || ride.done) click.release();
    if (ride.world.roam) drive();
    ride.pace=group.pace(now);
    const others=ride.traffic(group.nearby(ride,now));
    const ghost=ghostPose(ride);
    if (ghost) others.push(ghost);
    const previous=Math.floor(ride.time/15);
    ride.advance(dt, value);
    if (!ride.done && previous!==Math.floor(ride.time/15)) checkpoint(ride);
    try {
      buffering = !draw(ride.courseDistance, ride.turns, view, others, ride.weather, ride.time, ride.speed);
      if (quality.slow(buffering ? 0 : interval)) {
        quality.downgrade();
        applyGraphics(draw);
      }
    } catch (error) {
      console.error(error);
      setPaused(true);
      document.body.classList.remove("quiet");
      group.leave();
      release();
      sound.silence();
      message("Could not load the road. Check your connection and choose a world from Ride setup.");
      draw.dispose();
      scene = null;
      return;
    }
    if (buffering && status.hidden) {
      status.hidden = false;
      status.textContent = "Loading " + ride.world.name + "…";
    } else if (!buffering && !status.hidden) {
      status.hidden = true;
      hud.hidden = false;
    }
    sound.update(ride, paused || buffering || ride.done);
    if (!wasDone && ride.done) finish();
    if (now >= nextHUD || paused) paint(now);
    if (!paused || buffering) frame = requestAnimationFrame(animate);
  }
  function resume() {
    last = undefined;
    nextHUD = 0;
    if (scene) animate(performance.now());
  }
  const openSetup = setup(catalog, begin, local, updatePower);
  const steering={KeyA:"left",ArrowLeft:"left",KeyD:"right",ArrowRight:"right",KeyB:"brake",KeyX:"brake"};
  const held=new Map();
  let centered=false;
  function resetInput() {
    click.release();
    held.clear();
    centered=false;
    if (ride) ride.steer=ride.brake=0;
  }
  function drive() {
    if (paused || ride.done || document.querySelector("dialog[open]")) {resetInput();return;}
    let pad;
    if (document.hasFocus()) {
      try {pad=Array.from(navigator.getGamepads?.()||[]).find(p=>p?.connected && p.mapping==="standard");}
      catch {} // Controller access can be disabled by the embedding page.
    }
    const input=gamepadInput(pad);
    if (!pad) centered=false;
    else if (!input.steer && !input.brake) centered=true;
    const active=Array.from(held.values());
    ride.steer=Number(active.includes("right"))-Number(active.includes("left")) || click.steer || (centered ? input.steer : 0);
    ride.brake=active.includes("brake") ? 1 : centered ? input.brake : 0;
  }
  for (const id of new Set(Object.values(steering))) {
    const button=get(id);
    button.onpointerdown=e=>{button.setPointerCapture(e.pointerId);held.set(e.pointerId,id);};
    button.onlostpointercapture=e=>held.delete(e.pointerId);
  }
  window.addEventListener("keyup",e=>held.delete(e.code));
  window.addEventListener("blur",resetInput);
  window.addEventListener("gamepaddisconnected",resetInput);
  menu.onclick = () => {
    resetInput();
    setPaused(true);
    if (ride) ride.interrupt();
    document.body.classList.remove("quiet");
    resume();
    showReading();
    openSetup();
  };
  settings.addEventListener("close", () => {
    if (loading || settings.open) return;
    if (ride?.sensor && !ride.done) resume();
    else if (bike.device) stopBike();
    // Return to a fresh welcome screen without carrying imported account
    // details across riders on the same device.
    if (!ride) location.reload();
  });
  get("back").onclick = () => summary.close();
  get("again").onclick = () => { summary.close(); menu.click(); };
  get("parked").onclick=()=>{
    if (!paused && !ride.done) ride.arm();
    get("parked").hidden=true;
  };
  get("report").onclick=()=>{
    if (!paused && !ride.done) ride.report();
    get("report").hidden=true;
  };
  get("finish").onclick = finish;
  play.onclick = () => {
    if (ride.done && ride.sensor) { menu.click(); return; }
    if (ride.done) { group.leave(); reset(); group.start(); }
    setPaused(!paused);
    if (paused) {resetInput();group.mute();ride.interrupt();checkpoint(ride);}
    resume();
  };
  get("restart").onclick = () => {
    if (ride.sensor && !bike.device) { menu.click(); return; }
    if (!canDiscard()) return;
    release();
    group.leave();
    reset();
    group.start();
    resume();
  };
  get("camera").onclick = () => {
    view = (view + 1) % cameras.length;
    get("camera").querySelector("span").textContent = cameras[view].title;
    resume();
  };
  get("erg").onclick = () => {
    if ((!ride.sensor || ride.control) && ride.freeRide && !ride.replay) ride.erg = !ride.erg;
    resume();
  };
  function shift(step) {
    const old=ride.gear;
    ride.shift(step);
    if (ride.gear!==old) trial.begin(ride.gear,performance.now());
    resume();
  }
  get("up").onclick = () => shift(1);
  get("down").onclick = () => shift(-1);
  get("skip").onclick = () => {
    if (!ride.block || ride.plan.test) return;
    ride.skip();
    if (ride.done) finish();
    else resume();
  };
  effort.oninput = () => { nextHUD = 0; if (paused) resume(); };
  const keys = {KeyC:"camera", KeyE:"erg", KeyF:"finish", KeyM:"menu", KeyR:"menu",
    KeyN:"skip", Equal:"up", Minus:"down", ArrowUp:"up", ArrowDown:"down", Space:"play"};
  window.addEventListener("keydown", event => {
    if (loading || !ride || document.querySelector("dialog[open]") || event.repeat || event.metaKey ||
        event.ctrlKey || event.altKey || hud.hidden) return;
    if (event.code==="KeyV") {
      if (ride.world.roam) get("streets-map").onclick();
      else get("course-map-toggle").click();
    }
    if (ride.world.roam && steering[event.code] && !(event.target===effort && event.code.startsWith("Arrow"))) {
      event.preventDefault();
      held.set(event.code,steering[event.code]);
    }
    if (event.code === "KeyH") document.body.classList.toggle("quiet");
    if (event.code === "KeyW" || event.code === "KeyS") {
      if (!ride.sensor && !ride.replay && !ride.target) {
        effort.value = +effort.value + (event.code === "KeyW" ? 10 : -10);
        effort.oninput();
      }
    }
    if (event.target === effort && event.code.startsWith("Arrow")) return;
    if (event.code === "Space" && event.target.matches("button")) return;
    if (keys[event.code]) { event.preventDefault(); get(keys[event.code]).click(); }
  });
  canvas.onclick = () => document.body.classList.remove("quiet");
  document.addEventListener("visibilitychange", () => {
    if (document.hidden && ride) {
      resetInput();
      release();
      ride.interrupt();
      if (ride.sensor) {setPaused(true);checkpoint(ride);}
    }
    syncDisplay();
    resume();
  });
  window.addEventListener("resize", resume);
  canvas.addEventListener("webglcontextlost", event => {
    event.preventDefault();
    cancelAnimationFrame(frame);
    setPaused(true);
    if (ride) ride.interrupt();
    document.body.classList.remove("quiet");
    release();
    group.mute();
    sound.silence();
    if (quality.uhd) {
      quality.downgrade();
      applyGraphics();
    }
    draw?.dispose();
    message("Graphics interrupted. Waiting for WebGL to reconnect…");
  });
  canvas.addEventListener("webglcontextrestored", () => {
    if (!scene) return;
    draw = makeRenderer(options);
    status.textContent = "Restoring " + scene.world.name + "…";
    resume();
  });
  status.hidden = true;
  const user = await welcome();
  if (user) {
    message("Loading your Companion setup…");
    await openSetup.loadCompanion(user);
    status.hidden = true;
  }
  showReading();
  openSetup();
}

start().catch(error => {
  console.error(error);
  message("Could not start the ride. Check that the complete bundle is served over HTTP and reload.");
});

// Finite notes only. Track transitions even while paused so resuming cannot
// replay a skipped interval, a previous sprint or a passing car.
function rideSound() {
  const button=get("sound"), alerts=get("alert-volume"), horn=get("car-volume");
  let audio, previous, target, sprint, car;
  const playing=new Set();
  function silence() {
    for (const note of playing) note.stop();
    playing.clear();
  }
  button.onchange=async()=>{
    if (!button.checked) {
      silence();
      const old=audio;
      audio=null;
      await old?.close();
      return;
    }
    try {
      audio=new AudioContext();
      await audio.resume();
    } catch {
      if (button.checked) { button.checked=false;button.disabled=true; }
    }
  };
  function tone(hz,delay,duration,volume,type="sine") {
    if (!volume) return;
    const t=audio.currentTime+delay;
    const note=audio.createOscillator(), envelope=audio.createGain();
    note.type=type;
    note.frequency.value=hz;
    envelope.gain.setValueAtTime(0,t);
    envelope.gain.linearRampToValueAtTime(volume,t+.008);
    envelope.gain.linearRampToValueAtTime(0,t+duration);
    note.connect(envelope).connect(audio.destination);
    playing.add(note);
    note.onended=()=>playing.delete(note);
    note.start(t);
    note.stop(t+duration);
  }
  function chime(notes) {
    notes.forEach((hz,i)=>tone(hz,i*.12,.11,.17*alerts.value/100));
  }
  return {silence,update(ride,quiet) {
    const next=ride.freeRide ? null : ride.target;
    if (quiet || previous!==ride) silence();
    else if (audio && button.checked && !ride.replay) {
      if (target!=null && next!=null && target!==next) chime(next>target ? [523,784] : [784,523]);
      else if (sprint==null && ride.sprint!=null) chime([659,784,988]);
      if (ride.car && ride.car!==car && ride.car.age>=1.85 && ride.car.age<2.2) {
        for (const hz of [410,510]) tone(hz,0,.28,.021*horn.value/100,"triangle");
      }
    }
    previous=ride;
    target=next;
    sprint=ride.sprint;
    if (ride.car?.age>=1.85) car=ride.car;
  }};
}
