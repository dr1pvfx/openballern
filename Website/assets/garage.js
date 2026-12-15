import { $, all, bind, esc, notice, option, page, save, state, submit, title } from "./common.js";
import { stage, studio } from "./studio.js";
import { setup } from "./studio-model.js";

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
function level(field, value, subject) {
  if (field.section === "bike" && (!subject.build || subject.parts[field.key] === value)) return 1;
  return field.lockedUntilLevel?.[value] || 1;
}
function control(field, kit, subject) {
  const { key, label, kind, options } = field;
  const { catalog, k, parts } = subject;
  const value = kit[key] || "";
  const attr = `name="${key}" id="kit-${key}"`;
  const header = `<label for="kit-${key}">${esc(label)}</label>`;
  if (kind === "color") {
    const color = k[key] || catalog.samples[key];
    return `<div class="colour">${header}<div class="tools">
      <input type="color" ${attr} value="${color}">
      <input class="hex" aria-label="${esc(label)} hex" data-hex="${key}" maxlength="7"
        pattern="#?[a-fA-F0-9]{6}" placeholder="Auto" value="${value.toUpperCase()}">
      <button class="auto" type="button" data-auto="${key}">Reset</button></div></div>`;
  }
  if (kind === "text")
    return `<div>${header}<input ${attr} value="${esc(value)}" maxlength="${field.maxLength}" placeholder="${esc(parts[key] || "Default")}"></div>`;
  const names = key === "catalogueBike" ? catalog.builds : key === "bonusBike" ? catalog.bikes : [];
  const fallback = parts[key] ? "Stock · " + parts[key] : key === "windbreakDiameter" ? "Off" : "Default";
  const select = `<select ${attr}>${option("", fallback, value)}${options
    .map((v) => {
      const required = level(field, v, subject);
      const name = names.find((b) => b.id === v)?.name || (key === "windbreakDiameter" ? v + " cm" : v);
      return option(v, name + (required > 1 ? " · Level " + required : ""), value);
    })
    .join("")}
    ${kind === "logo" && value.startsWith("mask:") ? option(value, "Custom logo", value) : ""}</select>`;
  if (kind !== "logo") return `<div>${header}${select}</div>`;
  return `<div class="logo-editor" data-logo="${key}"><div>${header}${select}
    <label>Import artwork<input type="file" accept="image/png,image/jpeg,image/webp"></label>
    <small>Draw here or import a transparent or high-contrast logo. Only the 32 × 32 mask is saved.</small></div>
    <canvas width="32" height="32" aria-label="Draw ${esc(label)}"></canvas></div>`;
}

const overrides = {
  jersey: ["jerseyColor"],
  pattern: ["jerseyPattern"],
  helmet: ["helmetColor"],
  skin: ["skinColor"],
  build: ["physique"],
  socks: ["socksColor"],
  shorts: ["shortsColor"],
  frame: ["frameColor"],
  wheels: ["frontWheel", "rearWheel"]
};

export function garage() {
  const { catalog } = state;
  const saved = { ...catalog.defaults, ...state.data.garage };
  let kit = { ...saved },
    active = "bike",
    subject;
  const undo = [],
    redo = [];
  page.innerHTML =
    title("Garage", "Rotate your build, try a look and save your kit for the Mac.") +
    `<form id="garage-form" class="columns">
      <section class="stack bike-preview">
        ${stage}
        <div><div class="row"><h2 id="bike-name"></h2><span id="level"></span></div>
          <p id="description"></p><p id="parts"></p></div>
        <div class="tools edits"><button type="button" id="undo" class="chip">Undo</button>
          <button type="button" id="redo" class="chip">Redo</button>
          <button type="button" id="revert" class="chip">Revert</button>
          <button class="btn hot">Save garage</button></div>
      </section>
      <section class="panel stack">
        <div class="tools sections">${["bike", "jersey", "rider"]
          .map((tab) => `<button class="chip" type="button" data-section="${tab}">${tab}</button>`)
          .join("")}</div>
        <div class="tools"><strong>Looks</strong>${Object.keys(catalog.presets)
          .map((name) => `<button type="button" class="chip" data-look="${esc(name)}">${esc(name)}</button>`)
          .join("")}</div>
        <label id="custom">Custom frame<select id="frame">${catalog.bikes.map((b) => option(b.id, b.name, kit.clubBike)).join("")}</select></label>
        <div id="fields"></div>
        <small>The 3D preview simplifies some details. The Mac app renders the full design and checks your level before equipping it.</small>
        <div class="tools"><button type="button" class="chip" id="stock"></button>
          <button type="button" class="chip" id="factory">Factory defaults</button></div>
        <button class="btn">Save garage</button>
      </section>
    </form>`;
  const view = studio(state.data.profile);
  function preview() {
    subject = setup(catalog, kit);
    const { bike, build, k } = subject;
    $("#bike-name").textContent = build?.name || (kit.bonusBike ? bike.name : kit.frameName || bike.name);
    $("#description").textContent = build?.detail || bike.detail;
    $("#parts").textContent = [k.groupset, k.frontWheel, k.rearWheel].filter(Boolean).join(" / ");
    const required = Math.max(...catalog.fields.map((f) => level(f, kit[f.key], subject)));
    $("#level").textContent = "Level " + required;
    $("#undo").disabled = !undo.length;
    $("#redo").disabled = !redo.length;
    const dirty = Object.keys({ ...saved, ...kit }).some((key) => (kit[key] || "") !== (saved[key] || ""));
    $("#revert").disabled = !dirty;
    state.garageEdited(dirty);
    view.update(subject);
  }
  function checkpoint() {
    undo.push({ ...kit });
    if (undo.length > 80) undo.shift();
    redo.length = 0;
  }
  function edit(task) {
    checkpoint();
    task();
    preview();
    showFields();
  }
  function restore(from, to) {
    to.push(kit);
    kit = from.pop();
    preview();
    showFields();
  }
  function resetSection(section) {
    for (const f of catalog.fields) {
      if (f.section !== section || f.group === "Frames") continue;
      if (Object.hasOwn(catalog.defaults, f.key)) kit[f.key] = catalog.defaults[f.key];
      else delete kit[f.key];
    }
  }
  function changeFrame(key, value) {
    if (!confirm("Load stock components and paint? Your rider and jersey will stay the same.")) {
      showFields();
      return;
    }
    edit(() => {
      resetSection("bike");
      delete kit.bonusBike;
      delete kit.catalogueBike;
      if (value) kit[key] = value;
      kit.clubBike = setup(catalog, kit).bike.id;
    });
  }
  function showFields() {
    const open = all("#fields details[open]").map((e) => e.dataset.group);
    for (const button of all("[data-section]"))
      button.setAttribute("aria-pressed", button.dataset.section === active);
    $("#custom").hidden = active !== "bike";
    $("#frame").value = kit.clubBike;
    $("#stock").textContent = active === "bike" ? "Restore stock bike" : "Reset " + active;
    const fields = catalog.fields.filter((f) => f.section === active && f.key !== "clubBike");
    const order = (name) => (name === "Frame" ? -1 : Number(name === "Originals"));
    const groups = [...new Set(fields.map((f) => f.group))].sort((a, b) => order(a) - order(b));
    $("#fields").innerHTML = groups
      .map((group, i) => {
        const rows = fields.filter((f) => f.group === group);
        const notes = [...new Set(rows.map((f) => catalog.effects[f.key]).filter(Boolean))];
        const expanded = open.some((name) => groups.includes(name)) ? open.includes(group) : i === 0;
        return `<details data-group="${group}" ${expanded ? "open" : ""}><summary>${esc(group)}</summary>
        ${group === "Body" ? '<p><a href="#profile">Height, weight and speed settings →</a></p>' : ""}
        <div class="pair">${rows.map((f) => control(f, kit, subject)).join("")}</div>
        ${notes.length ? `<p><small>${notes.map(esc).join(" ")}</small></p>` : ""}</details>`;
      })
      .join("");
    for (const details of all("#fields details")) {
      $("summary", details).onclick = () => {
        if (!details.open) view.select(active, details.dataset.group);
      };
    }
    bind(
      "#fields [name]",
      (input) => {
        const { name, value } = input;
        if (["catalogueBike", "bonusBike"].includes(name)) return changeFrame(name, value);
        checkpoint();
        kit[name] = value;
        if (name === "pattern" && value === "1991 Cycling") {
          for (const f of catalog.fields) if (f.section === "jersey" && f.group !== "Originals") delete kit[f.key];
        }
        if (name === "jerseyPattern" && value && kit.pattern === "1991 Cycling") kit.pattern = "solid";
        for (const key of overrides[name] || []) delete kit[key];
        if (input.type === "color") input.nextElementSibling.value = value.toUpperCase();
        if (input.closest(".logo-editor")) drawMask($("canvas", input.closest(".logo-editor")), value);
        preview();
        if (overrides[name] || name === "jerseyPattern") showFields();
        if (name === "jerseyColor" && !kit.sleeveColor) $("#kit-sleeveColor").value = subject.k.sleeveColor;
      },
      "input"
    );
    bind(
      "[data-hex]",
      (input) => {
        if (!input.validity.valid) return;
        const key = input.dataset.hex;
        checkpoint();
        if (input.value) kit[key] = "#" + input.value.replace("#", "").toUpperCase();
        else delete kit[key];
        preview();
        $("#kit-" + key).value = subject.k[key] || catalog.samples[key];
        if (key === "jerseyColor" && !kit.sleeveColor) $("#kit-sleeveColor").value = subject.k.sleeveColor;
      },
      "input"
    );
    bind("[data-auto]", (button) =>
      edit(() => {
        delete kit[button.dataset.auto];
      })
    );
    for (const editor of all(".logo-editor")) {
      const key = editor.dataset.logo,
        canvas = $("canvas", editor),
        select = $("select", editor);
      const ctx = canvas.getContext("2d");
      function update(value) {
        kit[key] = value;
        preview();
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
        checkpoint();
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
            checkpoint();
            update(value);
            drawMask(canvas, value);
          }
        },
        "change",
        editor
      );
    }
  }
  bind("#frame", (select) => changeFrame("clubBike", select.value), "change");
  bind("#stock", () => edit(() => resetSection(active)));
  bind("#factory", () =>
    edit(() => {
      kit = { ...catalog.starter };
    })
  );
  bind("#revert", () =>
    edit(() => {
      kit = { ...saved };
    })
  );
  bind("#undo", () => restore(undo, redo));
  bind("#redo", () => restore(redo, undo));
  bind("[data-section]", (button) => {
    active = button.dataset.section;
    view.select(active);
    showFields();
  });
  bind("[data-look]", (button) =>
    edit(() => {
      Object.assign(kit, catalog.presets[button.dataset.look]);
      if (kit.pattern === "1991 Cycling") kit.pattern = "solid";
    })
  );
  submit("#garage-form", async () => {
    await save("garage", kit);
    notice("Garage saved. Equip your web kit on your Mac.");
  });
  preview();
  showFields();
  return view.dispose;
}
