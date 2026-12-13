"use strict";

const token = location.hash.slice(1);
const form = document.querySelector("#join");
const statusLine = document.querySelector("#status");
const copy = document.querySelector("#copy");
const copyStatus = document.querySelector("#copy-status");
const mode = document.querySelector("#mode");
const submit = document.querySelector("#submit");
const username = document.querySelector("#username");
const password = document.querySelector("#password");

let register = false;
let clubName = "";
let signedOut = Promise.resolve();

async function post(path, body, session) {
  const headers = { "Content-Type": "application/json" };
  if (session) headers.Authorization = "Bearer " + session;
  const response = await fetch(path, {
    method: "POST", headers, body: JSON.stringify(body), credentials: "omit", redirect: "error",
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
    const club = await post("/v1/club-invite", { token });
    clubName = club.name;
    document.querySelector("h1").textContent = "Join " + clubName;
    statusLine.textContent = "Sign in with an openballern account on this server.";
    form.hidden = false;
  } catch (error) {
    statusLine.textContent = error.message;
  }
}

function setRegistration(value) {
  register = value;
  password.autocomplete = register ? "new-password" : "current-password";
  password.minLength = register ? 8 : 0;
  submit.textContent = register ? "Create account and join" : "Sign in and join";
  mode.textContent = register ? "Use an existing account" : "Create an account";
  statusLine.textContent = register ? "Choose a username and a password of at least 8 characters."
    : "Sign in with an openballern account on this server.";
}
mode.addEventListener("click", () => setRegistration(!register));

form.addEventListener("submit", async (event) => {
  event.preventDefault();
  if (submit.disabled) return;
  submit.disabled = true;
  mode.disabled = true;
  let session;
  try {
    await signedOut;
    const account = await post(register ? "/v1/register" : "/v1/login", {
      username: username.value, password: password.value,
    });
    session = account.token;
    if (register) setRegistration(false);
    password.value = "";
    await post("/v1/clubs", { action: "join", token }, session);
    statusLine.textContent = "You joined " + clubName + ". Find it in Friends → Clubs in the Mac app.";
    form.hidden = true;
    copy.hidden = true;
    copyStatus.textContent = "";
    history.replaceState(null, "", location.pathname);
  } catch (error) {
    statusLine.textContent = error.message;
  } finally {
    if (session) signedOut = post("/v1/logout", {}, session).catch(() => {});
    submit.disabled = false;
    mode.disabled = false;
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
