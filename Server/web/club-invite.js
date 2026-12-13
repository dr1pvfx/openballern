"use strict";

const token = location.hash.slice(1);
const form = document.querySelector("#join");
const statusLine = document.querySelector("#status");
const copy = document.querySelector("#copy");
const copyStatus = document.querySelector("#copy-status");
const signin = document.querySelector("#signin");
const submit = document.querySelector("#submit");
const username = document.querySelector("#username");
const password = document.querySelector("#password");

let rider = null;
let checking = 0;
let clubName = "";
let signedOut = Promise.resolve();

async function request(path, body, session, expected) {
  const headers = { "Content-Type": "application/json" };
  if (session) headers.Authorization = "Bearer " + session;
  const web = path === "/v1/session" || !!expected;
  if (web) headers["X-Companion"] = "web";
  if (expected) headers["X-Rider-ID"] = expected;
  const response = await fetch(path, {
    method: body ? "POST" : "GET", headers, body: JSON.stringify(body),
    credentials: web ? "same-origin" : "omit", redirect: "error",
  });
  const result = await response.json();
  if (!response.ok) throw new Error(result.error || "Try again in a moment.");
  return result;
}

async function preview() {
  if (!/^[A-Za-z0-9_-]{43}$/.test(token)) {
    statusLine.textContent = "This club invitation link is incomplete.";
    return;
  }
  copy.hidden = false;
  try {
    const club = await request("/v1/club-invite", { token });
    clubName = club.name;
    document.querySelector("h1").textContent = "Join " + clubName;
    await checkRider();
    window.addEventListener("focus", checkRider);
  } catch (error) {
    statusLine.textContent = error.message;
  }
}

// Opening a signup tab never transfers the invitation token. Return to this
// page and explicitly accept for the rider shown on the button.
async function checkRider() {
  if (submit.disabled) return;
  const revision = ++checking;
  try {
    const current = await request("/v1/session");
    if (revision !== checking) return;
    rider = current.guest ? null : current;
    if (rider) form.reset();
    signin.hidden = username.disabled = password.disabled = !!rider;
    submit.textContent = rider ? "Join as @" + rider.username : "Sign in and join";
    statusLine.textContent = rider ? "Accept this invitation with your signed-in account."
      : "Sign in with an openballern account on this server.";
    form.hidden = false;
  } catch (error) {
    if (revision === checking) statusLine.textContent = error.message;
  }
}

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (submit.disabled) return;
  checking++;
  submit.disabled = true;
  let session;
  try {
    if (!rider) {
      // Preserve one-off sign-in for standalone servers without the full site.
      await signedOut;
      const login = username.value.trim();
      const account = await request("/v1/login", {
        [login.includes("@") ? "email" : "username"]: login, password: password.value,
      });
      password.value = "";
      if (!account.token) throw new Error("Verify your email in the signup tab, then return here.");
      session = account.token;
    }
    await request("/v1/clubs", { action: "join", token }, session, rider?.id);
    window.removeEventListener("focus", checkRider);
    statusLine.textContent = "You joined " + clubName + ". Find it in Friends → Clubs in the Mac app.";
    form.hidden = true;
    copy.hidden = true;
    copyStatus.textContent = "";
    history.replaceState(null, "", location.pathname);
  } catch (error) {
    statusLine.textContent = error.message;
  } finally {
    if (session) signedOut = request("/v1/logout", {}, session).catch(() => {});
    submit.disabled = false;
  }
});

copy.addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(location.href);
    copyStatus.textContent = "Copied. Paste the link in Friends → Clubs.";
  } catch {
    copyStatus.textContent = "Copy the address from your browser, then paste it in Friends → Clubs.";
  }
});

preview();
