import { $, bind, esc, notice, option, page, save, state, submit, title, values } from "./common.js";
import { courseLabel, virtualCourses } from "./worlds.js";

const fields = [
  [
    "weight",
    "Weight",
    "kg",
    25,
    250,
    "Weight affects climbing speed and watts per kilo. Use your body weight without the bike."
  ],
  [
    "height",
    "Height",
    "cm",
    120,
    225,
    "Height sets your rider’s reach, saddle position and frontal area. Measure without shoes."
  ],
  [
    "ftp",
    "Functional threshold power",
    "W",
    40,
    600,
    "FTP sets the scale for percentage-based intervals. Try a ramp or 20-minute test on your Mac to refine it."
  ],
  [
    "weeklyMinutes",
    "Weekly goal",
    "min",
    5,
    10080,
    "Choose how much time you want to ride each week. Divide a big goal into shorter rides in Training plans."
  ]
];
function choices(key) {
  const ranges =
    key === "weight"
      ? [
          [25, 50],
          [50, 60],
          [60, 70],
          [70, 80],
          [80, 90],
          [90, 100],
          [100, 120],
          [120, 150],
          [150, 200],
          [200, 250]
        ]
      : [
          [120, 150],
          [150, 160],
          [160, 170],
          [170, 180],
          [180, 190],
          [190, 200],
          [200, 225]
        ];
  if (key === "ftp")
    return `<p>New to power training? Try the lowest starting value. If you already ride regularly, choose a higher estimate. Adjust it after your first test.</p>
    <div class="tools">${[1.5, 2, 2.5, 3].map((n) => `<button type="button" class="chip" data-wkg="${n}">${n} W/kg</button>`).join("")}</div>
    <p>Know your best 20-minute average? Use 95% of that power.</p>
    <div class="tools"><input type="number" aria-label="20-minute average in watts" placeholder="Watts" id="test-power" step="any">
    <button class="chip" type="button" id="test-ftp">Use result</button></div>`;
  if (key === "weeklyMinutes")
    return `<p>How many 30-minute rides fit your week?</p><div class="tools">${[1, 2, 3, 4, 5, 6, 7]
      .map((n) => `<button type="button" class="chip" data-guess="${30 * n}">${n}</button>`)
      .join("")}</div>`;
  return `<p>Choose your approximate range. We’ll use the midpoint.</p><div class="tools">${ranges
    .map(
      ([a, b]) => `<button type="button" class="chip" data-guess="${Math.round((a + b) / 2)}">${a}–${b}</button>`
    )
    .join("")}</div>`;
}
const conditions = [
  ["position", "Riding position", ["Auto", "Upright", "Hoods", "Drops", "Aero"]],
  ["surface", "Road surface", ["paved", "hardpack", "loose"]],
  ["meter", "Bluetooth power", ["Trainer / hub", "Pedals / crank"]]
];
const measurements = [
  ["bikeKg", "Loaded bike · kg", 4, 60],
  ["cda", "Drag · CdA m²", 0.12, 1.2],
  ["crr", "Rolling · Crr", 0.001, 0.08]
];

function speedControls(speed = {}) {
  return `<details id="speed" ${Object.keys(speed).length ? "open" : ""}><summary>Speed settings</summary>
    <div class="stack">
    ${conditions
      .map(
        ([key, label, options]) =>
          `<label>${label}<select name="${key}">${options.map((v) => option(v, v[0].toUpperCase() + v.slice(1), speed[key])).join("")}</select></label>`
      )
      .join("")}
    <small>Auto follows your handlebars. Choose where your sensor measures power.</small>
    <h3>Calibration</h3>
    <small>Blank values follow your setup. Measurements override the bike weight, position or tyre and road estimates on every bike.</small>
    ${measurements
      .map(
        ([key, label, min, max]) =>
          `<label>${label}<input type="number" step="any" inputmode="decimal" name="${key}" min="${min}" max="${max}" placeholder="Auto · ${min}–${max}" value="${esc(speed[key])}"></label>`
      )
      .join("")}
    <button class="chip" type="button" id="clear-speed">Clear measurements</button>
    </div></details>`;
}

function worldPreview(course) {
  const [, , , , scenery = "azure", outline] = virtualCourses.find(([id]) => id === course) ?? [];
  if (scenery === "grandPrix") {
    const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 360 162"><rect width="360" height="162" fill="#0f1823"/><path d="${outline}" stroke="#68dca0" stroke-linejoin="round" stroke-width="5" fill="none"/></svg>`;
    return "data:image/svg+xml," + encodeURIComponent(svg);
  }
  if (scenery === "glenmore") return "/assets/glenmore.svg";
  return `/assets/${scenery}.png`;
}

export function profile() {
  const rider = state.data.profile || { name: state.user.name, preferredWorld: "azure", weeklyMinutes: 90 };
  page.innerHTML =
    title(
      state.data.profile ? "My profile" : "Set up your rider",
      "Your display name is public. Measurements and training targets stay private to your account."
    ) +
    `<form class="columns" id="rider">
      <section class="stack panel">
        <label>Display name<input name="name" required maxlength="30" value="${esc(rider.name)}"></label>
        ${fields
          .map(
            ([key, label, unit, min, max, explain]) => `<div class="measurement">
          <div class="row"><label for="${key}">${label}</label>
            <button type="button" class="hint" aria-label="About ${label}" aria-controls="help-${key}" aria-expanded="false">?</button>
            <button type="button" class="estimate" aria-expanded="false" aria-controls="guess-${key}">Estimate</button></div>
          <div class="help" id="help-${key}" hidden>${explain}</div>
          <div class="unit"><input id="${key}" name="${key}" type="number" inputmode="${key === "weight" ? "decimal" : "numeric"}" step="${key === "weight" ? "any" : 1}" min="${min}" max="${max}" value="${esc(rider[key])}" placeholder="${min}–${max}" required><span>${unit}</span></div>
          <div id="guess-${key}" class="guess" hidden>${choices(key)}</div></div>`
          )
          .join("")}
        <output id="ratio" aria-live="polite"></output><div id="zones" hidden></div>
      </section>
      <section class="stack">
        <div class="panel stack">
          <img class="world-image" src="${worldPreview(rider.preferredWorld)}" alt="">
          <small id="gp-attribution"${rider.preferredWorld?.startsWith("gp") ? "" : " hidden"}>
            Maps adapted from <a href="https://github.com/julesr0y/f1-circuits-svg">julesr0y</a> and <a href="https://github.com/f1db/f1db">F1DB</a> (<a href="https://creativecommons.org/licenses/by/4.0/">CC BY 4.0</a>),
            <a href="https://github.com/bacinger/f1-circuits">bacinger</a> and <a href="https://www.openstreetmap.org/copyright">© OpenStreetMap contributors (ODbL)</a>
          </small>
          <label>Starting course<select name="preferredWorld">${virtualCourses.map((course) => option(course[0], courseLabel(course), rider.preferredWorld)).join("")}</select></label>
          <label class="check"><input type="checkbox" name="trafficEnabled" ${rider.trafficEnabled ? "checked" : ""}>Traffic mode</label>
          <label class="check"><input type="checkbox" name="hornMuted" ${rider.hornMuted ? "checked" : ""}>Mute traffic horns</label>
          <label class="check"><input type="checkbox" name="showGhost" ${rider.showGhost ? "checked" : ""}>Show lap ghost</label>
          <small>Replay your best saved solo lap in Free ride on your Mac.</small>
          ${speedControls(rider.speedSettings)}
          <button class="btn hot">Save profile</button>
        </div>
        <div class="guide"><h3>On your Mac</h3><p>Sign in under Multiplayer, then open Companion and choose <strong>Use website setup</strong>. You decide which rides to send back.</p>
          <a href="#garage">Customise your bike →</a>
        </div>
      </section>
    </form>`;
  const form = $("#rider");
  const input = (key) => form.elements.namedItem(key);
  function ratio() {
    const ftp = +input("ftp").value;
    const zones = $("#zones");
    zones.hidden = !input("ftp").checkValidity();
    if (!zones.hidden) {
      zones.innerHTML =
        "<small>Power zones · starting watts</small><div>" +
        [0, 55, 75, 90, 105, 120, 150]
          .map((threshold, i) => `<span>Z${i + 1}<b>${Math.ceil((ftp * threshold) / 100)}</b></span>`)
          .join("") +
        "</div>";
    }
    $("#ratio").textContent =
      input("ftp").value > 0 && input("weight").value > 0
        ? (input("ftp").value / input("weight").value).toFixed(2) + " W/kg at threshold"
        : "";
  }
  ratio();
  form.oninput = ratio;
  input("preferredWorld").onchange = (e) => {
    $(".world-image").src = worldPreview(e.target.value);
    $("#gp-attribution").hidden = !e.target.value.startsWith("gp");
  };
  bind(".hint, .estimate", (button) => {
    const panel = document.getElementById(button.getAttribute("aria-controls"));
    panel.hidden = !panel.hidden;
    button.setAttribute("aria-expanded", String(!panel.hidden));
  });
  bind("[data-guess],[data-wkg],#test-ftp", (button) => {
    const root = button.closest(".measurement");
    const control = $(".unit input", root);
    let value = Number(button.dataset.guess);
    if (button.dataset.wkg) {
      if (!input("weight").checkValidity()) return input("weight").reportValidity();
      value = Math.round(input("weight").value * button.dataset.wkg);
    } else if (button.id === "test-ftp") value = Math.round($("#test-power").value * 0.95);
    if (value < +control.min || value > +control.max) throw new Error("Choose a value within the supported range.");
    control.value = value;
    $(".guess", root).hidden = true;
    $(".estimate", root).setAttribute("aria-expanded", "false");
    control.focus();
    ratio();
  });
  // Editing only a name or FTP on a legacy profile must not silently
  // replace calibration or ghost preferences that are still on the Mac.
  let hasSpeed = !!rider.speedSettings;
  let hasGhost = rider.showGhost !== undefined;
  $("#speed").oninput = () => { hasSpeed = true; };
  input("showGhost").onchange = () => { hasGhost = true; };
  bind("#clear-speed", () => {
    hasSpeed = true;
    for (const [key] of measurements) input(key).value = "";
    form.dispatchEvent(new Event("input", { bubbles: true }));
  });
  form.addEventListener(
    "invalid",
    (event) => {
      if (event.target.closest("#speed")) $("#speed").open = true;
    },
    true
  );
  submit("#rider", async () => {
    const draft = values(form);
    for (const [key] of fields) draft[key] = Number(draft[key]);
    for (const key of ["trafficEnabled", "hornMuted", "showGhost"]) draft[key] = input(key).checked;
    draft.speedSettings = {};
    for (const [key] of [...conditions, ...measurements]) {
      if (draft[key]) draft.speedSettings[key] = input(key).type === "number" ? Number(draft[key]) : draft[key];
      delete draft[key];
    }
    if (!hasSpeed) delete draft.speedSettings;
    if (!hasGhost) delete draft.showGhost;
    await save("profile", draft);
    notice("Profile saved. Your setup is ready for the Mac.");
  });
}
