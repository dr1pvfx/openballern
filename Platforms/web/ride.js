import { cameras, load, readScene, renderer, sample } from "./scene.js";

const get = id => document.getElementById(id);
const canvas = document.querySelector("canvas");
const status = document.querySelector("[role=status]");
const hud = document.querySelector("main");
const progress = document.querySelector("progress");
const play = get("play");

function message(text) {
  hud.hidden = true;
  status.textContent = text;
  status.hidden = false;
}

async function start() {
  const gl = canvas.getContext("webgl2", { alpha: true, antialias: true });
  if (!gl) {
    message("WebGL 2 is unavailable. Try a browser with hardware acceleration enabled.");
    return;
  }
  if (!globalThis.DecompressionStream) {
    message("This ride needs gzip support. Try a newer browser.");
    return;
  }
  const [data, wasm] = await Promise.all([
    load("scene.gz"),
    document.body.hasAttribute("data-physics") && load("physics.wasm").then(bytes => WebAssembly.instantiate(bytes))
  ]);
  const scene = readScene(data);
  const physics = wasm?.instance?.exports;
  if (physics) get("power").hidden = false;
  get("mode").textContent = physics ? "Simulated ride" : "Demo replay";
  get("length").textContent = progress.max = scene.length;
  let draw = renderer(gl, scene);
  let frame, last, time, distance, speed, rpm, watts, turns;
  let nextHUD = 0, buffering = false;
  const effort = get("effort");
  const fields = ["speed", "watts", "rpm", "grade", "distance", "lap"].map(get);
  function update(node, value) {
    const text = String(value);
    if (node.textContent !== text) node.textContent = text;
  }
  let view = 0;
  let paused = matchMedia("(prefers-reduced-motion: reduce)").matches;

  function reset() {
    time = distance = turns = 0;
    speed = 8;
    last = undefined;
  }
  function advance(dt) {
    time += dt;
    if (physics) {
      watts = Number(effort.value);
      rpm = watts > 0 ? 85 : 0;
      const grade = sample(scene.route, 7, distance % scene.length, 6);
      speed = physics.speed(speed, watts, grade, dt);
      distance += physics.meters();
    } else {
      const t = Math.min(time * 10, scene.samples - 1);
      const value = i => sample(scene.trace, 4, t, i);
      distance = Math.min(scene.length, value(0));
      speed = value(1);
      watts = value(2);
      rpm = value(3);
    }
    turns += dt * rpm / 60;
  }

  function finished() { return !physics && distance >= scene.length; }

  // Draw at display speed, but only touch changed HUD fields at 10 Hz.
  function paint(now) {
    const position = finished() ? scene.length : distance % scene.length;
    const values = [(speed * 3.6).toFixed(1), Math.round(watts), Math.round(rpm),
      sample(scene.route, 7, position, 6).toFixed(1), Math.floor(position),
      finished() ? 1 : 1 + Math.floor(distance / scene.length)];
    fields.forEach((node, i) => update(node, values[i]));
    progress.value = position;
    update(play, finished() ? "Again" : paused ? "Play" : "Pause");
    nextHUD = now + 100;
  }

  // Freeze simulated time while waiting for scenery, in hidden tabs and
  // during context recovery. Never simulate a backlog on return.
  function animate(now) {
    cancelAnimationFrame(frame);
    if (document.hidden || gl.isContextLost()) return;
    const dt = last === undefined || paused || buffering ? 0 : Math.max(0, Math.min(.1, (now - last) / 1000));
    last = now;
    advance(dt);
    if (finished()) paused = true;
    try {
      buffering = !draw(distance, turns, view);
    } catch (error) {
      console.error(error);
      message("Could not load the next section of Azure Coast. Check your connection and reload.");
      return;
    }
    if (buffering && status.hidden) {
      status.hidden = false;
      status.textContent = "Loading Azure Coast…";
    } else if (!buffering && !status.hidden) {
      status.hidden = true;
      hud.hidden = false;
    }
    if (now >= nextHUD || paused) paint(now);
    if (!paused || buffering) frame = requestAnimationFrame(animate);
  }
  function resume() {
    last = undefined;
    nextHUD = 0;
    animate(performance.now());
  }
  play.onclick = () => {
    if (finished()) reset();
    paused = !paused;
    resume();
  };
  get("restart").onclick = () => { reset(); resume(); };
  get("camera").onclick = () => {
    view = (view + 1) % cameras.length;
    get("camera").querySelector("span").textContent = cameras[view].title;
    resume();
  };
  effort.oninput = () => { nextHUD = 0; if (paused) resume(); };
  window.addEventListener("keydown", event => {
    if (event.repeat || event.metaKey || event.ctrlKey || event.altKey) return;
    if (event.code === "KeyC") get("camera").click();
    if (event.code === "Space" && !event.target.matches("button,input")) {
      event.preventDefault();
      play.click();
    }
  });
  document.addEventListener("visibilitychange", resume);
  window.addEventListener("resize", resume);
  canvas.addEventListener("webglcontextlost", event => {
    event.preventDefault();
    cancelAnimationFrame(frame);
    paused = true;
    message("Graphics interrupted. Waiting for WebGL to reconnect…");
  });
  canvas.addEventListener("webglcontextrestored", () => {
    draw = renderer(gl, scene);
    status.textContent = "Restoring Azure Coast…";
    resume();
  });
  reset();
  resume();
}

start().catch(error => {
  console.error(error);
  message("Could not start the ride. Check that the complete bundle is served over HTTP and reload.");
});
