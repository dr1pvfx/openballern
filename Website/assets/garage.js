import { $, all, bind, esc, notice, option, page, save, state, submit, title } from "./common.js";
import { paint } from "./paint.js";

// Same bit order as KitDecal. Only a binary mask is sent to the server.
function drawMask(canvas, value) {
  const ctx = canvas.getContext("2d");
  const encoded = state.catalog.logos[value] || value;
  const bytes = encoded?.startsWith("mask:") ? atob(encoded.slice(5)) : "";
  ctx.clearRect(0, 0, 32, 32);
  ctx.fillStyle = "#141516";
  for (let i = 0; i < 1024; i++) {
    if (bytes.charCodeAt(i >> 3) & (128 >> (i % 8))) ctx.fillRect(i % 32, i >> 5, 1, 1);
  }
}
function packMask(ctx) {
  const rgba = ctx.getImageData(0, 0, 32, 32).data;
  const bits = new Uint8Array(128);
  for (let i = 0; i < 1024; i++) if (rgba[i * 4 + 3] >= 100) bits[i >> 3] |= 128 >> (i % 8);
  return bits.some(Boolean) ? "mask:" + btoa(String.fromCharCode(...bits)) : "";
}
async function imageMask(file) {
  if (file.size > 16 * 1024 * 1024 || !/^image\/(png|jpeg|webp)$/.test(file.type)) {
    throw new Error("Choose a PNG, JPEG or WebP under 16 MiB.");
  }
  const image = await createImageBitmap(file);
  const square = document.createElement("canvas");
  square.width = square.height = 32;
  const ctx = square.getContext("2d");
  const scale = 32 / Math.max(image.width, image.height);
  const w = Math.round(image.width * scale),
    h = Math.round(image.height * scale);
  ctx.drawImage(image, Math.floor((32 - w) / 2), Math.floor((32 - h) / 2), w, h);
  image.close();
  const data = ctx.getImageData(0, 0, 32, 32),
    pixels = data.data;
  // Preserve transparent artwork. For opaque images pick dark foreground ink.
  const transparent = pixels.some(
    (channel, i) =>
      i % 4 === 3 &&
      channel < 40 &&
      (i / 4) % 32 >= Math.ceil((32 - w) / 2) &&
      (i / 4) % 32 < 32 - Math.ceil((32 - w) / 2) &&
      Math.floor(i / 128) >= Math.ceil((32 - h) / 2) &&
      Math.floor(i / 128) < 32 - Math.ceil((32 - h) / 2)
  );
  if (!transparent) {
    for (let i = 0; i < pixels.length; i += 4)
      if (pixels[i] + pixels[i + 1] + pixels[i + 2] > 420) pixels[i + 3] = 0;
    ctx.putImageData(data, 0, 0);
  }
  const value = packMask(ctx);
  if (!value) throw new Error("No ink detected. Try a darker logo on white or a transparent background.");
  return value;
}
function swatch(key, kit) {
  if (key === "frameColor")
    return state.catalog.bikes.find((b) => b.id === kit.clubBike)?.paint || state.catalog.samples.frameColor;
  return state.catalog.samples[key];
}
function control(field, kit) {
  const { key, label, kind, options, lockedUntilLevel: levels } = field;
  const value = kit[key] || "";
  const attr = `name="${key}" id="kit-${key}"`;
  const header = `<label for="kit-${key}">${esc(label)}</label>`;
  if (kind === "color")
    return `<div class="colour">${header}<div class="tools">
    <input type="color" ${attr} value="${value || swatch(key, kit)}"><output>${value || "Auto"}</output>
    <button class="auto" type="button" data-auto="${key}">Reset</button></div></div>`;
  if (kind === "text")
    return `<div>${header}<input ${attr} value="${esc(value)}" maxlength="${field.maxLength}" placeholder="Default"></div>`;
  const select = `<select ${attr}>${option("", "Default", value)}${options.map((v) => option(v, v + (levels?.[v] ? " · Level " + levels[v] : ""), value)).join("")}
    ${kind === "logo" && value.startsWith("mask:") ? option(value, "Custom logo", value) : ""}</select>`;
  if (kind !== "logo") return `<div>${header}${select}</div>`;
  return `<div class="logo-editor" data-logo="${key}"><div>${header}${select}
    <label>Import artwork<input type="file" accept="image/png,image/jpeg,image/webp"></label>
    <small>Draw here or import a transparent or high-contrast logo. Only the 32 × 32 mask is saved.</small></div>
    <canvas width="32" height="32" aria-label="Draw ${esc(label)}"></canvas></div>`;
}

export function garage() {
  const { catalog } = state;
  const kit = { ...catalog.defaults, ...state.data.garage };
  let active = "bike";
  page.innerHTML =
    title("Garage", "Pick a club frame, then tune the parts, rider and kit. Save your changes together.") +
    `<form id="garage-form" class="columns">
      <section class="stack bike-preview">
        <canvas id="paint" width="960" height="560" aria-label="Frame and paint preview"></canvas>
        <div><h2 id="bike-name"></h2><p>Club frame paint preview · See catalogue and bonus bikes in the Mac app.</p></div>
        <label>Club frame<select id="frame">${catalog.bikes.map((b) => option(b.id, b.name, kit.clubBike)).join("")}</select></label>
        <div class="tools"><strong>Looks</strong>${Object.keys(catalog.presets)
          .map((name) => `<button type="button" class="chip" data-look="${esc(name)}">${esc(name)}</button>`)
          .join("")}</div>
        <div id="parts"></div>
        <div class="tools"><button class="btn hot">Save garage</button><button type="button" class="chip" id="stock">Restore stock bike</button></div>
      </section>
      <section class="panel stack">
        <div class="tools">${["bike", "jersey", "rider"].map((tab) => `<button class="chip" type="button" data-section="${tab}">${tab}</button>`).join("")}</div>
        <div id="fields"></div><small>The game checks your level before equipping a catalogue bike or locked gear.</small>
        <button class="btn">Save garage</button>
      </section>
    </form>`;
  function preview() {
    const bike = catalog.bikes.find((b) => b.id === kit.clubBike) || catalog.bikes[0];
    $("#bike-name").textContent = bike.name;
    $("#parts").textContent = [kit.groupset, kit.frontWheel, kit.rearWheel].filter(Boolean).join("  /  ");
    paint($("#paint"), bike, kit.frameColor || undefined).catch(() => notice("Frame preview unavailable.", true));
  }
  function showFields() {
    for (const button of all("[data-section]"))
      button.setAttribute("aria-pressed", button.dataset.section === active);
    const fields = catalog.fields.filter((f) => f.section === active && f.key !== "clubBike");
    const order = (name) => name === "Frame" ? -1 : Number(name === "Originals");
    const groups = [...new Set(fields.map((f) => f.group))].sort((a, b) => order(a) - order(b));
    $("#fields").innerHTML = groups
      .map(
        (group, i) => `<details ${i === 0 ? "open" : ""}><summary>${esc(group)}</summary>
      <div class="pair">${fields
        .filter((f) => f.group === group)
        .map((f) => control(f, kit))
        .join("")}</div></details>`
      )
      .join("");
    bind(
      "#fields [name]",
      (input) => {
        kit[input.name] = input.value;
        if (input.value && ["catalogueBike", "bonusBike"].includes(input.name)) {
          const other = input.name === "catalogueBike" ? "bonusBike" : "catalogueBike";
          delete kit[other];
          $("#kit-" + other).value = "";
        }
        if (input.type === "color") input.nextElementSibling.textContent = input.value.toUpperCase();
        if (input.closest(".logo-editor")) drawMask($("canvas", input.closest(".logo-editor")), input.value);
        if (["frameColor", "frontWheel", "rearWheel", "groupset"].includes(input.name)) preview();
      },
      "input"
    );
    bind("[data-auto]", (button) => {
      const key = button.dataset.auto;
      const input = $("#kit-" + key);
      delete kit[key];
      input.value = swatch(key, kit);
      input.nextElementSibling.textContent = "Auto";
      if (key === "frameColor") preview();
    });
    for (const editor of all(".logo-editor")) {
      const key = editor.dataset.logo,
        canvas = $("canvas", editor),
        select = $("select", editor);
      const ctx = canvas.getContext("2d");
      function update(value) {
        kit[key] = value;
        if (select.lastElementChild.value.startsWith("mask:")) select.lastElementChild.remove();
        if (value) select.add(new Option("Custom logo", value));
        select.value = value;
      }
      drawMask(canvas, kit[key]);
      let erase;
      function dot(e) {
        const rect = canvas.getBoundingClientRect();
        const x = Math.floor(((e.clientX - rect.left) * 32) / rect.width),
          y = Math.floor(((e.clientY - rect.top) * 32) / rect.height);
        if (e.type === "pointerdown") erase = ctx.getImageData(x, y, 1, 1).data[3] > 0;
        if (erase) ctx.clearRect(x, y, 1, 1);
        else ctx.fillRect(x, y, 1, 1);
        update(packMask(ctx));
      }
      canvas.onpointerdown = (e) => {
        canvas.setPointerCapture(e.pointerId);
        dot(e);
      };
      canvas.onpointermove = (e) => {
        if (canvas.hasPointerCapture(e.pointerId)) dot(e);
      };
      bind(
        "input[type=file]",
        async (input) => {
          if (!input.files[0]) return;
          const value = await imageMask(input.files[0]);
          if (editor.isConnected) {
            update(value);
            drawMask(canvas, value);
          }
        },
        "change",
        editor
      );
    }
  }
  function stock(id) {
    for (const { key, section } of catalog.fields) if (section === "bike") delete kit[key];
    Object.assign(kit, { clubBike: id, frame: "", bike: "road", wheels: "" });
    showFields();
    preview();
  }
  bind(
    "#frame",
    (select) => {
      if (confirm("Load this frame’s stock components and paint? Your rider and jersey will stay the same."))
        stock(select.value);
      else select.value = kit.clubBike;
    },
    "change"
  );
  bind("#stock", () => {
    if (confirm("Clear this bike’s custom parts and paint?")) stock(kit.clubBike);
  });
  bind("[data-section]", (button) => {
    active = button.dataset.section;
    showFields();
  });
  bind("[data-look]", (button) => {
    Object.assign(kit, catalog.presets[button.dataset.look]);
    showFields();
    preview();
  });
  submit("#garage-form", async () => {
    await save("garage", kit);
    notice("Garage saved. Equip your web kit on your Mac.");
  });
  showFields();
  preview();
}
