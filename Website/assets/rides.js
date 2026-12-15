import {
  $,
  api,
  bind,
  dateText,
  deletes,
  download,
  duration,
  esc,
  localInput,
  notice,
  page,
  save,
  seconds,
  state,
  submit,
  title,
  values
} from "./common.js";
import { courseName, courseOptions, workoutName } from "./training.js";

const distance = (m) => (m / 1000).toFixed(2) + " km";
const remove = (id) => `<button class="danger" data-delete="${id}">Delete</button>`;
const empty = (text) => `<p class="empty">${text}</p>`;

// Plot the saved geometry locally so a preview won't disclose coordinates to
// a tile server. The server has already discarded metadata and other segments.
function trace(canvas, gpx) {
  const xml = new DOMParser().parseFromString(gpx, "application/xml");
  const points = Array.from(xml.querySelectorAll("trkpt, rtept"), (p) => [
    +p.getAttribute("lon"),
    +p.getAttribute("lat")
  ]);
  if (points.length < 2) throw new Error("No track points in this route.");
  const xScale = Math.cos((points[0][1] * Math.PI) / 180);
  let minX = Infinity,
    minY = Infinity,
    maxX = -Infinity,
    maxY = -Infinity;
  // Keep the outline continuous across the antimeridian.
  let previous = points[0][0];
  for (const point of points) {
    previous = point[0] + 360 * Math.round((previous - point[0]) / 360);
    point[0] = previous * xScale;
    minX = Math.min(minX, point[0]);
    maxX = Math.max(maxX, point[0]);
    minY = Math.min(minY, point[1]);
    maxY = Math.max(maxY, point[1]);
  }
  const ctx = canvas.getContext("2d");
  const scale = Math.min((canvas.width - 70) / (maxX - minX), (canvas.height - 70) / (maxY - minY));
  const xy = ([x, y]) => [
    canvas.width / 2 + (x - (minX + maxX) / 2) * scale,
    canvas.height / 2 - (y - (minY + maxY) / 2) * scale
  ];
  ctx.beginPath();
  for (const point of points) ctx.lineTo(...xy(point));
  ctx.strokeStyle = "#ff5c27";
  ctx.lineWidth = 7;
  ctx.lineJoin = "round";
  ctx.stroke();
  ctx.beginPath();
  ctx.arc(...xy(points[0]), 11, 0, Math.PI * 2);
  ctx.fillStyle = "white";
  ctx.fill();
}
export function routes() {
  const library = state.data.routes;
  const mapping = state.data.atlasEnabled;
  page.innerHTML =
    title(
      "GPX routes",
      "Import a track for your own rides and training plans. On your Mac, open Companion → Routes to ride it."
    ) +
    `<form class="stack panel" id="route">
      <div class="pair"><label>GPX file<input type="file" id="track" accept=".gpx,application/gpx+xml" required></label>
        <label>Route name<input name="name" maxlength="80" required placeholder="Sunday loop"></label></div>
      <small>Up to 8 MiB, 20 m to 500 km. The server keeps the longest continuous route and elevations. It removes timestamps and device metadata.</small>
      ${mapping ? `<label class="check"><input type="checkbox" name="map" checked>Request scenery for this route</label>
      <small>Mapped squares appear on the <a href="/atlas">public Atlas</a> and can reveal where you ride, even after deletion. Your file and identity stay private. Uncheck for a private import.</small>` : ""}
      <button class="btn hot">Import GPX</button>
    </form>
    <div class="stack shelf"><h2>My routes</h2>
      ${
        library
          .map(
            (
              r,
              i
            ) => `<article class="item"><div><strong>${esc(r.name)}</strong><p>${distance(r.distance)} · ${r.ascent} m ascent</p>
          ${mapping && r.atlas ? `<small data-progress="${i}">Mapping requested</small>` : ""}</div>
        <div class="tools">${!mapping || r.atlas ? "" : `<button class="chip" data-map="${i}">Map route</button>`}
          <button class="chip" data-trace="${i}">View route</button>
          <a class="chip" href="#calendar" data-schedule="${r.id}">Plan ride</a>
          <button class="chip" data-gpx="${i}">Export GPX</button>${remove(r.id)}</div>
          <canvas class="trace" width="1000" height="420" aria-label="Route outline from above. White dot marks the start." hidden></canvas></article>`
          )
          .join("") ||
        empty('Your GPX library is empty. You can also <a href="#calendar">plan a ride in a game world</a>.')
      }
    </div>`;
  const name = $("#route [name=name]");
  bind(
    "#track",
    (input) => {
      const file = input.files[0];
      if (file) name.value = file.name.replace(/\.gpx$/i, "").slice(0, 80);
    },
    "change"
  );
  submit("#route", async () => {
    const file = $("#track").files[0];
    if (file.size > 8 * 1024 * 1024) throw new Error("Choose a GPX file up to 8 MiB.");
    await save("routes", { gpx: await file.text(), name: name.value.trim(), map: $("#route [name=map]")?.checked });
    notice("Route imported.");
  });
  bind("[data-map]", async (button) => {
    if (!confirm("Request mapping? Public Atlas squares can reveal where you ride and remain after deletion.")) return;
    await api("companion/routes/" + library[button.dataset.map].id + "/map", {});
    await state.refresh();
    notice("Mapping requested.");
  });
  const progress = document.querySelectorAll("[data-progress]");
  if (progress.length) {
    const update = async () => {
      if (!progress[0].isConnected) return;
      if (!document.hidden) {
        try {
          const covered = new Set((await api("atlas-coverage")).map(([x, y]) => x * 16384 + y));
          for (const el of progress) {
            const keys = library[el.dataset.progress].atlas.split(".");
            const count = keys.filter((id) => covered.has(Number(id))).length;
            el.textContent = `Atlas · ${count} / ${keys.length} tiles mapped`;
          }
        } catch {
          for (const el of progress) el.textContent = "Mapping requested · Progress unavailable";
        }
      }
      if (progress[0].isConnected) setTimeout(update, 60000);
    };
    update();
  }
  bind("[data-schedule]", (button) => {
    state.nextWorld = "gpx-" + button.dataset.schedule;
    location.hash = "calendar";
  });
  bind("[data-trace],[data-gpx]", async (button) => {
    const route = library[button.dataset.trace ?? button.dataset.gpx];
    const canvas = $(".trace", button.closest(".item"));
    if (button.hasAttribute("data-trace") && !canvas.hidden) {
      canvas.hidden = true;
      button.textContent = "View route";
      return;
    }
    const { gpx } = await api("companion/routes/" + route.id);
    if (button.hasAttribute("data-gpx")) return download(gpx, route.name + ".gpx", "application/gpx+xml");
    if (!canvas.dataset.loaded) trace(canvas, gpx);
    canvas.dataset.loaded = "true";
    canvas.hidden = false;
    button.textContent = "Hide route";
  });
  deletes("routes");
}
function scheduleItem(ride) {
  const host = ride.rsvp === "host";
  return `<article class="item"><div>
    <small>${dateText(ride.startsAt)} · ${ride.live ? "Live now" : host ? "Hosting" : "@" + esc(ride.host) + " · " + ride.rsvp}</small>
    <strong>${esc(ride.title)}</strong><p>${esc(courseName(ride.world) || ride.routeName || "Imported route")}${ride.band ? " · Stay together" : ""}</p>
    <p>${ride.guests.map((g) => "@" + esc(g.username) + " · " + esc(g.rsvp)).join(", ")}</p></div>
    <div class="tools" data-ride="${ride.id}">${
      host
        ? '<button data-rsvp="cancel" class="danger">Cancel ride</button>'
        : '<button data-rsvp="going" class="chip">Going</button><button data-rsvp="declined" class="chip">Decline</button>'
    }</div>
    </article>`;
}
export function calendar() {
  const upcoming = state.social.rides.map((r) => ({ time: r.startsAt, view: scheduleItem(r) }));
  for (const plan of state.data.plans) {
    for (const session of plan.sessions) {
      upcoming.push({
        time: session.startsAt,
        view: `<article class="item"><div><small>${dateText(session.startsAt)} · ${esc(plan.name)}</small>
        <strong>${esc(workoutName(session.workoutID))}</strong><p>${esc(courseName(session.world))} · Private workout</p></div>
        <a class="chip" href="#plans">Training plans</a></article>`
      });
    }
  }
  const contacts = state.social.friends.filter((f) => f.status === "friend");
  const today = new Date();
  today.setHours(0, 0, 0, 0);
  const recent = upcoming
    .filter((a) => a.time * 1000 >= today.getTime() || a.time * 1000 > Date.now() - 12 * 3600 * 1000)
    .sort((a, b) => a.time - b.time);
  page.innerHTML =
    title(
      "Ride calendar",
      "Pick a route and local start time. Ride solo or invite friends to a private room. Open Friends on your Mac to join."
    ) +
    `<form class="stack panel" id="schedule">
      <label>Ride title<input name="title" maxlength="60" required placeholder="After-work spin"></label>
      <div class="pair"><label>Start time<input type="datetime-local" name="start" value="${localInput()}" required></label>
        <label>Route<select name="world">${courseOptions(state.nextWorld)}</select></label></div>
      <div><h3>Invite friends</h3>${
        contacts.length
          ? `<div class="tools">${contacts.map((f) => `<label class="check"><input type="checkbox" name="invite" value="${esc(f.username)}">@${esc(f.username)}</label>`).join("")}</div>`
          : '<small><a href="#friends">Add a friend</a> or leave the guest list empty for a solo ride.</small>'
      }</div>
      <label class="check"><input type="checkbox" name="band">Stay together on climbs</label>
      <small>For a GPX ride, guests see the route name and need the same track. Send them the file separately.</small>
      <button class="btn hot">Plan ride</button>
    </form><div class="stack shelf"><h2>Today &amp; upcoming</h2>
      ${recent.map((a) => a.view).join("") || empty('No rides scheduled. You can also <a href="#plans">create a training plan</a>.')}</div>`;
  delete state.nextWorld;
  submit("#schedule", async (form) => {
    const v = values(form);
    const invitees = new FormData(form).getAll("invite");
    await api("schedule", {
      action: "create",
      title: v.title.trim(),
      world: v.world,
      startsAt: seconds(v.start),
      routeName: v.world.startsWith("gpx-") ? courseName(v.world) : "",
      band: !!v.band,
      invitees
    });
    await state.refresh();
    notice("Ride added to your calendar.");
  });
  bind("[data-rsvp]", async (button) => {
    const id = button.parentElement.dataset.ride,
      rsvp = button.dataset.rsvp;
    if (rsvp === "cancel" && !confirm("Cancel this ride for everyone?")) return;
    await api("schedule", rsvp === "cancel" ? { id, action: "cancel" } : { id, action: "rsvp", rsvp });
    await state.refresh();
    notice("Calendar updated.");
  });
}
export function friends() {
  const action = (key, text) =>
    `<button class="${key === "remove" ? "danger" : "chip"}" data-friend="${key}">${text}</button>`;
  const status = { friend: "Friends", incoming: "Wants to ride with you", outgoing: "Request sent" };
  page.innerHTML =
    title(
      "Friends",
      "Share your username so other riders can find you. Confirmed friends can invite each other to rides."
    ) +
    `<form class="panel stack" id="friend">
      <label>Friend’s username<input name="username" minlength="3" maxlength="24" pattern="[a-zA-Z0-9_]{3,24}" required autocapitalize="off" placeholder="rider_42"></label>
      <button class="btn hot">Send request</button>
    </form><div class="stack shelf"><div class="row"><h2>@${esc(state.social.username)}</h2><a href="#calendar">Plan a ride →</a></div>
      ${
        state.social.friends
          .map(
            (f) => `<article class="item">
        <div><strong>${esc(f.name)} · @${esc(f.username)}</strong><p>${status[f.status]}${f.live ? " · Riding now" : ""}</p></div>
        <div class="tools" data-user="${esc(f.username)}">${
          f.status === "incoming"
            ? action("accept", "Accept") + action("decline", "Decline")
            : action("remove", f.status === "outgoing" ? "Cancel request" : "Remove")
        }</div></article>`
          )
          .join("") || empty("New requests will appear here.")
      }</div>`;
  async function change(action, username) {
    if (action === "remove" && !confirm("Remove this connection and any invitations between you?")) return;
    await api("friends", { username, action });
    await state.refresh();
    notice(action === "request" ? "Request sent." : "Friends updated.");
  }
  submit("#friend", (form) => change("request", values(form).username));
  bind("[data-friend]", (button) => change(button.dataset.friend, button.parentElement.dataset.user));
}
function summaryCSV(rides) {
  const keys = [
    "date",
    "title",
    "courseName",
    "mode",
    "input",
    "duration",
    "distance",
    "ascent",
    "average",
    "peak",
    "kilojoules",
    "trafficReports"
  ];
  function cell(value) {
    if (typeof value === "number") return value;
    const safe = String(value ?? "").replace(/^\s*[=+@-]/, (match) => "'" + match);
    return '"' + safe.replaceAll('"', '""') + '"';
  }
  const rows = rides.map((r) =>
    keys.map((k) => cell(k === "date" ? new Date(r.date * 1000).toISOString() : r[k])).join(",")
  );
  return [
    "date_utc,title,course,mode,input,time_s,distance_m,ascent_m,average_W,peak_W,work_kJ,traffic_reports",
    ...rows
  ].join("\r\n");
}
export function historyView() {
  const rides = [...state.data.rides].sort((a, b) => b.date - a.date);
  const sum = (key) => rides.reduce((n, r) => n + r[key], 0);
  page.innerHTML =
    title(
      "Ride history",
      "Send finished rides from Companion → Rides on your Mac. Include the files to download your original FIT and CSV here."
    ) +
    (rides.length
      ? `<div class="row panel">
      <div><small>${rides.length} ride${rides.length === 1 ? "" : "s"}</small><h2>${distance(sum("distance"))} · ${Math.round(sum("ascent"))} m up · ${duration(sum("duration"))}</h2></div>
      <button class="btn small" id="export-all">Export summaries</button></div>
    <div class="stack shelf">${rides
      .map(
        (r, i) => `<article class="item">
      <div><small>${dateText(r.date)} · ${esc(r.input)} ${esc(r.mode)}</small><strong>${esc(r.title)}</strong>
        <p>${esc(r.courseName)} · ${duration(r.duration)} · ${distance(r.distance)} · ${Math.round(r.ascent)} m up</p>
        <p>${r.average} W average · ${r.peak} W peak · ${r.kilojoules} kJ · ${r.trafficReports} reports</p></div>
      <div class="tools" data-index="${i}">
        ${r.hasFit ? '<button class="chip" data-file="fit">FIT</button>' : ""}
        ${r.hasCsv ? '<button class="chip" data-file="csv">CSV</button>' : ""}
        <button class="chip" data-file="summary">Summary CSV</button>${remove(r.id)}
      </div></article>`
      )
      .join("")}</div>`
      : empty("No shared rides yet. Your local history stays on your Mac until you send it."));
  bind("#export-all", () => download(summaryCSV(rides), "openballern-rides.csv", "text/csv"));
  bind("[data-file]", async (button) => {
    const r = rides[button.parentElement.dataset.index],
      ext = button.dataset.file;
    if (ext === "summary") return download(summaryCSV([r]), "ride-" + r.id + ".csv", "text/csv");
    const file = await api("companion/rides/" + r.id + "/" + ext, undefined, "GET", true);
    download(file, "openballern-" + r.id + "." + ext, file.type);
  });
  deletes("rides");
}
