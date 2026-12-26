"use strict";

const byID = id => document.getElementById(id);
const auth = byID("auth");
const notice = byID("notice");
const receipt = byID("receipt");
const rideStatus = byID("ride-status");
let nextRidePage = 1;
const calendarStatus = byID("calendar-status");
const upload = byID("upload");
const destination = byID("destination");
const feed = byID("feed");
const origins = new Map([
  ["strava", "https://www.strava.com"],
  ["intervals", "https://intervals.icu"],
  ["ridewithgps", "https://ridewithgps.com"]
]);

// Only servers without companion sessions use an in-memory bearer token.
let companion = true;
let riderID = "";
let token = "";
const signedIn = () => !!(riderID || token);
let registering = false;
let busy = false;
let providers = [];
let authorizing = "";
let processing = null;
let subscribed = false;

function message(el, text, error = false) {
  el.textContent = text;
  el.classList.toggle("error", error);
}

async function request(path, data) {
  const headers = {};
  if (companion) {
    headers["X-Companion"] = "web";
    // A cookie can change in another tab. Pin every account request to this rider.
    if (riderID) headers["X-Rider-ID"] = riderID;
  } else if (token) {
    headers.Authorization = "Bearer " + token;
  }
  let body = data;
  if (data && !(data instanceof FormData)) {
    body = JSON.stringify(data);
    headers["Content-Type"] = "application/json";
  }
  const response = await fetch("/v1/" + path, {
    method: body ? "POST" : "GET", headers, body,
    mode: "same-origin", redirect: "error", cache: "no-store"
  });
  if (path === "session" && response.status === 404) return null;
  const result = await response.json().catch(() => null);
  if (!response.ok || !result) {
    const error = new Error(result?.error || "Unexpected server response. Try again later.");
    error.expired = response.status === 401 && signedIn();
    throw error;
  }
  return result;
}

// Serialize mutations with refreshes so a late response can't restore an old account.
async function run(status, task, hint = "") {
  if (busy) return;
  busy = true;
  const controls = document.querySelectorAll("main button:enabled, form input, form select");
  for (const control of controls) control.disabled = true;
  message(status, "");
  try {
    await task();
  } catch (error) {
    if (error.expired) {
      clearAccount();
      message(notice, "Your session expired. Sign in again.", true);
    } else {
      message(status, error.message + hint, true);
    }
  } finally {
    for (const control of controls) control.disabled = false;
    if (!signedIn()) byID("generate").disabled = true;
    busy = false;
  }
}

function clearAccount() {
  token = riderID = authorizing = "";
  providers = [];
  resetRides();
  processing = null;
  auth.reset();
  upload.reset();
  byID("providers").replaceChildren();
  destination.replaceChildren();
  byID("identity").textContent = "";
  byID("member").hidden = byID("calendar").hidden = upload.hidden = byID("pending").hidden = true;
  calendar(false);
  for (const status of [notice, receipt, calendarStatus]) message(status, "");
  auth.hidden = companion;
  byID("companion").hidden = !companion;
}

function showMember(username) {
  auth.hidden = byID("companion").hidden = true;
  byID("member").hidden = false;
  byID("identity").textContent = "@" + username;
}

async function checkSession() {
  const user = await request("session");
  if (user === null) {
    companion = false;
    auth.hidden = false;
    byID("companion").hidden = true;
  } else if (user.guest || !user.id) {
    byID("companion").hidden = false;
  } else {
    riderID = user.id;
    showMember(user.username);
    await refresh();
  }
}

function mode(create) {
  registering = create;
  byID("rules").hidden = !create;
  byID("auth-heading").textContent = byID("submit-auth").textContent = create ? "Create account" : "Sign in";
  byID("switch-mode").textContent = create ? "Sign in instead" : "Create an account";
  byID("password").autocomplete = create ? "new-password" : "current-password";
  byID("password").value = "";
  message(notice, "");
  byID("username").focus();
}

byID("switch-mode").onclick = () => mode(!registering);
auth.onsubmit = event => {
  event.preventDefault();
  if (companion) return;
  run(notice, async () => {
    const username = byID("username").value;
    const password = byID("password").value;
    byID("password").value = "";
    message(notice, registering ? "Creating account…" : "Signing in…");
    const result = await request(registering ? "register" : "login", {username, password});
    if (!result.token) throw new Error("Missing session. Sign in again.");
    token = result.token;
    showMember(username);
    mode(false);
    byID("identity").focus();
    await refresh();
  });
};
byID("logout").onclick = () => run(notice, async () => {
  await request("logout", {});
  clearAccount();
  message(notice, "Signed out.");
});

async function refresh() {
  message(notice, "Checking connections…");
  try {
    const result = await request("connections");
    renderProviders(result.providers);
    const linked = providers.find(p => p.id === authorizing && p.connected);
    if (linked) authorizing = "";
    message(notice, linked ? linked.name + " connected." :
      authorizing ? "Waiting for authorization. Choose Refresh when you’ve approved access." : "");
  } finally {
    try {
      const result = await request("calendar");
      if (subscribed !== result.active) calendar(result.active);
      if (!feed.value) message(calendarStatus, "");
      byID("generate").disabled = false;
    } catch (error) {
      if (error.expired) throw error;
      message(calendarStatus, error.message, true);
    }
    byID("calendar").hidden = false;
  }
}
byID("refresh").onclick = () => run(notice, refresh);
function returned() {
  if (document.hidden) return;
  if (!byID("companion").hidden) run(notice, checkSession);
  if (signedIn() && authorizing) run(notice, refresh);
}
window.addEventListener("pagehide", () => {
  if (signedIn()) clearAccount();
});
window.addEventListener("focus", returned);
document.addEventListener("visibilitychange", returned);

function renderProviders(list) {
  providers = list.filter(p => origins.has(p.id));
  const rows = providers.map(p => {
    const row = document.createElement("div");
    row.className = "row";
    const details = document.createElement("div");
    const title = document.createElement("strong");
    title.textContent = p.name;
    const state = document.createElement("span");
    if (p.connected) {
      state.className = "connected";
      state.textContent = "Connected · " + p.account;
    } else if (p.available) {
      state.textContent = p.id === "ridewithgps" ? "Requests read and modify access for uploads." : "Not connected";
    }
    if (!p.available) state.textContent += (p.connected ? " · " : "") + "Unavailable on this server";
    if (p.id === "strava") {
      if (!p.available) {
        state.textContent += ". The server needs Strava app credentials. On Mac, use Connected apps → Personal Strava or export GPX and choose Real Life → Import GPX.";
      } else if (p.connected && p.importOnly) {
        state.textContent += " · Ride import only. Disconnect and reconnect with upload access to enable automatic uploads.";
      } else if (p.connected && !p.readRides) {
        state.textContent += " · Uploads only. Disconnect and reconnect with activity access to re-ride.";
      } else if (!p.connected) {
        state.textContent = "Allow activity access to re-ride GPS routes and write access to upload.";
      }
    }
    details.append(title, state);
    row.append(details);
    if (p.available || p.connected) {
      const button = document.createElement("button");
      button.className = p.connected ? "link" : "secondary";
      button.textContent = p.connected ? "Disconnect" : "Connect";
      button.setAttribute("aria-label", button.textContent + " " + p.name);
      button.onclick = () => p.connected ? disconnect(p) : connect(p);
      row.append(button);
    }
    if (p.id === "strava" && p.connected && p.available && !p.importOnly && typeof p.autoUploadWithMap === "boolean") {
      const box = document.createElement("div");
      box.className = "auto-upload";
      const toggle = document.createElement("button");
      toggle.type = "button";
      toggle.setAttribute("role", "switch");
      toggle.setAttribute("aria-checked", String(p.autoUploadWithMap));
      toggle.textContent = "Auto-upload to Strava";
      const info = document.createElement("small");
      info.id = "auto-details";
      info.textContent = "Send new trainer rides while signed in. Includes power, cadence, recorded heart rate and the simulated map, including GPX or free-roam start and finish. Requests Only You.";
      toggle.setAttribute("aria-describedby", info.id);
      toggle.onclick = () => run(notice, async () => {
        const enabled = !p.autoUploadWithMap;
        const result = await request("connections/strava/auto-upload", {account: p.account, enabled, includeMap: true});
        if (result.autoUploadWithMap !== enabled) throw new Error("Refresh to check your Strava settings.");
        p.autoUploadWithMap = enabled;
        toggle.setAttribute("aria-checked", String(enabled));
        message(notice, enabled ? "Automatic uploads are on for new trainer rides." : "Automatic uploads are off.");
      });
      box.append(toggle, info);
      row.append(box);
    }
    return row;
  });
  byID("providers").replaceChildren(...rows);
  const linked = providers.filter(p => p.connected && p.available);
  resetRides();
  byID("strava-rides").hidden = !linked.some(p => p.id === "strava" && p.readRides);
  const writable = linked.filter(p => !p.importOnly);
  const previous = destination.selectedOptions[0];
  const options = writable.map(p => new Option(p.name + " · " + p.account, p.id));
  destination.replaceChildren(...options);
  if (previous && options.some(o => o.text === previous.text)) {
    destination.value = previous.value;
  } else {
    upload.reset();
  }
  if (processing && !writable.some(p => p.id === processing.id && p.account === processing.account)) {
    processing = null;
    byID("pending").hidden = true;
    message(receipt, "");
  }
  upload.hidden = !writable.length || !!processing;
}

function resetRides() {
  nextRidePage = 1;
  byID("strava-rides").hidden = true;
  byID("ride-list").replaceChildren();
  byID("older-rides").hidden = true;
  message(rideStatus, "");
}

function browseRides(page) {
  const provider = providers.find(p => p.id === "strava" && p.connected && p.available && p.readRides);
  if (!provider) return;
  const account = provider.account;
  run(rideStatus, async () => {
    message(rideStatus, "Loading outdoor rides…");
    const result = await request("connections/strava/rides", {account, page});
    if (!providers.includes(provider)) return;
    const list = byID("ride-list");
    if (page === 1) list.replaceChildren();
    for (const ride of result.rides) {
      const row = document.createElement("div");
      row.className = "row";
      const details = document.createElement("div");
      const title = document.createElement("strong");
      title.textContent = ride.name;
      const stats = document.createElement("small");
      stats.textContent = [ride.date, (ride.distance / 1000).toFixed(1) + " km"].filter(Boolean).join(" · ");
      details.append(title, stats);
      const save = document.createElement("button");
      save.className = "secondary";
      save.textContent = "Save route";
      save.setAttribute("aria-label", "Save route " + ride.name);
      save.onclick = () => run(rideStatus, async () => {
        message(rideStatus, "Saving route…");
        await request("connections/strava/rides", {account, selection: ride.selection});
        if (!providers.includes(provider)) return;
        const saved = document.createElement("strong");
        saved.textContent = "Saved";
        save.replaceWith(saved);
        message(rideStatus, ride.name + " saved. Open Online → Companion → Routes in the app.");
      });
      row.append(details, save);
      list.append(row);
    }
    nextRidePage = page + 1;
    byID("older-rides").hidden = !result.more;
    message(rideStatus, result.rides.length ? "" : "No outdoor GPS rides between 20 m and 500 km on this page.");
  });
}
byID("browse-rides").onclick = () => browseRides(1);
byID("older-rides").onclick = () => browseRides(nextRidePage);

function externalLink(title, url) {
  const link = document.createElement("a");
  link.textContent = title;
  link.href = url;
  link.target = "_blank";
  link.rel = "noopener noreferrer";
  return link;
}

function connect(provider) {
  run(notice, async () => {
    // Open during the click, before waiting for a single-use authorization URL.
    const tab = window.open("about:blank", "_blank");
    if (tab) tab.opener = null;
    try {
      const options = provider.id === "strava" ? {readRides: true} : {};
      const {url} = await request("connections/" + provider.id + "/connect", options);
      const target = new URL(url);
      if (target.origin !== origins.get(provider.id) || target.username || target.password ||
          target.pathname !== "/oauth/authorize") throw new Error("Unexpected authorization link.");
      authorizing = provider.id;
      if (tab && !tab.closed) {
        tab.location.replace(target.href);
        message(notice, "Approve access in the new tab, then return here and choose Refresh if needed.");
      } else {
        notice.append(externalLink("Continue to " + provider.name + " in a new tab", target.href));
      }
    } catch (error) {
      tab?.close();
      throw error;
    }
  });
}

function disconnect(provider) {
  if (!confirm("Disconnect " + provider.name + "? Uploaded rides will stay in that account.")) return;
  run(notice, async () => {
    const result = await request("connections/" + provider.id + "/disconnect", {});
    renderProviders(providers.map(p => p.id === provider.id ? {...p, connected: false, account: ""} : p));
    if (!processing) message(receipt, "");
    message(notice, result.revoked ? provider.name + " disconnected." :
      "Disconnected here. Revoke openballern access in your " + provider.name + " settings too.", !result.revoked);
  });
}

function showUpload(provider, result) {
  const {status, activityURL, uploadID = provider.uploadID} = result;
  if (status === "processing" && /^[0-9]+$/.test(uploadID)) {
    processing = {...provider, uploadID};
    upload.hidden = true;
    byID("pending").hidden = false;
    message(receipt, provider.name + " is processing your ride.");
    return;
  }
  if (status !== "complete" && status !== "duplicate") throw new Error("Couldn’t confirm the upload.");
  processing = null;
  byID("pending").hidden = true;
  upload.hidden = false;
  byID("fit").value = "";
  message(receipt, status === "duplicate" ? "This ride is already on " + provider.name + ". " : "Ride uploaded to " + provider.name + ". ");
  const prefix = origins.get(provider.id) + (provider.id === "ridewithgps" ? "/trips/" : "/activities/");
  if (activityURL?.startsWith(prefix) && /^i?[0-9]+$/.test(activityURL.slice(prefix.length))) {
    receipt.append(externalLink("View on " + provider.name, activityURL));
  }
}

upload.onsubmit = event => {
  event.preventDefault();
  const provider = providers.find(p => p.id === destination.value && p.connected && p.available);
  if (!provider || processing) return;
  const file = byID("fit").files[0];
  const name = byID("activity").value.trim();
  if (!file || !/\.fit$/i.test(file.name) || !file.size || file.size > 8 * 1024 * 1024) {
    return message(receipt, "Choose a nonempty FIT file up to 8 MiB.", true);
  }
  if (!name) return message(receipt, "Enter an activity name.", true);
  run(receipt, async () => {
    const data = new FormData();
    data.append("file", file, "ride.fit");
    data.append("name", name);
    data.append("account", provider.account);
    message(receipt, "Uploading to " + provider.name + "…");
    showUpload(provider, await request("connections/" + provider.id + "/uploads", data));
  }, " Check " + provider.name + " before retrying.");
};
byID("check").onclick = () => run(receipt, async () => {
  message(receipt, "Checking processing…");
  showUpload(processing, await request("connections/" + processing.id + "/uploads/" + processing.uploadID));
});

byID("another").onclick = () => {
  if (!confirm("Stop checking this upload? It may still finish. Check your activities before uploading it again.")) return;
  processing = null;
  byID("pending").hidden = true;
  upload.reset();
  upload.hidden = false;
  message(receipt, "");
};

function calendar(active, path) {
  subscribed = active;
  byID("generate").textContent = active ? "Replace private link" : "Create private link";
  byID("revoke").hidden = !active;
  byID("subscription").hidden = !path;
  feed.value = path ? location.origin + path : "";
}
byID("generate").onclick = () => {
  if (subscribed && !confirm("Replace your calendar link? The old link will stop working immediately.")) return;
  run(calendarStatus, async () => {
    const {path} = await request("calendar", {action: "rotate"});
    if (!/^\/calendar\.ics\?key=[A-Za-z0-9_-]{43}$/.test(path)) {
      throw new Error("Unexpected calendar link. Refresh and revoke it.");
    }
    calendar(true, path);
    message(calendarStatus, "Copy this link now and subscribe by URL in your calendar app. It’s only shown once.");
  });
};
byID("revoke").onclick = () => {
  if (!confirm("Revoke your private calendar link? Existing subscriptions will stop updating.")) return;
  run(calendarStatus, async () => {
    await request("calendar", {action: "revoke"});
    calendar(false);
    message(calendarStatus, "Calendar link revoked.");
  });
};
byID("copy").onclick = async () => {
  try {
    await navigator.clipboard.writeText(feed.value);
    message(calendarStatus, "Link copied. Subscribe by URL in your calendar app.");
  } catch {
    feed.select();
    message(calendarStatus, "Copy the selected link manually.", true);
  }
};

if (location.protocol === "https:" || (location.protocol === "http:" &&
    ["localhost", "127.0.0.1", "[::1]"].includes(location.hostname))) {
  run(notice, checkSession);
} else {
  message(notice, "Open this website over HTTPS to sign in.", true);
}
