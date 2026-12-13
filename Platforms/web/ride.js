import { cameras, readScene, renderer, sample } from "./scene.js";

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

async function load(path) {
  const res = await fetch(path);
  if (!res.ok) throw Error(`${path} returned ${res.status}`);
  return res.arrayBuffer();
}

async function start() {
  const gl = canvas.getContext("webgl2", { alpha: true, antialias: true });
  if (!gl) {
    message("WebGL 2 is unavailable. Try a browser with hardware acceleration enabled.");
    return;
  }
  const scene = readScene(await load("scene.bin"));
  let physics;
  if (document.body.hasAttribute("data-physics")) {
    const { instance } = await WebAssembly.instantiate(await load("physics.wasm"));
    physics = instance.exports;
    get("power").hidden = false;
  }
  get("mode").textContent = physics ? "Simulated ride" : "Demo replay";
  get("length").textContent = progress.max = scene.length;
  let draw = renderer(gl, scene);
  let frame, last, time, distance, speed, rpm, watts, turns;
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
      watts = Number(get("effort").value);
      rpm = watts > 0 ? 85 : 0;
      const grade = sample(scene.route, 7, distance, 6);
      speed = physics.speed(speed, watts, grade, dt);
      distance = Math.min(scene.length, distance + physics.meters());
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

  function paint() {
    if (gl.isContextLost()) return;
    draw(distance, turns, view);
    get("speed").textContent = (speed * 3.6).toFixed(1);
    get("watts").textContent = Math.round(watts);
    get("rpm").textContent = Math.round(rpm);
    get("grade").textContent = sample(scene.route, 7, distance, 6).toFixed(1);
    get("distance").textContent = Math.floor(distance);
    progress.value = distance;
    play.textContent = distance >= scene.length ? "Again" : paused ? "Play" : "Pause";
  }

  // At most one scheduled frame. Never fast-forward across a hidden tab,
  // paused ride or lost WebGL context.
  function animate(now) {
    cancelAnimationFrame(frame);
    if (document.hidden || gl.isContextLost()) return;
    const dt = last === undefined || paused ? 0 : Math.max(0, Math.min(.1, (now - last) / 1000));
    last = now;
    advance(dt);
    if (distance >= scene.length) paused = true;
    paint();
    if (!paused) frame = requestAnimationFrame(animate);
  }
  function resume() {
    last = undefined;
    animate(performance.now());
  }
  play.onclick = () => {
    if (distance >= scene.length) reset();
    paused = !paused;
    resume();
  };
  get("restart").onclick = () => { reset(); resume(); };
  get("camera").onclick = () => {
    view = (view + 1) % cameras.length;
    get("camera").querySelector("span").textContent = cameras[view].title;
    paint();
  };
  get("effort").oninput = () => { if (paused) resume(); };
  window.addEventListener("keydown", event => {
    if (event.repeat || event.metaKey || event.ctrlKey || event.altKey) return;
    if (event.code === "KeyC") get("camera").click();
    if (event.code === "Space" && !event.target.matches("button,input")) {
      event.preventDefault();
      play.click();
    }
  });
  document.addEventListener("visibilitychange", resume);
  window.addEventListener("resize", paint);
  canvas.addEventListener("webglcontextlost", event => {
    event.preventDefault();
    cancelAnimationFrame(frame);
    paused = true;
    message("Graphics interrupted. Waiting for WebGL to reconnect…");
  });
  canvas.addEventListener("webglcontextrestored", () => {
    draw = renderer(gl, scene);
    status.hidden = true;
    hud.hidden = false;
    resume();
  });
  reset();
  resume();
  status.hidden = true;
  hud.hidden = false;
}

start().catch(error => {
  console.error(error);
  message("Could not start the ride. Check that the complete bundle is served over HTTP and reload.");
});
