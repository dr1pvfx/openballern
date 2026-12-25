// The launcher keeps its upstream HttpOnly cookie in Go. Only a per-launch
// capability, never a rider token, crosses the randomized loopback port.
const loopback = location.hostname === "127.0.0.1" && location.pathname === "/";
let key;
if (loopback) {
  const match = /^#launch=([a-f0-9]{64})$/.exec(location.hash);
  if (match) {
    key = match[1];
    history.replaceState(null, "", "/");
    try { sessionStorage.setItem("launch",key); } catch {}
  } else {
    try { key = sessionStorage.getItem("launch"); } catch {}
  }
}
export const desktop = !!key;
export const connected = desktop || ["/ride/", "/ride/index.html"].includes(location.pathname);
export const protocols = (id,measured=false) => [(measured ? "openballern.measured." : "openballern.demo.")+id, ...(desktop ? [key] : [])];

export function request(path, options = {}) {
  const headers = { "X-Companion":"web", ...options.headers };
  if (desktop) headers["X-Launcher"] = key;
  return fetch(path, { ...options, headers, cache:"no-store", mode:"same-origin", referrerPolicy:"same-origin", redirect:"error",
    credentials: desktop || options.credentials==="omit" ? "omit" : "same-origin" });
}

// Only an explicit sign-in in this tab enables live rides. A Companion
// cookie alone must never turn an offline start into a network request.
export let signedIn = null;
export const accountEvents = new EventTarget();
function selectAccount(user) {
  signedIn = user;
  document.getElementById("public-ride").hidden = !user;
  accountEvents.dispatchEvent(new Event("change"));
  return user;
}

export async function account(prompt = true, signal = AbortSignal.timeout(10000)) {
  if (!connected) return null;
  const response = await request("/v1/session", {signal});
  if (!response.ok) throw Error("Could not check the account.");
  const user = await response.json();
  if (signal.aborted) return null;
  if (user.id && !user.guest) return selectAccount(user);
  selectAccount(null);
  if (!prompt) return null;

  const dialog = document.getElementById("signin");
  if (dialog.open) return null;
  const form = dialog.querySelector("form");
  const status = dialog.querySelector("output");
  const submit = form.querySelector(".primary");
  const cancel = form.querySelector("[type=button]");
  let result = null;
  form.reset();
  status.textContent = "";
  cancel.onclick = () => dialog.close();
  form.onsubmit = async event => {
    event.preventDefault();
    const id = form.elements.identity.value.trim();
    const body = JSON.stringify({[id.includes("@") ? "email" : "username"]:id, password:form.elements.password.value});
    form.elements.password.value = "";
    submit.disabled = cancel.disabled = true;
    status.textContent = "Signing in…";
    try {
      const res = await request("/v1/login", {method:"POST", headers:{"Content-Type":"application/json"}, body, signal:AbortSignal.timeout(25000)});
      const value = await res.json();
      if (!res.ok || !value.id) { status.textContent = value.error || "Verify your account in Companion first."; return; }
      result = value;
      dialog.close();
    } catch { status.textContent = "Could not reach Companion. Check your connection."; }
    finally { submit.disabled = cancel.disabled = false; }
  };
  dialog.oncancel = event => { if (submit.disabled) event.preventDefault(); };
  return new Promise(resolve => {
    dialog.onclose = () => { form.reset(); resolve(selectAccount(result)); };
    dialog.showModal();
  });
}

// Do not check for a server session until the rider chooses sign-in.
// Offline launchers must work even when their upstream is unreachable.
export function welcome() {
  const dialog = document.getElementById("welcome");
  const login = document.getElementById("welcome-login");
  const offline = document.getElementById("offline");
  const error = document.getElementById("welcome-error");
  if (!connected) {
    login.hidden = dialog.querySelector("a").hidden = true;
    document.getElementById("welcome-info").textContent = "Choose your world, set up your bike and plan a ride on this device.";
  }
  dialog.oncancel = event => event.preventDefault();
  return new Promise(resolve => {
    const controller = new AbortController();
    offline.onclick = () => {
      controller.abort();
      dialog.close();
      resolve(null);
    };
    login.onclick = async () => {
      error.textContent = "";
      login.disabled = true;
      login.textContent = "Checking sign-in…";
      try {
        const user = await account(true, AbortSignal.any([controller.signal, AbortSignal.timeout(10000)]));
        if (user && !controller.signal.aborted) {
          dialog.close();
          resolve(user);
        }
      } catch {
        if (!controller.signal.aborted) error.textContent = "Could not reach Companion. Try again or continue offline.";
      } finally {
        login.disabled = false;
        login.textContent = "Sign in";
      }
    };
    dialog.showModal();
  });
}

export async function post(user,path,body) {
  const res = await request("/v1/"+path,{method:"POST",headers:{"X-Rider-ID":user.id,"Content-Type":"application/json"},body:JSON.stringify(body)});
  if (!res.ok) {
    const error=await res.json().catch(()=>({}));
    throw Error(error.error || "Could not save your changes. Check the connection and account.");
  }
  return res.json();
}
