import {
  $,
  all,
  api,
  bind,
  dateText,
  deletes,
  duration,
  esc,
  localInput,
  notice,
  option,
  page,
  same,
  save,
  seconds,
  state,
  submit,
  title,
  uuid
} from "./common.js";
import { courseLabel, virtualCourses } from "./worlds.js";

function courses() {
  return [...virtualCourses, ...state.data.routes.map((route) => ["gpx-" + route.id, route.name])];
}
export const courseOptions = (selected) =>
  courses()
    .map((course) => option(course[0], courseLabel(course), selected || state.data.profile?.preferredWorld || "azure"))
    .join("");
export const courseName = (key) => courses().find(([id]) => same(id, key))?.[1];
export const workoutName = (key) => state.data.workouts.find((w) => same(w.id, key))?.name;
const total = (blocks) => blocks.reduce((sum, b) => sum + b.seconds, 0);
const blank = (name = "Steady", seconds = 300, percent = 70) => ({
  id: uuid(),
  name,
  seconds,
  percent,
  absolute: false
});
function watts(block, ftp) {
  return Math.min(800, Math.max(30, Math.round(block.absolute ? block.percent : (block.percent * ftp) / 100)));
}
function chart(blocks) {
  const ftp = state.data.profile?.ftp || 220;
  const length = total(blocks);
  const ceiling = Math.max(ftp * 1.3, ...blocks.map((b) => watts(b, ftp))) * 1.15;
  let offset = 0;
  $("#power-chart").innerHTML =
    blocks
      .map((block) => {
        const power = watts(block, ftp);
        const x = (offset * 1000) / (length || 1),
          width = (block.seconds * 1000) / (length || 1);
        const height = (power * 140) / ceiling;
        offset += block.seconds;
        const colour = power > ftp ? "#ff6029" : power >= ftp * 0.8 ? "#ffbe5a" : "#62d8c6";
        return `<rect x="${x}" y="${140 - height}" width="${width}" height="${height}" stroke="#161819" fill="${colour}"><title>${esc(block.name)} · ${duration(block.seconds)} · ${power} W</title></rect>`;
      })
      .join("") +
    `<path d="M0 ${140 - (140 * ftp) / ceiling}h1000" stroke="white" opacity=".8" stroke-dasharray="6 6"/>`;
  const average = Math.round(blocks.reduce((sum, b) => sum + watts(b, ftp) * b.seconds, 0) / (length || 1));
  $("#work-summary").textContent = duration(length) + " · " + average + " W average";
  $("#baseline").textContent = "FTP " + ftp + " W" + (state.data.profile ? "" : " (preview value)");
}

// The builder presets have their own IDs. Use the same library as the ride
// clients so a bookmark always points to the original session.
async function rideLibrary() {
  if (!state.training) {
    const response = await fetch("/ride/rides.json");
    const catalog = response.ok && (await response.json()).training?.filter((w) => w.libraryID);
    if (!catalog?.length) throw new Error("The ride library is unavailable. Your saved workouts are unchanged.");
    state.training = catalog;
  }
  const ftp = state.data.profile?.ftp;
  const personal = state.data.workouts.map(({ name, blocks }, index) => ({ name, blocks, index, focus: "Custom" }));
  return [...personal, ...state.training].map(({ libraryID, name, focus, blocks, index }) => {
    const peak = Math.max(...blocks.map((b) => (b.absolute ? (b.percent * 100) / ftp : b.percent)));
    const intensity = !Number.isFinite(peak) ? "Set FTP" : peak > 95 ? "Hard" : peak > 75 ? "Medium" : "Easy";
    const length = total(blocks);
    const time = name.endsWith(" · " + length / 60 + " min") ? "" : " · " + duration(length);
    return { id: libraryID?.toLowerCase(), index, name, detail: focus + " · " + intensity + time };
  });
}

async function bookmarks(container) {
  const accountID = state.user.id;
  function savedIDs(result) {
    if (result.accountID !== accountID) throw new Error("Your account changed. Reload this page.");
    return new Set(result.ids);
  }
  let library, saved;
  try {
    const [result, rides] = await Promise.all([api("companion/bookmarks"), rideLibrary()]);
    saved = savedIDs(result);
    library = rides;
  } catch (error) {
    container.innerHTML = `<div class="row"><p>${esc(error.message)}</p><button class="chip">Try again</button></div>`;
    bind("button", () => bookmarks(container), "click", container);
    return;
  }

  container.innerHTML = `<label>Search the workout library<input type="search" placeholder="Name, focus or intensity"></label>
    <button class="chip" data-saved hidden></button>
    <div class="stack" aria-live="polite"></div>`;
  const search = $("input", container), list = $(".stack", container), back = $("[data-saved]", container);
  const normalize = (text) => text.toLowerCase().replaceAll("₂", "2").replace(/[\s-]/g, "");
  let limit = 4;
  function display() {
    const query = normalize(search.value);
    back.hidden = !query;
    const count = saved.size + state.data.workouts.length;
    back.textContent = "Show saved workouts · " + count;
    const matches = library.filter((w) => query ? normalize(w.name + w.detail).includes(query) : !w.id || saved.has(w.id));
    const unavailable = !query && count > matches.length;
    const cards = matches.slice(0, limit).map(({ id, name, detail, index }) => `
      <article class="item"><div><strong>${esc(name)}</strong><p>${esc(detail)}</p></div>
        ${id ? `<button class="chip" data-bookmark="${esc(id)}" aria-description="${esc(name)}">
          ${saved.has(id) ? "Remove from" : "Add to"} My Workouts</button>`
          : `<button class="chip" data-custom="${index}">View custom workout</button>`}
      </article>`);
    if (matches.length > limit) cards.push(`<button class="chip" data-more>Show more · ${limit} of ${matches.length}</button>`);
    if (unavailable) cards.push("<small>Some saved workouts aren’t available in this library.</small>");
    if (!cards.length) {
      const empty = "Search to save your first workout.";
      cards.push(`<small>${query ? "No matching workouts." : empty}</small>`);
    }
    list.innerHTML = cards.join("");
    bind("[data-more]", () => {
      limit += 10;
      display();
    }, "click", list);
    bind("[data-bookmark]", toggle, "click", list);
    bind("[data-custom]", button => {
      const edit = $(`[data-edit="${button.dataset.custom}"]`);
      edit.focus();
      edit.scrollIntoView({ block: "center" });
    }, "click", list);
  }
  async function toggle(button) {
    const id = button.dataset.bookmark;
    const change = saved.has(id) ? { remove: [id] } : { add: [id] };
    for (const control of all("button,input", container)) control.disabled = true;
    try {
      saved = savedIDs(await api("companion/bookmarks", { accountID, ...change }));
      if (!container.isConnected) return;
      display();
      notice(saved.has(id) ? "Added to My Workouts." : "Removed from My Workouts.");
    } finally {
      for (const control of all("button,input", container)) control.disabled = false;
    }
  }
  back.onclick = () => {
    search.value = "";
    limit = 4;
    display();
    search.focus();
  };
  search.oninput = (event) => {
    event.stopPropagation(); // Searching doesn't change the builder draft.
    limit = 4;
    display();
  };
  display();
}

export function workouts() {
  const library = state.data.workouts;
  const presets = state.catalog.workouts;
  page.innerHTML =
    title("Workouts") +
    `<section class="stack panel">
      <h2>My Workouts</h2>
      <small>Custom workouts appear automatically when you sign in. Choose <strong>Sync My Workouts</strong> on each device to sync library bookmarks too.</small>
      <div id="bookmarks" class="stack">Loading saved workouts…</div>
    </section>
    <form id="workout" class="stack panel shelf">
      <h2>Workout builder</h2>
      <small>Build power intervals in seconds. Use watts for a fixed target, or % FTP to scale with your profile.</small>
      <div class="pair">
        <label>Workout name<input id="work-name" maxlength="40" placeholder="Tuesday intervals" required></label>
        <label>Start from<select id="template"><option value="">Custom workout</option>${presets.map((w, i) => option(String(i), w.name)).join("")}</select></label>
      </div>
      <div class="chart"><div class="row"><strong id="work-summary"></strong><small id="baseline"></small></div>
        <svg id="power-chart" viewBox="0 0 1000 140" preserveAspectRatio="none" role="img" aria-label="Power targets over time. The dashed line marks FTP."></svg>
      </div>
      <div id="blocks"></div>
      <div class="row"><div class="tools"><button type="button" class="chip" id="add-block">+ Interval</button>
        <button type="button" class="chip" id="repeat">Repeat last two</button>
        <button class="chip" type="button" id="new-workout">New workout</button></div>
        <button class="btn hot" id="save-workout">Save workout</button></div>
    </form>
    <div class="stack shelf"><div class="row"><h2>Custom workouts</h2><a href="#plans">Training plans →</a></div>
      ${
        library
          .map(
            (workout, i) => `<article class="item"><div><strong>${esc(workout.name)}</strong>
        <p>${duration(total(workout.blocks))} · ${workout.blocks.length} intervals</p></div>
        <div class="tools"><button class="chip" data-edit="${i}">Edit</button><button class="chip" data-copy="${i}">Copy</button>
        <button class="danger" data-delete="${workout.id}">Delete</button></div></article>`
          )
          .join("") || '<p class="empty">Save your first workout to add it to a plan or ride it on your Mac.</p>'
      }
    </div>`;
  bookmarks($("#bookmarks"));
  let id, blocks;
  const name = $("#work-name"),
    editor = $("#blocks");
  function rows() {
    editor.innerHTML = blocks
      .map(
        (b, i) => `<div class="block" data-index="${i}">
      <label>Interval ${i + 1}<input name="name" required maxlength="28" value="${esc(b.name)}"></label>
      <label>Seconds<input name="seconds" type="number" inputmode="numeric" min="5" max="10800" value="${b.seconds}" required></label>
      <label>Target<input name="percent" type="number" inputmode="numeric" min="${b.absolute ? 30 : 20}" max="${b.absolute ? 800 : 250}" value="${b.percent}" required></label>
      <label>Unit<select name="absolute">${option("ftp", "% FTP", b.absolute ? "" : "ftp")}${option("watts", "Watts", b.absolute ? "watts" : "")}</select></label>
      <div class="tools"><button type="button" class="chip" data-move="-1" aria-label="Move interval ${i + 1} up" ${i === 0 ? "disabled" : ""}>↑</button>
        <button type="button" class="chip" data-move="1" aria-label="Move interval ${i + 1} down" ${i === blocks.length - 1 ? "disabled" : ""}>↓</button>
        <button type="button" class="chip" data-move="copy" aria-label="Duplicate interval ${i + 1}">Copy</button>
        <button type="button" class="danger" data-move="remove" aria-label="Remove interval ${i + 1}" ${blocks.length === 1 ? "disabled" : ""}>×</button></div>
      </div>`
      )
      .join("");
    bind("[data-move]", (button) => {
      const i = +button.closest(".block").dataset.index;
      const move = button.dataset.move;
      if (move === "remove") blocks.splice(i, 1);
      else if (move === "copy") {
        limit(1);
        blocks.splice(i + 1, 0, { ...blocks[i], id: uuid() });
      } else [blocks[i], blocks[i + +move]] = [blocks[i + +move], blocks[i]];
      rows();
    });
    $("#repeat").disabled = blocks.length < 2;
    chart(blocks);
  }
  editor.oninput = ({ target }) => {
    const row = target.closest(".block");
    const b = blocks[+row.dataset.index];
    if (target.name === "absolute") {
      const field = $("input[name=percent]", row);
      const ftp = state.data.profile?.ftp || 220;
      const absolute = target.value === "watts";
      b.percent = absolute ? watts(b, ftp) : Math.max(20, Math.min(250, Math.round((b.percent * 100) / ftp)));
      b.absolute = absolute;
      field.min = absolute ? 30 : 20;
      field.max = absolute ? 800 : 250;
      field.value = b.percent;
    } else
      b[target.name] =
        target.name === "name" ? target.value : Math.max(0, Math.min(+target.max, Number(target.value) || 0));
    chart(blocks);
  };
  function limit(add) {
    if (blocks.length + add > 100) throw new Error("You can use up to 100 intervals.");
  }
  function edit(workout, copy = false) {
    id = copy || !workout ? uuid() : workout.id;
    name.value = workout?.name || "";
    blocks = workout
      ? workout.blocks.map((b) => ({ ...b, id: copy ? uuid() : b.id }))
      : [blank("Warm up", 300, 55), blank("Tempo", 600, 85), blank("Cool down", 180, 50)];
    $("#save-workout").textContent = copy || !workout ? "Save workout" : "Update workout";
    rows();
  }
  bind("#template", (select) => edit(presets[select.value], true), "change");
  bind("#add-block", () => {
    limit(1);
    blocks.push(blank());
    rows();
  });
  bind("#repeat", () => {
    limit(2);
    blocks.push(...blocks.slice(-2).map((b) => ({ ...b, id: uuid() })));
    rows();
  });
  bind("#new-workout", () => {
    $("#template").value = "";
    edit();
    name.focus();
  });
  bind("[data-edit],[data-copy]", (button) => {
    $("#template").value = "";
    edit(library[button.dataset.edit ?? button.dataset.copy], button.hasAttribute("data-copy"));
    name.focus();
    $("#workout").scrollIntoView();
  });
  submit("#workout", async () => {
    await save("workouts", { name: name.value.trim(), id, blocks });
    notice("Workout saved. You can now add it to a plan.");
  });
  deletes("workouts");
  edit();
}

export function plans() {
  const { plans, workouts } = state.data;
  page.innerHTML = title(
    "Training plans",
    "Schedule saved workouts on any world or GPX route. Times are local to this device. These sessions are private."
  );
  if (!workouts.length) {
    page.insertAdjacentHTML(
      "beforeend",
      '<div class="empty"><h3>Start with a workout</h3><p>Choose a preset or build your own intervals, then come back to plan the week.</p><a href="#workouts">Build a workout →</a></div>'
    );
    return;
  }
  page.insertAdjacentHTML(
    "beforeend",
    `<form id="plan" class="stack panel">
    <label>Plan name<input id="plan-name" required maxlength="60" placeholder="Winter base"></label>
    <div id="sessions"></div>
    <div class="row"><div class="tools"><button type="button" class="chip" id="more-session">+ Session</button>
      <button type="button" class="chip" id="next-week">Repeat next week</button>
      <button type="button" class="chip" id="new-plan">New plan</button></div>
      <button class="btn hot" id="save-plan">Save plan</button></div>
    </form><div class="stack shelf"><h2>Saved plans</h2>
      ${
        plans
          .map(
            (p, i) => `<div class="panel stack"><div class="row"><h3>${esc(p.name)}</h3><div class="tools">
        <button data-plan="${i}" class="chip">Edit</button><button data-delete="${p.id}" class="danger">Delete</button></div></div>
        ${p.sessions.map((s) => `<div class="row"><strong>${esc(workoutName(s.workoutID))} · ${esc(courseName(s.world))}</strong><time>${dateText(s.startsAt)}</time></div>`).join("")}</div>`
          )
          .join("") || '<p class="empty">Plans you save here are available under Companion → Plans on the Mac.</p>'
      }</div>`
  );
  let id;
  const list = $("#sessions"),
    name = $("#plan-name");
  function append(session = {}) {
    if (list.childElementCount >= 100) throw new Error("A plan supports up to 100 sessions.");
    const row = document.createElement("div");
    row.className = "session";
    row.innerHTML = `<label>Start<input type="datetime-local" value="${localInput(session.startsAt)}" required></label>
      <label>Workout<select name="workout">${workouts.map((w) => option(w.id, w.name, session.workoutID)).join("")}</select></label>
      <label>Route<select name="world">${courseOptions(session.world)}</select></label>
      <button type="button" class="danger" aria-label="Remove session">×</button>`;
    $("button", row).onclick = () => {
      if (list.childElementCount > 1) row.remove();
      else notice("Keep at least one session.", true);
    };
    list.append(row);
  }
  function edit(plan) {
    id = plan?.id || uuid();
    name.value = plan?.name || "";
    list.replaceChildren();
    (plan?.sessions || [{}]).forEach(append);
    $("#save-plan").textContent = plan ? "Update plan" : "Save plan";
  }
  function readRows() {
    return all(".session", list).map((row) => ({
      startsAt: seconds($("input", row).value),
      workoutID: $("[name=workout]", row).value,
      world: $("[name=world]", row).value
    }));
  }
  function advance(s, days) {
    const d = new Date(s.startsAt * 1000);
    if (!Number.isFinite(d.getTime())) throw new Error("Choose a start time first.");
    d.setDate(d.getDate() + days);
    return { ...s, startsAt: d.getTime() / 1000 };
  }
  bind("#more-session", () => append(advance(readRows().at(-1), 1)));
  bind("#next-week", () => {
    const sessions = readRows().sort((a, b) => a.startsAt - b.startsAt);
    const start = advance(sessions.at(-1), -7).startsAt;
    const repeat = sessions.filter((s) => s.startsAt > start).map((s) => advance(s, 7));
    if (repeat.length + sessions.length > 100) throw new Error("A plan supports up to 100 sessions.");
    repeat.forEach(append);
  });
  bind("#new-plan", () => {
    edit();
    name.focus();
  });
  bind("[data-plan]", (button) => {
    edit(plans[button.dataset.plan]);
    name.focus();
  });
  submit("#plan", async () => {
    await save("plans", {
      id,
      name: name.value.trim(),
      sessions: readRows().sort((a, b) => a.startsAt - b.startsAt)
    });
    notice("Plan saved to your calendar.");
  });
  deletes("plans");
  edit();
}
