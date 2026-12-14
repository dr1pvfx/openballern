import { worlds } from "./assets/worlds.js";

const menu = document.querySelector(".menu");
menu.addEventListener("click", () =>
  menu.setAttribute("aria-expanded", menu.getAttribute("aria-expanded") !== "true")
);
document.addEventListener("click", (event) => {
  if (!menu.contains(event.target)) menu.setAttribute("aria-expanded", "false");
});
document.addEventListener("keydown", (event) => {
  if (event.key === "Escape" && menu.getAttribute("aria-expanded") === "true") {
    menu.setAttribute("aria-expanded", "false");
    menu.focus();
  }
});

function drawProfile(hills) {
  const values = Array.from({ length: 129 }, (_, x) =>
    hills.reduce((v, [height, cycles, offset]) => v + height * Math.sin((cycles * x * Math.PI) / 64 + offset), 0)
  );
  const min = Math.min(...values);
  const span = Math.max(...values) - min;
  const path = document.createElementNS("http://www.w3.org/2000/svg", "path");
  path.setAttribute("d", "M" + values.map((y, x) => [x + 1, (30 - (26 * (y - min)) / span).toFixed(1)]).join(" "));
  document.querySelector(".profile").replaceChildren(path);
}

let selected = 0;
const scene = document.querySelector("#scene");
const controls = document.querySelector(".gallery-controls");
drawProfile(worlds[0][5]);
controls.hidden = false;
controls.querySelectorAll("button").forEach((button, i) =>
  button.addEventListener("click", async () => {
    selected = (selected + worlds.length + (i ? 1 : -1)) % worlds.length;
    const current = selected;
    const [id, name, length, ascent, alt, hills] = worlds[current];
    const preview = new Image();
    preview.src = "assets/" + id + ".png";
    try {
      await preview.decode();
    } catch {
      return;
    }
    if (current !== selected) return;
    scene.src = preview.src;
    scene.alt = alt;
    document.querySelector("#course-index").textContent = String(current + 1).padStart(2, "0");
    document.querySelector("#course-name").textContent = name;
    document.querySelector("#course-stats").textContent = length + " km lap · " + ascent + " m ascent";
    drawProfile(hills);
  })
);

let start;
scene.addEventListener("pointerdown", (e) => {
  start = e.clientX;
  scene.setPointerCapture(e.pointerId);
});
scene.addEventListener("pointerup", (e) => {
  if (Math.abs(e.clientX - start) > 50) controls.children[Number(start > e.clientX)].click();
});

for (const choice of document.querySelectorAll(".choices details")) {
  choice.addEventListener("toggle", () => {
    if (!choice.open) return;
    const image = choice.closest(".showcase").querySelector("img");
    image.src = "/assets/" + choice.dataset.image;
    image.alt = choice.querySelector("summary").textContent;
    if (choice.matches(":focus-within") && image.getBoundingClientRect().bottom < 80) {
      image.scrollIntoView({ block: "start" });
    }
  });
}

// Use close crops for browsing parts and the full game UI for inspection.
const garageShots = document.querySelectorAll("#garage [data-image]");
const strip = document.createElement("div");
strip.className = "detail-strip";
document.querySelector("#garage figure").append(strip);
for (const part of garageShots) {
  const button = document.createElement("button");
  const thumb = new Image();
  thumb.src = "/assets/detail-" + part.dataset.image;
  thumb.alt = "";
  thumb.loading = "lazy";
  button.append(thumb);
  button.setAttribute("aria-label", "Show " + part.querySelector("summary").textContent);
  button.setAttribute("aria-pressed", String(part.open));
  button.onclick = () => {
    part.open = true;
  };
  part.addEventListener("toggle", () => button.setAttribute("aria-pressed", String(part.open)));
  strip.append(button);
}

const viewer = document.querySelector("dialog");
const media = viewer.querySelector(".media");
function show(element, caption) {
  document.querySelector("#traffic video").pause();
  if (element instanceof HTMLImageElement) {
    element.tabIndex = 0;
    element.setAttribute("role", "button");
    element.setAttribute("aria-label", "Zoom image");
    element.onclick = () => element.classList.toggle("zoomed");
    element.onkeydown = (e) => {
      if (e.key === "Enter" || e.key === " ") {
        e.preventDefault();
        element.click();
      }
    };
  }
  media.replaceChildren(element);
  viewer.querySelector("p").textContent = caption;
  viewer.showModal();
  media.scrollTo(0, 0);
}
const captions = {
  "ultra-hamburg": "ULTRA · A fixed route through Hamburg’s 2022 aerial survey. Rendered frame by frame on Mac.",
  "ultra-rider": "ULTRA · The ride simulation drives the pedals, wheels and rider at 87 rpm. Rendered frame by frame on Mac.",
  traffic: "Traffic mode · A driver cuts in. Hit Anzeigen within 12 seconds to earn 5 XP on a saved trainer ride.",
  "rider-studio": "Garage · Rider fit, helmets, custom wheels and two different drivetrains in motion.",
  hamburg: "Real roads · Riding a GPX track around Hamburg’s Außenalster.",
  pedaling: "Pedal stroke · Simulated cadence changes from 60 to 98 rpm, then the rider coasts."
};
for (const button of document.querySelectorAll("[data-clip]")) {
  button.onclick = () => {
    const id = button.dataset.clip;
    const video = document.createElement("video");
    video.playsInline = video.controls = true;
    video.src = "/assets/" + id + ".mp4";
    video.poster = "/assets/" + id + "-poster.webp";
    show(video, captions[id]);
    video.play().catch(() => {});
  };
}
for (const button of document.querySelectorAll("[data-zoom]")) {
  button.onclick = () => {
    const source = button.closest("figure").querySelector("img");
    const image = new Image();
    image.src = button.dataset.full ? "/assets/" + button.dataset.full : source.src;
    image.alt = source.alt;
    show(image, source.alt);
  };
}
document.querySelector("[data-reward]").onclick = () => {
  const img = new Image();
  img.src = "/assets/traffic-rewards.webp";
  img.alt = "Ride XP breakdown after a report";
  show(img, "The Traffic bonus appears on the finish screen.");
};
viewer.addEventListener("close", () => media.replaceChildren());
viewer.onclick = (event) => {
  if (event.target === viewer) viewer.close();
};

fetch("/v1/session", { headers: { "X-Companion": "web" } })
  .then(async (response) => {
    if (!response.ok || (await response.json()).guest) return;
    const links = document.querySelector(".account-links");
    const button = links.querySelector(".btn");
    button.firstChild.textContent = "Companion ";
    button.href = "/companion";
    links.replaceChildren(button);
  })
  .catch(() => {});
