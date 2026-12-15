import { hosted } from "./room.js";
import { clock, targetFor } from "./session.js";

const get = id => document.getElementById(id);
const svg = (name, attrs) => {
  const shape = document.createElementNS("http://www.w3.org/2000/svg", name);
  for (const [key, value] of Object.entries(attrs)) shape.setAttribute(key, value);
  return shape;
};

// Keep imported companion values in this tab. The offline launcher never
// needs an account, and the hosted ride only reads on explicit request.
async function companion() {
  const headers = { "X-Companion": "web" };
  const request = async path => {
    const response = await fetch("/v1/" + path, { headers, cache: "no-store", mode: "same-origin" });
    if (!response.ok) throw Error();
    return response.json();
  };
  const user = await request("session");
  if (!user.id || user.guest) return null;
  headers["X-Rider-ID"] = user.id;
  return request("companion");
}

export function setup({ worlds, plans, bikes }, start) {
  const dialog = get("setup");
  const mode = get("plan");
  const form = get("settings");
  const chart = get("chart");
  const blocks = get("blocks");
  const duration = plan => plan.blocks.reduce((sum, block) => sum + block.seconds, 0);
  let selected = 0;
  let imported = [];
  let generation = 0;

  function select(index) {
    selected = index;
    [...get("worlds").children].forEach((button, i) => button.setAttribute("aria-pressed", i === index));
  }
  worlds.forEach((world, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.id = world.id;
    button.textContent = world.name;
    const info = document.createElement("span");
    info.textContent = world.length / 1000 + " km · " + world.ascent + " m up";
    button.append(info);
    button.onclick = () => select(index);
    get("worlds").append(button);
  });
  select(0);
  const model = get("model");
  bikes.forEach((bike,i) => model.add(new Option(bike.name,String(i))));
  const selectBike = () => { get("bike-name").textContent = bikes[model.selectedIndex].name; };
  model.onchange = selectBike;
  selectBike();

  mode.add(new Option("Free ride", "free"));
  for (const [i, plan] of plans.entries()) {
    mode.add(new Option(plan.name + " · " + clock(duration(plan)), String(i)));
  }
  mode.add(new Option("Build a workout", "custom"));
  mode.add(new Option("One-lap replay", "replay"));

  function readBlocks() {
    return [...blocks.children].map((row, i) => {
      const [length, target, unit] = row.querySelectorAll("input,select");
      return { name: "Interval " + (i+1), seconds: +length.value, percent: +target.value, absolute: unit.value === "W" };
    });
  }
  function chosen() {
    if (mode.value === "custom") return { name: "Custom workout", blocks: readBlocks() };
    if (mode.value.startsWith("saved-")) return imported[Number(mode.value.slice(6))];
    return mode.value === "free" || mode.value === "replay" ? null : plans[Number(mode.value)];
  }
  function preview() {
    const plan = chosen();
    get("editor").hidden = mode.value !== "custom";
    for (const el of blocks.querySelectorAll("input,select")) el.disabled = get("editor").hidden;
    get("add").disabled = blocks.children.length >= 100;
    get("repeat").disabled = blocks.children.length < 2 || blocks.children.length > 98;
    chart.toggleAttribute("hidden", !plan);
    chart.replaceChildren();
    const label = get("preview");
    if (!plan) {
      label.textContent = mode.value === "free" ? "Change gears or switch to a fixed target during your ride." :
        "Watch the recorded demo for one lap. Power controls are off.";
      return;
    }
    const ftp = +get("ftp").value;
    if (!form.checkValidity()) { label.textContent = "Check your interval and rider settings."; return; }
    const total = duration(plan);
    const targets = plan.blocks.map(block => targetFor(block, ftp));
    const max = Math.max(...targets, ftp);
    let offset = 0;
    plan.blocks.forEach((block, i) => {
      const power = targets[i];
      const width = 480 * block.seconds / total;
      const height = 50 * (power ?? ftp) / max;
      const bar = svg("rect", { x: offset, width, y: 54-height, height, stroke: "#0e1629",
        fill: !power ? "#929db6" : power > ftp ? "#ff752e" : power >= .8*ftp ? "#ffbe5a" : "#62d8c6" });
      const title = svg("title", {});
      title.textContent = block.name + " · " + clock(block.seconds) + " · " + (power ? power + " W" : "Self-paced");
      bar.append(title);
      chart.append(bar);
      offset += width;
    });
    const fixed = targets.filter(Boolean);
    label.textContent = clock(total) + " · " + plan.blocks.length + " intervals · " +
      Math.min(...fixed) + "–" + Math.max(...fixed) + " W" + (targets.includes(null) ? " + self-paced effort" : "");
  }

  function add(block) {
    if (blocks.children.length >= 100) return;
    const row = document.createElement("div");
    row.innerHTML = '<label>Seconds<input type="number" min="5" max="10800" required></label>' +
      '<label>Target<input type="number" required></label><label>Unit<select><option>% FTP</option><option>W</option></select></label>' +
      '<button type="button" aria-label="Remove interval">×</button>';
    const [length, target, unit, remove] = row.querySelectorAll("input,select,button");
    length.value = block.seconds;
    target.value = block.percent;
    unit.value = block.absolute ? "W" : "% FTP";
    function range() {
      [target.min, target.max] = unit.value === "W" ? [30,800] : [20,250];
    }
    unit.oninput = range;
    range();
    remove.onclick = () => { if (blocks.children.length > 1) row.remove(); preview(); };
    blocks.append(row);
  }
  add({seconds: 60, percent: 60});
  add({seconds: 30, percent: 95});
  get("add").onclick = () => { add({ seconds: 60, percent: 70 }); preview(); blocks.lastChild.querySelector("input").focus(); };
  get("repeat").onclick = () => { readBlocks().slice(-2).forEach(add); preview(); blocks.scrollTop = blocks.scrollHeight; };
  form.oninput = preview;
  mode.onchange = preview;

  const sync = get("companion");
  sync.hidden = !hosted;
  sync.onclick = async () => {
    const token = ++generation;
    sync.disabled = true;
    const status = get("sync");
    status.textContent = "Reading your setup…";
    try {
      const library = await companion();
      if (token !== generation) return;
      if (!library) {
        const link = document.createElement("a");
        link.href = "/login";
        link.target = "_blank";
        link.rel = "noopener";
        link.textContent = "Sign in to Companion";
        status.replaceChildren(link, " in a new tab, then try again.");
        return;
      }
      const { profile, workouts, garage } = library;
      const frame = bikes.findIndex(bike => bike.id === garage?.clubBike);
      if (frame >= 0) { model.selectedIndex = frame; selectBike(); }
      if (/^#[0-9a-f]{6}$/i.test(garage?.jerseyColor)) get("jersey").value = garage.jerseyColor;
      if (profile) {
        get("weight").value = profile.weight;
        get("ftp").value = profile.ftp;
        const index = worlds.findIndex(world => world.id === profile.preferredWorld);
        if (index >= 0) select(index);
      }
      mode.querySelectorAll('option[value^="saved-"]').forEach(option => option.remove());
      imported = workouts;
      workouts.forEach((workout, i) => mode.add(new Option("Companion · " + workout.name, "saved-" + i)));
      status.textContent = (profile ? "Rider settings loaded. " : "") + workouts.length + " saved workouts in Ride mode.";
      preview();
    } catch {
      if (token === generation) status.textContent = "Could not read Companion. Check your sign-in and retry.";
    } finally { sync.disabled = false; }
  };
  form.onsubmit = event => {
    event.preventDefault();
    start(selected, { model: model.selectedIndex, jersey: parseInt(get("jersey").value.slice(1),16), plan: chosen(), replay: mode.value === "replay",
      weight: +get("weight").value, ftp: +get("ftp").value });
  };
  get("cancel").onclick = () => dialog.close();
  dialog.addEventListener("close", () => { generation++; get("sync").textContent = ""; });
  preview();
  return () => { preview(); dialog.showModal(); };
}
