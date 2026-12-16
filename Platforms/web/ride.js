import { ShiftTrial } from "./trainer.js";
import { buildModel, applyLoads, printSheet } from "./garage.js";
import { cameras, load, readScene, renderer, sample } from "./scene.js";
import { Ride, rideTrends, gamepadInput, refreshWeather, clamp, clock, targetFor } from "./session.js";
import { clickController } from "./click.js";
import { Bike } from "./bike.js";
import { fit, saveRide } from "./activity.js";
import { connected } from "./account.js";
import { room } from "./room.js";
import { library, mission, checkpoint, restore, ghostPose } from "./library.js";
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
      update("credit",scene.photos ? [scene.base.world.credit,scene.photos.credit].join(" · ") : scene.world.credit);
    };
  }
  const profile = get("profile"), showMap=courseMap(scene);
  const heights = Array.from({length: 301}, (_, i) => sample(scene.route, 7, scene.length * i / 300, 1));
  const min = Math.min(...heights);
  const scale = 38 / Math.max(1, Math.max(...heights) - min);
  const y = value => 43 - (value-min)*scale;
  profile.querySelector("path").setAttribute("d", "M0 48 " + heights.map((h,i) => "L"+i+" "+y(h)).join(" ") + " V48Z");
  const line = profile.querySelector("line"), dot = profile.querySelector("circle");
  return position => {
    showMap(position);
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
  update("splits", ride.laps.map((time,i) => "Lap " + (i+1) + " · " + clock(time)).join("\n"));
  const ftp=ride.sensor && ride.plan?.test && ride.assessment.estimate(ride.ramp);
  update("source", !ride.sensor ? "Demo data · excluded from records and FTP" :
    ftp ? "Measured FTP estimate · "+ftp+" W" : ride.plan?.test ? "A continuous measured effort is required for FTP." : ride.ranked ? "Measured class entered" : "Measured ride · unranked");
  get("use-ftp").hidden=!ftp;
  get("use-ftp").textContent="Use "+ftp+" W for new rides";
  get("use-ftp").onclick=()=>{ get("ftp").value=ftp; get("use-ftp").hidden=true; };
  get("csv").disabled = !ride.points.length;
  function download(ext, type, content) {
    const link = document.createElement("a");
    link.download = "openballern-" + (ride.sensor ? "bike-" : "demo-") + ride.world.id + "." + ext;
    link.href = URL.createObjectURL(new Blob([content], { type }));
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 30000);
  }
  get("csv").onclick = () => download("csv", "text/csv", ride.csv());
  get("fit").hidden = !ride.sensor || !ride.points.length;
  get("fit").onclick = () => download("fit", "application/octet-stream", fit(ride));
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
  const gl = canvas.getContext("webgl2", { alpha: true, antialias: true });
  if (!gl) return message("WebGL 2 is unavailable. Try a browser with hardware acceleration enabled.");
  if (!globalThis.DecompressionStream) return message("This ride needs gzip support. Try a newer browser.");
  const [catalog, wasm] = await Promise.all([
    load("rides.json").then(data => JSON.parse(new TextDecoder().decode(data))),
    document.body.hasAttribute("data-physics") && load("physics.wasm").then(bytes => WebAssembly.instantiate(bytes))
  ]);
  const physics = wasm?.instance?.exports;
  const local = await library(catalog,()=>canDiscard());
  const sound=rideSound();
  let scene, model, draw, profile, ride, options, frame, last;
  let nextHUD = 0, buffering = false, loading = false, view = 0;
  let paused = matchMedia("(prefers-reduced-motion: reduce)").matches;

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
    update("notice", bike.device ? "Reads power, cadence and available heart rate. Set resistance on your bike. Measured tests can estimate FTP."
      : "Simulated power. No trainer control or FTP updates.");
    if (ride?.sensor && !ride.done && !sample && !paused) {
      paused = true;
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
  function pairing(busy) {
    for (const id of ["bike","meter","cadence","heart","start"]) get(id).disabled=busy;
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
  window.addEventListener("pagehide", () => bike.disconnect());
  const input = () => ride?.sensor ? bike.sample() : +effort.value;

  const group = room(() => ({ride, paused: paused || buffering || loading, input: input()}),
    (reply,valid)=>openSetup.friend(reply,valid),catalog.colors);

  const click=clickController(bike,{
    active:()=>ride && !ride.done && !paused && !loading && !buffering && !document.hidden &&
      document.hasFocus() && !document.querySelector("dialog[open]"),
    shift,talkEnabled:group.talkEnabled,talk:group.controllerTalk
  });

  function makeRenderer(config) {
    const hex=catalog.bikes[config.model].paint;
    return renderer(gl,scene,model,config.jersey,hex ? parseInt(hex.slice(1),16) : null,config.paint,printSheet(config.print,config.art),catalog.bikes,config.quality);
  }
  function reset() {
    trial.reset();
    measuredShift=null;
    ride = new Ride(scene, physics, options);
    if (scene.world.roam) profile=elevation(scene);
    ride.bike = catalog.bikes[options.model].id;
    ride.color = options.jersey;
    effort.value = 200;
    last = undefined;
    buffering = false;
    nextHUD = 0;
  }

  async function begin(index, config, initial = false, record = null) {
    if (record && !bike.sample()) {update("notice","Reconnect a bike with fresh power and cadence to resume.");return;}
    if (loading) return;
    if (bike.device && config.replay) {
      update("notice", "Disconnect the bike before selecting a replay.");
      return;
    }
    if (bike.device && !bike.sample()) {
      update("notice", "Wait for fresh power and cadence or disconnect to start a demo.");
      return;
    }
    if (!initial && !canDiscard()) return;
    group.leave();
    config.sensor = !!bike.device;
    get("online").disabled = true;
    loading = menu.disabled = true;
    const fit=config.fit || 0;
    config.quality=get("quality").value;
    const sameModel=config.model===options?.model && fit===(options?.fit || 0) && JSON.stringify(config.design)===JSON.stringify(options?.design);
    const world = config.extra?.world || catalog.worlds[index];
    settings.close();
    cancelAnimationFrame(frame);
    message("Loading " + world.name + "…");
    try {
      if (scene?.world !== world || config.quality!==options?.quality || !sameModel || JSON.stringify(config.art)!==JSON.stringify(options?.art) || config.print!==options?.print || config.jersey !== options?.jersey || config.paint !== options?.paint) {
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
      reset();
      if (!initial) paused = !!record;
      if (record) restore(ride,record);
      document.body.dataset.world = world.id;
      canvas.setAttribute("aria-label", "Animated 3D ride through " + world.name);
      update("course", world.name);
      get("credit").hidden=!world.credit;
      update("credit",world.credit||"");
      get("online").disabled = false;
      update("mode", ride.sensor ? "Bike · read only" : ride.replay ? "Demo replay" : ride.plan ? "Training demo" : "Simulated ride");
      update("length", scene.length);
      progress.max = scene.length;
    } catch (error) {
      console.error(error);
      message("Could not load " + world.name + ". Choose a world or retry from Ride setup.");
      loading = menu.disabled = false;
      return;
    }
    loading = menu.disabled = false;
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
    update("distance", Math.floor(ride.world.roam ? ride.distance : ride.position));
    get("steering").hidden=!ride.world.roam;
    const drafting=ride.draft>.005 ? "Draft · "+Math.round(100*ride.draft)+"% less drag" : "";
    update("draft",[draw.photoStatus,ride.banded && ride.pace>0 ? "Group pace" : drafting].filter(Boolean).join(" · "));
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
      scene.turnAt && ride.distance<scene.turnAt+5 ? (ride.distance>=scene.turnAt ? "Turning around" :
        Math.ceil(scene.turnAt-ride.distance)+" m to turn") :
      ride.world.track ? Math.ceil(scene.length-ride.distance)+" m to finish" : ride.sprint !== null ? "Sprint · " + (ride.time - ride.sprint).toFixed(1) + " s"
      : toGate > 0 ? "Sprint in " + toGate + " m"
      : ride.best ? "Best sprint · " + ride.best.toFixed(2) + " s" : "Lap time · " + clock(ride.time - ride.lapStart));
    get("power").hidden = (ride.sensor && !ride.target && !ride.control) || ride.replay || ride.done || (!!ride.target && !!ride.plan?.test);
    get("erg").hidden = !!ride.plan;
    get("erg").setAttribute("aria-pressed", ride.erg);
    effort.hidden = !!ride.target || ride.sensor;
    update("level", ride.erg ? ride.target + " W target" : ride.target ?
      (100 + ride.bias) + "% intensity" : "Power · Gear " + ride.gear);
    const block = ride.block;
    get("interval").hidden = !block;
    if (block) {
      const blocks = ride.plan.blocks;
      const next = blocks[ride.index+1];
      const target = targetFor(next, ride.ftp, ride.bias);
      const left = Math.ceil(block.seconds - ride.blockTime);
      const remaining = blocks.slice(ride.index+1).reduce((sum,b) => sum+b.seconds, left);
      update("step", block.name + " · " + (ride.target ? ride.target+" W" : "Self-paced") + " · " + clock(left));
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
    paused = true;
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
    const dt = last === undefined || paused || buffering ? 0 : clamp((now-last)/1000, 0, .1);
    last = now;
    const wasDone = ride.done;
    const value = input();
    if (ride.sensor && !ride.done && !value) {
      paused = true;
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
      buffering = !draw(ride.distance, ride.turns, view, others, ride.weather, ride.time, ride.speed);
    } catch (error) {
      console.error(error);
      paused = true;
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
    if (paused || buffering || ride.done) sound.silence();
    else if (now>=nextHUD) sound.move(ride,ride.power(value)[1]);
    if (!wasDone && ride.done) finish();
    if (now >= nextHUD || paused) paint(now);
    if (!paused || buffering || draw.refresh) frame = requestAnimationFrame(animate);
  }
  function resume() {
    last = undefined;
    nextHUD = 0;
    if (scene) animate(performance.now());
  }
  const openSetup = setup(catalog, begin, local);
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
    paused = true;
    if (ride) ride.interrupt();
    document.body.classList.remove("quiet");
    resume();
    showReading();
    openSetup();
  };
  settings.addEventListener("close", () => {
    if (loading) return;
    if (ride?.sensor && !ride.done) resume();
    else if (bike.device) stopBike();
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
    if (ride.done) { group.leave(); reset(); }
    paused = !paused;
    if (paused) {resetInput();group.mute();ride.interrupt();checkpoint(ride);}
    resume();
  };
  get("restart").onclick = () => {
    if (ride.sensor && !bike.device) { menu.click(); return; }
    if (!canDiscard()) return;
    release();
    group.leave();
    reset();
    resume();
  };
  get("camera").onclick = () => {
    view = (view + 1) % cameras.length;
    get("camera").querySelector("span").textContent = cameras[view].title;
    resume();
  };
  get("erg").onclick = () => {
    if ((!ride.sensor || ride.control) && !ride.plan && !ride.replay) ride.erg = !ride.erg;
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
      if (!ride.replay && !ride.target) {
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
      if (ride.sensor) {paused = true;checkpoint(ride);}
    }
    resume();
  });
  window.addEventListener("resize", resume);
  canvas.addEventListener("webglcontextlost", event => {
    event.preventDefault();
    cancelAnimationFrame(frame);
    paused = true;
    if (ride) ride.interrupt();
    document.body.classList.remove("quiet");
    release();
    group.mute();
    sound.silence();
    draw?.dispose();
    message("Graphics interrupted. Waiting for WebGL to reconnect…");
  });
  canvas.addEventListener("webglcontextrestored", () => {
    if (!scene) return;
    draw = makeRenderer(options);
    status.textContent = "Restoring " + scene.world.name + "…";
    resume();
  });
  await begin(0, { model:0, jersey:0xff5322 }, true);
}

start().catch(error => {
  console.error(error);
  message("Could not start the ride. Check that the complete bundle is served over HTTP and reload.");
});

// Generate the ride mix locally. An explicit interaction unlocks audio,
// and the entire graph goes silent on pause or visibility loss.
function rideSound() {
  const button=get("sound");
  let audio, master, wind, hub, gear, rain, car, impact;
  const buses={};
  function silence() {
    if (audio) master.gain.setTargetAtTime(0,audio.currentTime,.015);
  }
  button.onchange=async()=>{
    if (!button.checked) {silence();return;}
    try {
      if (!audio) {
        audio=new AudioContext();
        master=audio.createGain();
        master.gain.value=0;
        master.connect(audio.destination);
        for (const name of ["wind","rain","bike","car"]) {
          const bus=buses[name]=audio.createGain(),slider=get(name+"-volume");
          bus.connect(master);
          slider.oninput=()=>bus.gain.setTargetAtTime(+slider.value/100,audio.currentTime,.02);
          slider.oninput();
        }
        const noise=audio.createBuffer(1,audio.sampleRate*2,audio.sampleRate);
        const samples=noise.getChannelData(0);
        for (let i=0;i<samples.length;i++) samples[i]=Math.random()*2-1;
        const source=audio.createBufferSource();
        source.buffer=noise;
        source.loop=true;
        wind=audio.createBiquadFilter();
        wind.type="lowpass";
        source.connect(wind).connect(buses.wind);
        rain=audio.createGain();
        rain.gain.value=0;
        const shower=audio.createBiquadFilter();
        shower.type="highpass";
        shower.frequency.value=1800;
        source.connect(shower).connect(rain).connect(buses.rain);
        source.start();
        const ratchet=audio.createOscillator();
        ratchet.type="sawtooth";
        const gain=audio.createGain();
        gain.gain.value=0;
        ratchet.connect(gain).connect(buses.bike);
        ratchet.start();
        hub={ratchet,gain};
      }
      await audio.resume();
    } catch {button.checked=false;button.disabled=true;}
  };
  return {silence,move(ride,rpm) {
    if (!audio || !button.checked) return;
    const t=audio.currentTime;
    master.gain.setTargetAtTime(Math.min(.15,.016*ride.speed),t,.08);
    wind.frequency.setTargetAtTime(110+38*ride.speed+10*Math.hypot(ride.weather?.east||0,ride.weather?.south||0),t,.15);
    rain.gain.setTargetAtTime(ride.weather && !ride.weather.snow ? ride.weather.intensity*.2 : 0,t,.3);
    if (ride.car && ride.car!==car && ride.car.age>1.85 && ride.car.age<2.2) {
      car=ride.car;
      for (const frequency of [410,510]) {
        const horn=audio.createOscillator(),gain=audio.createGain();
        horn.type="triangle";
        horn.frequency.value=frequency;
        gain.gain.setValueAtTime(0,t);
        gain.gain.linearRampToValueAtTime(.14,t+.015);
        gain.gain.exponentialRampToValueAtTime(.001,t+.28);
        horn.connect(gain).connect(buses.car);
        horn.start(t);horn.stop(t+.29);
      }
    }
    if (ride.parked?.impact!=null && impact!==ride.parked) {
      impact=ride.parked;
      const clang=audio.createOscillator(),gain=audio.createGain();
      clang.type="triangle";
      clang.frequency.value=impact.scooter ? 330 : 730;
      gain.gain.setValueAtTime(.32,t);
      gain.gain.exponentialRampToValueAtTime(.001,t+.22);
      clang.connect(gain).connect(buses.car);
      clang.start(t);clang.stop(t+.23);
    }
    hub.ratchet.frequency.setTargetAtTime(Math.max(15,ride.speed*12-rpm*.5),t,.06);
    hub.gain.gain.setTargetAtTime(rpm<5 ? .055 : .008,t,.02);
    if (gear!==undefined && gear!==ride.gear) {
      const tick=audio.createOscillator(), envelope=audio.createGain();
      tick.type="triangle";
      tick.frequency.setValueAtTime(1200,t);
      tick.frequency.exponentialRampToValueAtTime(180,t+.06);
      envelope.gain.setValueAtTime(.42,t);
      envelope.gain.exponentialRampToValueAtTime(.001,t+.06);
      tick.connect(envelope).connect(buses.bike);
      tick.start(t);tick.stop(t+.065);
    }
    gear=ride.gear;
  }};
}
