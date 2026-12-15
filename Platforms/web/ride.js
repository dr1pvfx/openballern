import { cameras, load, readBike, readScene, renderer, sample } from "./scene.js";
import { Ride, clamp, clock, targetFor } from "./session.js";
import { Bike } from "./bike.js";
import { fit, saveRide } from "./activity.js";
import { hosted, room } from "./room.js";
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

function elevation(scene) {
  const profile = get("profile");
  const heights = Array.from({length: 301}, (_, i) => sample(scene.route, 7, scene.length * i / 300, 1));
  const min = Math.min(...heights);
  const scale = 38 / Math.max(1, Math.max(...heights) - min);
  const y = value => 43 - (value-min)*scale;
  profile.querySelector("path").setAttribute("d", "M0 48 " + heights.map((h,i) => "L"+i+" "+y(h)).join(" ") + " V48Z");
  const line = profile.querySelector("line"), dot = profile.querySelector("circle");
  return position => {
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
  const plan = ride.plan;
  const label = plan ? plan.name + (ride.skipped ? " · Skipped intervals" : ride.done ? " · Complete" : " · Partial")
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
  update("source", (ride.sensor ? "Read-only bike" : "Demo data") + " · excluded from records and FTP");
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
  get("save").hidden = get("fit").hidden || !hosted || ride.saved;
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
  let scene, model, draw, profile, ride, options, frame, last;
  let nextHUD = 0, buffering = false, loading = false, view = 0;
  let paused = matchMedia("(prefers-reduced-motion: reduce)").matches;

  function showReading() {
    const sample = bike.sample();
    update("bike", bike.device ? "Disconnect bike" : "Connect bike");
    update("reading", sample ? sample.watts + " W · " + Math.round(sample.rpm) + " rpm" :
      bike.device ? "Waiting for power and cadence…" : "FTMS · read only");
    update("notice", bike.device ? "Reads power, cadence and available heart rate. Set resistance on your bike. No control commands or FTP updates."
      : "Simulated power. No trainer control or FTP updates.");
    if (ride?.sensor && !ride.done && !sample && !paused) {
      paused = true;
      ride.sprint = null;
      if (!settings.open) resume();
    }
  }
  const bike = new Bike(showReading);
  // Detect stale fields in setup and while paused, when no frames are drawn.
  setInterval(() => {
    if (bike.device && (settings.open || paused)) showReading();
  }, 1000);
  get("bike-tools").hidden = !navigator.bluetooth;
  get("bike").onclick = async () => {
    if (bike.device) { bike.disconnect(); return; }
    get("bike").disabled = get("start").disabled = true;
    try {
      await bike.connect();
      if (!settings.open) bike.disconnect();
      showReading();
    } catch (error) {
      update("reading", error.name === "NotFoundError" ? "No bike selected." : "Connection failed. Check FTMS support.");
    } finally { get("bike").disabled = get("start").disabled = false; }
  };
  window.addEventListener("pagehide", () => bike.disconnect());
  const input = () => ride.sensor ? bike.sample() : +effort.value;

  const group = room(() => ({ride, paused: paused || buffering || loading, input: input()}));

  function reset() {
    ride = new Ride(scene, physics, options);
    ride.bike = catalog.bikes[options.model].id;
    ride.color = options.jersey;
    effort.value = 200;
    last = undefined;
    buffering = false;
    nextHUD = 0;
  }

  async function begin(index, config, initial = false) {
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
    const world = catalog.worlds[index];
    settings.close();
    cancelAnimationFrame(frame);
    message("Loading " + world.name + "…");
    try {
      if (scene?.world !== world || config.model !== options?.model || config.jersey !== options?.jersey) {
        const [road, bikeMesh] = await Promise.all([
          scene?.world === world ? scene : load("world-" + index + ".gz").then(data => readScene(data, world)),
          config.model === options?.model ? model : load("bike-" + String(config.model).padStart(2,"0") + ".gz").then(readBike)
        ]);
        draw?.dispose();
        scene = road;
        model = bikeMesh;
        profile = elevation(scene);
        draw = renderer(gl, scene, model, config.jersey);
      }
      options = config;
      reset();
      if (!initial) paused = false;
      document.body.dataset.world = world.id;
      canvas.setAttribute("aria-label", "Animated 3D ride through " + world.name);
      update("course", world.name);
      get("online").disabled = ride.replay;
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

  function paint(now) {
    const value = input();
    const [watts, rpm] = ride.power(value);
    get("signal").hidden = !ride.sensor || ride.done;
    if (ride.sensor) update("signal", value ? (value.bpm ? value.bpm + " bpm · " : "") + "Read only · set resistance on bike"
      : "Paused · Check power and cadence in Ride setup");
    update("speed", (ride.speed * 3.6).toFixed(1));
    update("watts", Math.round(watts));
    update("rpm", Math.round(rpm));
    update("grade", ride.grade.toFixed(1));
    update("elapsed", clock(ride.time));
    update("ascent", Math.floor(ride.ascent));
    update("distance", Math.floor(ride.position));
    update("lap", ride.replay ? 1 : 1 + ride.laps.length);
    progress.value = ride.position;
    profile(ride.position);
    get("online").disabled = ride.replay || ride.done;
    update("play", ride.done ? "Again" : paused ? "Play" : "Pause");
    const toGate = Math.ceil(ride.world.sprintStart - ride.position);
    update("split", ride.sprint !== null ? "Sprint · " + (ride.time - ride.sprint).toFixed(1) + " s"
      : toGate > 0 ? "Sprint in " + toGate + " m"
      : ride.best ? "Best sprint · " + ride.best.toFixed(2) + " s" : "Lap time · " + clock(ride.time - ride.lapStart));
    get("power").hidden = (ride.sensor && !ride.target) || ride.replay || ride.done || (!!ride.target && !!ride.plan?.test);
    get("erg").hidden = !!ride.plan;
    get("erg").setAttribute("aria-pressed", ride.erg);
    effort.hidden = !!ride.target;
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
    get("group").close();
    group.leave();
    paused = true;
    if (ride.sensor) { ride.ended = true; bike.disconnect(); }
    ride.sprint = null;
    document.body.classList.remove("quiet");
    paint(performance.now());
    results(ride);
  }

  // Never simulate a backlog after loading, pausing or losing visibility.
  function animate(now) {
    cancelAnimationFrame(frame);
    if (loading || document.hidden || gl.isContextLost() || !ride) return;
    const dt = last === undefined || paused || buffering ? 0 : clamp((now-last)/1000, 0, .1);
    last = now;
    const wasDone = ride.done;
    const value = input();
    if (ride.sensor && !ride.done && !value) {
      paused = true;
      ride.sprint = null;
    }
    ride.advance(dt, value);
    try {
      buffering = !draw(ride.distance, ride.turns, view, group.nearby(ride,now));
    } catch (error) {
      console.error(error);
      paused = true;
      document.body.classList.remove("quiet");
      group.leave();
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
    if (!wasDone && ride.done) finish();
    if (now >= nextHUD || paused) paint(now);
    if (!paused || buffering) frame = requestAnimationFrame(animate);
  }
  function resume() {
    last = undefined;
    nextHUD = 0;
    if (scene) animate(performance.now());
  }
  const openSetup = setup(catalog, begin);
  menu.onclick = () => {
    paused = true;
    if (ride) ride.sprint = null;
    document.body.classList.remove("quiet");
    resume();
    showReading();
    openSetup();
  };
  settings.addEventListener("close", () => {
    if (loading) return;
    if (ride?.sensor && !ride.done) resume();
    else if (bike.device) bike.disconnect();
  });
  get("back").onclick = () => summary.close();
  get("again").onclick = () => { summary.close(); menu.click(); };
  get("finish").onclick = finish;
  play.onclick = () => {
    if (ride.done && ride.sensor) { menu.click(); return; }
    if (ride.done) { group.leave(); reset(); }
    paused = !paused;
    if (paused) ride.sprint = null;
    resume();
  };
  get("restart").onclick = () => {
    if (ride.sensor && !bike.device) { menu.click(); return; }
    if (!canDiscard()) return;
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
    if (!ride.sensor && !ride.plan && !ride.replay) ride.erg = !ride.erg;
    resume();
  };
  get("up").onclick = () => { ride.shift(1); resume(); };
  get("down").onclick = () => { ride.shift(-1); resume(); };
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
    if (loading || !ride || settings.open || summary.open || get("group").open || event.repeat || event.metaKey ||
        event.ctrlKey || event.altKey || hud.hidden) return;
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
      ride.sprint = null;
      if (ride.sensor) paused = true;
    }
    resume();
  });
  window.addEventListener("resize", resume);
  canvas.addEventListener("webglcontextlost", event => {
    event.preventDefault();
    cancelAnimationFrame(frame);
    paused = true;
    if (ride) ride.sprint = null;
    document.body.classList.remove("quiet");
    message("Graphics interrupted. Waiting for WebGL to reconnect…");
  });
  canvas.addEventListener("webglcontextrestored", () => {
    if (!scene) return;
    draw = renderer(gl, scene, model, options.jersey);
    status.textContent = "Restoring " + scene.world.name + "…";
    resume();
  });
  await begin(0, { model:0, jersey:0xff5322 }, true);
}

start().catch(error => {
  console.error(error);
  message("Could not start the ride. Check that the complete bundle is served over HTTP and reload.");
});
