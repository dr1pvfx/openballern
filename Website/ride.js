"use strict";

const menu = document.querySelector(".menu");
menu.hidden = false;
menu.addEventListener("click", () => menu.setAttribute("aria-expanded", menu.getAttribute("aria-expanded") !== "true"));
document.addEventListener("click", event => {
  if (!menu.contains(event.target)) menu.setAttribute("aria-expanded", "false");
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
    menu.setAttribute("aria-expanded", "false");
    menu.focus();
  }
});

// Lap length in km, ascent in m and the same elevation harmonics as RideRoute.swift.
const worlds = [
  ["midnight", "Midnight Circuit", 10, 45, "Neon road markings lead into a city at night", [[4.5, 3, -.6], [2.1, 6, 2.64], [1.2, 12, -2.16]]],
  ["azure", "Azure Coast", 8, 116, "A sunny coastal road passes a lighthouse", [[24, 2, -.3], [-7, 4, .6 + Math.PI/2], [-3.5, 7, .2], [1.15, 14, 2.45]]],
  ["alpine", "Alpine Divide", 24, 402, "A high pass curves around a wall of snow", [[142, 1, -1.25], [54, 2, 1.74], [21, 5, 2.26], [6.5, 13, -1.15], [2.3, 25, .23]]],
  ["canyon", "Copper Canyon", 16, 293, "A desert road bends between rust-colored cliffs", [[53, 2, -.65], [21, 4, 2.58], [8.3, 9, -1.65], [3.2, 19, 1.8]]],
  ["blossom", "Blossom Valley", 6, 52, "Petals scatter across a tree-lined valley road", [[9.8, 2, 1.2], [4.5, 4, -1.7], [1.1, 9, 1.1]]],
  ["fjord", "Glacier Fjord", 12, 184, "A straight shoreline road beneath glacier cliffs", [[21, 3, 1.9], [10.5, 6, -1.3], [3.8, 11, .2], [1.75, 17, 2.1]]],
  ["dunes", "Suncrest Dunes", 4, 21, "A hot air balloon above a palm-lined desert road", [[4, 2, -1.7], [1.7, 4, 1.4], [.65, 7, 1.47]]],
  ["ember", "Ember Ridge", 20, 435, "A winding road through red volcanic hills", [[82, 2, -1.8], [43, 3, .07], [10.4, 8, 2.5], [3.8, 17, 1.1]]]
];

function drawProfile(hills) {
  const values = Array.from({length: 129}, (_, x) => hills.reduce((v, [height, cycles, offset]) =>
    v + height * Math.sin(cycles * x * Math.PI / 64 + offset), 0));
  const min = Math.min(...values);
  const span = Math.max(...values) - min;
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  path.setAttribute("d", "M" + values.map((y, x) => [x + 1, (30 - 26 * (y - min) / span).toFixed(1)]).join(" "));
  document.querySelector(".profile").replaceChildren(path);
}

let selected = 0;
const scene = document.querySelector("#scene");
const controls = document.querySelector(".gallery-controls");
drawProfile(worlds[0][5]);
controls.hidden = false;
controls.querySelectorAll("button").forEach((button, i) => button.addEventListener("click", async () => {
  selected = (selected + worlds.length + (i ? 1 : -1)) % worlds.length;
  const current = selected;
  const [id, name, length, ascent, alt, hills] = worlds[current];
  const preview = new Image();
  preview.src = "assets/" + id + ".png";
  try { await preview.decode(); } catch { return; }
  if (current !== selected) return;
  scene.src = preview.src;
  scene.alt = alt;
  document.querySelector("#course-name").textContent = name;
  document.querySelector("#course-stats").textContent = length + " km lap · " + ascent + " m ascent";
  drawProfile(hills);
}));

const shot = document.querySelector(".shot");
const image = shot.querySelector("img");
const choices = document.querySelectorAll(".choices details");
for (const choice of choices) {
  choice.addEventListener("toggle", () => {
    if (!choice.open) return;
    for (const other of choices) {
      if (other !== choice) other.open = false;
    }
    const {shot: file, alt} = choice.dataset;
    shot.href = image.src = "assets/" + file + ".png";
    image.alt = alt;
    document.querySelector("figcaption").hidden = file !== "hamburg";
  });
}

const viewer = document.querySelector("dialog");
shot.addEventListener("click", event => {
  if (event.metaKey || event.ctrlKey || event.shiftKey || !viewer.showModal) return;
  event.preventDefault();
  const enlarged = viewer.querySelector("img");
  enlarged.src = image.src;
  enlarged.alt = image.alt;
  viewer.showModal();
});
viewer.addEventListener("click", event => {
  if (event.target === viewer) viewer.close();
});
