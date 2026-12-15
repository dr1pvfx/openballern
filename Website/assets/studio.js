import { $, notice } from "./common.js";
import { paint } from "./paint.js";
import { mesh, mix, renderer, tau } from "./studio-mesh.js";
import { model, pedal } from "./studio-model.js";

export const stage = `<div class="studio">
  <div class="stage">
    <canvas id="model" width="1152" height="720" tabindex="0" aria-label="3D preview. Drag or use arrow keys to rotate. Home resets the view."></canvas>
    <canvas id="paint" hidden width="960" height="560" aria-label="Club frame paint reference"></canvas>
    <span id="view-hint">Drag to rotate</span>
    <button type="button" id="toggle-rider">Show rider</button>
  </div>
  <div class="studio-controls">
    <button type="button" aria-label="Rotate left" id="left">↶</button>
    <select aria-label="Focus preview" id="focus"></select>
    <button type="button" id="flip">Flip</button>
    <button type="button" id="home">Reset view</button>
    <button type="button" aria-label="Rotate right" id="right">↷</button>
    <button type="button" id="play" aria-pressed="false">Spin</button>
    <select id="cadence" aria-label="Preview cadence">${[45, 60, 75, 90, 105, 120]
      .map((rpm) => `<option value="${rpm}" ${rpm === 90 ? "selected" : ""}>${rpm} rpm</option>`)
      .join("")}</select>
    <button type="button" id="reference">Paint photo</button>
  </div>
</div>`;

export function studio(profile) {
  const canvas = $("#model"),
    photo = $("#paint"),
    focus = $("#focus"),
    play = $("#play");
  const hint = $("#view-hint"),
    toggle = $("#toggle-rider"),
    controls = $(".studio-controls");
  const reference = $("#reference"),
    cadence = $("#cadence");
  let gl = renderer(canvas);
  const atlas = document.createElement("canvas");
  atlas.width = 512;
  atlas.height = 2048;
  const ink = atlas.getContext("2d");
  let subject,
    scene,
    section = "bike",
    withRider = false,
    photoMode = !gl;
  let yaw,
    tilt,
    phase = 1,
    playing = false,
    last = 0,
    pending,
    dirty = true;
  let geometry,
    motion,
    visible = true;
  const observer = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    if (visible) schedule();
  });
  observer.observe(canvas);
  const showRider = () => section !== "bike" || withRider;

  function schedule() {
    if (!pending) pending = requestAnimationFrame(render);
  }
  function render(now) {
    pending = null;
    if (!visible || !canvas.isConnected || photoMode || !gl) return;
    if (dirty) {
      ink.clearRect(0, 0, atlas.width, atlas.height);
      const fixed = mesh(geometry, ink);
      scene = model(fixed, subject, profile, showRider());
      const vertices = fixed.buffer();
      geometry = new Float32Array(vertices.buffer);
      gl.upload(0, vertices, atlas);
    }
    if (playing) {
      phase = (phase + (Math.min((now - last) / 1000, 0.05) * tau * Number(cadence.value)) / 60) % tau;
      last = now;
      schedule();
    }
    if (playing || dirty) {
      const moving = mesh(motion);
      pedal(moving, scene, phase);
      const vertices = moving.buffer();
      motion = new Float32Array(vertices.buffer);
      gl.upload(1, vertices);
      dirty = false;
    }
    const { bike, head, hip, shoulder, k } = scene;
    const large = k.kidTrailer || k.poolNoodle;
    let full = showRider() ? [[0, 0.89, 0], 2.08] : [[0, 0.51, -0.03], 1.22];
    if (large) full = [[0, showRider() ? 0.87 : 0.52, k.kidTrailer ? 0.49 : 0], 2.42];
    else if (k.windbreakDiameter) full = [[0, showRider() ? 0.87 : 0.57, 0.18], showRider() ? 2.08 : 1.55];
    const shots = {
      Full: full,
      Frame: [[0, 0.55, -0.03], 0.86],
      Drive: [[0, 0.3, 0.23], 0.63],
      Crank: [bike.crank, 0.47],
      Cockpit: [bike.grip.map((v, i) => (i ? v : 0)), 0.55],
      Front: [bike.front, 0.85],
      Rear: [bike.rear, 0.85],
      Hub: [bike.rear, 0.32],
      Cassette: [bike.rear, 0.38],
      Jersey: [mix(hip, shoulder, 0.57), 0.81],
      Head: [head, 0.48]
    };
    gl.draw(...shots[focus.value], yaw, tilt, phase);
  }
  function update(next) {
    subject = next;
    dirty = true;
    if (photoMode) {
      paint(
        photo,
        subject.bike,
        subject.k.frameColor === subject.bike.paint ? undefined : subject.k.frameColor
      ).catch(() => {
        if (photo.isConnected) notice("Frame preview unavailable.", true);
      });
    } else schedule();
  }
  function rotate(by, pitch = 0) {
    yaw = (yaw + by) % tau;
    tilt = Math.max(-0.55, Math.min(0.95, tilt + pitch));
    schedule();
  }
  function reset() {
    const shot = focus.value;
    yaw = { Head: 2.72, Jersey: 0.18, Hub: 0.62, Cockpit: 2.04, Drive: 1.33 }[shot] || (showRider() ? 1.94 : 1.48);
    tilt = shot === "Jersey" ? 0.55 : shot === "Cockpit" ? 0.48 : 0.12;
    schedule();
  }
  function refreshControls() {
    canvas.hidden = photoMode;
    photo.hidden = !photoMode;
    toggle.hidden = section !== "bike" || photoMode;
    toggle.textContent = withRider ? "Bike only" : "Show rider";
    hint.textContent = !gl
      ? "Paint only · 3D requires WebGL 2"
      : photoMode
        ? "Club frame · paint only"
        : "Drag to rotate";
    controls.hidden = !gl;
    for (const element of controls.children) element.hidden = photoMode && element !== reference;
    reference.textContent = photoMode ? "Back to 3D" : "Paint photo";
    play.textContent = playing ? "Pause" : showRider() ? "Pedal" : "Spin";
    play.setAttribute("aria-pressed", playing);
  }
  function select(next, group) {
    section = next;
    const shots = ["Full"];
    if (section === "bike") shots.push("Frame", "Drive", "Crank", "Cockpit", "Front", "Rear", "Hub", "Cassette");
    if (showRider()) shots.push("Jersey", "Head");
    focus.replaceChildren(...shots.map((name) => new Option(name, name)));
    focus.value =
      section === "jersey"
        ? "Jersey"
        : section === "rider"
          ? ["Face", "Hair", "Eyewear"].includes(group)
            ? "Head"
            : "Full"
          : { Hubs: "Hub", Cockpit: "Cockpit", Drive: "Drive", Decals: "Frame" }[group] || "Full";
    photoMode = !gl;
    refreshControls();
    reset();
    if (subject) update(subject);
  }
  canvas.onwebglcontextlost = (event) => {
    event.preventDefault();
    gl = null;
    playing = false;
    select(section);
  };
  canvas.onwebglcontextrestored = () => {
    gl = renderer(canvas);
    select(section);
  };
  toggle.onclick = () => {
    withRider = !withRider;
    select(section);
  };
  reference.onclick = () => {
    photoMode = !photoMode;
    playing = false;
    refreshControls();
    update(subject);
  };
  $("#left").onclick = () => rotate(-tau / 8);
  $("#right").onclick = () => rotate(tau / 8);
  $("#flip").onclick = () => rotate(tau / 2);
  $("#home").onclick = reset;
  focus.onchange = reset;
  play.onclick = () => {
    playing = !playing;
    last = performance.now();
    refreshControls();
    schedule();
  };
  canvas.onkeydown = (event) => {
    const step = tau / 24;
    const moves = { ArrowLeft: [-step], ArrowRight: [step], ArrowUp: [0, 0.1], ArrowDown: [0, -0.1] };
    if (event.key === "Home") reset();
    else if (moves[event.key]) rotate(...moves[event.key]);
    else return;
    event.preventDefault();
  };
  let drag;
  canvas.onpointerdown = (event) => {
    if (!event.isPrimary || event.button !== 0) return;
    canvas.setPointerCapture(event.pointerId);
    drag = event;
  };
  canvas.onpointermove = (event) => {
    if (!drag || !canvas.hasPointerCapture(event.pointerId)) return;
    const scale = tau / canvas.clientWidth;
    rotate((event.clientX - drag.clientX) * scale, (event.clientY - drag.clientY) * scale * 0.4);
    drag = event;
  };
  canvas.onlostpointercapture = () => {
    drag = null;
  };
  select(section);
  return {
    update,
    select,
    dispose() {
      observer.disconnect();
      cancelAnimationFrame(pending);
      gl?.dispose();
      canvas.onwebglcontextrestored = canvas.onwebglcontextlost = null;
    }
  };
}
