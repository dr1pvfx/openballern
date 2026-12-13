// The server authenticates this origin with an HttpOnly cookie. Pin writes to
// this page's rider even if a different tab subsequently changes the account.
export const state = {};
export const $ = (selector, root = document) => root.querySelector(selector);
export const all = (selector, root = document) => [...root.querySelectorAll(selector)];
export const page = $("#content");
export const esc = (value) =>
  String(value ?? "").replace(
    /[&<>"']/g,
    (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]
  );
export const same = (a, b) => a?.toLowerCase() === b?.toLowerCase();
export const option = (value, label, selected) =>
  `<option value="${esc(value)}" ${same(value, selected) ? "selected" : ""}>${esc(label)}</option>`;
export const uuid = () => crypto.randomUUID();
export const values = (form) => Object.fromEntries(new FormData(form));
export const duration = (seconds) =>
  [Math.floor(seconds / 3600), Math.floor(seconds / 60) % 60, seconds % 60]
    .map((v) => String(v).padStart(2, "0"))
    .join(":");
export const dateText = (sec) =>
  new Date(sec * 1000).toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" });
export const seconds = (value) => Math.floor(new Date(value).getTime() / 1000);
export function localInput(sec = Date.now() / 1000 + 3600) {
  const d = new Date(sec * 1000);
  return new Date(d.getTime() - d.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
}
export function download(data, name, type) {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([data], { type }));
  link.download = name;
  link.click();
  setTimeout(() => URL.revokeObjectURL(link.href), 30000);
}
export async function api(path, body, method = body === undefined ? "GET" : "POST", binary = false) {
  const headers = { "X-Companion": "web" };
  if (state.user?.id) headers["X-Rider-ID"] = state.user.id;
  if (body !== undefined) headers["Content-Type"] = "application/json";
  const res = await fetch("/v1/" + path, { method, headers, body: JSON.stringify(body), cache: "no-store" });
  if (binary && res.ok) return res.blob();
  const data = await res.json();
  if (!res.ok) {
    if (res.status === 401 && state.user && path !== "login") {
      location.replace("/login");
    }
    throw new Error(data.error || "Something went wrong. Please try again.");
  }
  return data;
}
let timer;
export function notice(message, error = false) {
  clearTimeout(timer);
  const el = $("#notice");
  el.textContent = message;
  el.hidden = !message;
  el.classList.toggle("error", error);
  timer = setTimeout(() => (el.hidden = true), error ? 10000 : 4000);
}
export function bind(selector, task, eventName = "click", root = document) {
  for (const element of all(selector, root)) {
    element.addEventListener(eventName, async (event) => {
      if (eventName === "submit" || eventName === "click") event.preventDefault();
      const control = event.submitter || element;
      if (control.disabled || control.getAttribute("aria-busy") === "true") return;
      control.setAttribute("aria-busy", "true");
      try {
        await task(element, event);
      } catch (err) {
        notice(err.message, true);
      } finally {
        control.removeAttribute("aria-busy");
      }
    });
  }
}
export function submit(selector, task) {
  bind(selector, task, "submit");
}
export function title(name, intro = "") {
  return `<div class="page-title"><h1 class="display">${name}</h1>${intro ? `<p>${intro}</p>` : ""}</div>`;
}
export function versioned(kind, id) {
  const version = state.data.versions[kind + (id ? "/" + id : "")];
  return version ? "?version=" + encodeURIComponent(version) : "";
}
export async function save(kind, item) {
  const result = await api("companion/" + kind + versioned(kind, item.id), item);
  await state.refresh();
  return result;
}
export function deletes(kind) {
  bind("[data-delete]", async (button) => {
    const id = button.dataset.delete;
    if (!confirm("Delete this item from your web library? This cannot be undone.")) return;
    await api("companion/" + kind + "/" + id + versioned(kind, id), undefined, "DELETE");
    await state.refresh();
    notice("Removed from your library.");
  });
}
