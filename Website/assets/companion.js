import { $, all, api, bind, esc, notice, page, state, submit, values } from "./common.js";
import { profile } from "./profile.js";

import { garage } from "./garage.js";
import { workouts, plans } from "./training.js";
import { routes, calendar, historyView, friends } from "./rides.js";

const tabs = {
  profile: ["Profile", profile],
  garage: ["Garage", garage],
  workouts: ["Workouts", workouts],
  plans: ["Training plans", plans],
  routes: ["Routes", routes],
  calendar: ["Ride calendar", calendar],
  friends: ["Friends", friends],
  history: ["Ride history", historyView]
};
const path = location.pathname.slice(1);
const hash = () => location.hash.slice(1);
const current = () => (Object.hasOwn(tabs, hash()) ? hash() : "profile");
const emailInput =
  '<label>Email address<input name="email" type="email" maxlength="254" autocomplete="email" required></label>';
const userInput =
  '<label>Username<input name="username" minlength="3" maxlength="24" pattern="[a-zA-Z0-9_]{3,24}" required autocomplete="username" autocapitalize="off" spellcheck="false"></label>';
const password = (fresh, label = "Password") => `<label>${fresh ? "Choose a password" : label}
  <input name="password" type="password" ${fresh ? 'minlength="12"' : ""} maxlength="128" autocomplete="${fresh ? "new" : "current"}-password" required>
  ${fresh ? "<small>At least 12 characters.</small>" : ""}</label>`;
const code =
  '<label>Six-digit code<input name="code" inputmode="numeric" pattern="[0-9]{6}" maxlength="6" autocomplete="one-time-code" required></label>';

function authView(heading, info, fields, label, links, action) {
  document.title = heading + " — openballern";
  page.className = "auth";
  page.innerHTML = `<div class="auth-photo"><img src="/assets/blossom.png" alt="Riding under the flowering trees of Blossom Valley"></div>
    <div class="entry"><div class="eyebrow"><i></i> Rider account</div>
      <h1 class="display">${heading}</h1><p>${info}</p>
      <form class="stack">${fields}
        <p role="alert" hidden></p>
        <button class="btn hot">${label} <span aria-hidden="true">→</span></button>
      </form><div class="entry-links">${links}</div>
    </div>`;
  submit(".entry form", async (form) => {
    const error = $("[role=alert]", form);
    error.hidden = true;
    try {
      await action(values(form));
    } catch (e) {
      error.hidden = false;
      error.textContent = e.message;
    }
  });
  window.scrollTo(0, 0);
}
const loginLink = '<a href="/login">Back to sign in</a>';
const signupLink = () => `<p>New here? <a href="/signup#${current()}">Create an account</a></p>`;
function checkEmail(email, kind) {
  const reset = kind === "reset";
  authView(
    "Check your email",
    `${kind === "link" ? "Stay in this tab and enter the code sent to" : "Use the link or enter the code sent to"} <strong>${esc(email)}</strong>. Codes expire in 15 minutes.`,
    code + password(reset, kind === "link" ? "Current rider password" : "Password you chose at signup"),
    reset ? "Save password" : "Verify email",
    `<button id="resend">Send again</button> · ${loginLink}`,
    async (data) => {
      await api(reset ? "reset" : "verify", { email, ...data });
      if (reset) return location.replace("/login#reset-saved");
      location.replace("/companion#" + current());
    }
  );
  bind("#resend", async () => {
    await api(reset ? "forgot" : "resend", { email });
    notice("Email requested. Check your inbox and spam folder.");
  });
}
async function authenticate(kind, data) {
  const result = await api(kind, data);
  if (result.verificationRequired) return checkEmail(result.email, kind === "email" ? "link" : "signup");
  if (kind === "login" && data.username && !result.email) {
    state.user = result;
    return linkEmail();
  }
  location.replace("/companion#" + current());
}
function linkEmail() {
  authView(
    "Link your email",
    "Keep your current username, rides and friends. Next time you’ll sign in with email.",
    emailInput,
    "Link email",
    '<a href="/companion">Continue to companion</a>',
    (data) => authenticate("email", data)
  );
}
function login(legacy = false, message = "") {
  authView(
    legacy ? "Existing rider" : "Sign in",
    message ||
      (legacy ? "For older accounts without an email address." : "Use the same account on your phone and Mac."),
    (legacy ? userInput : emailInput) + password(false),
    "Sign in",
    legacy
      ? loginLink
      : `<a href="/login#forgot">Forgot password?</a><a href="/login#legacy">Have a username-only account?</a>${signupLink()}`,
    (data) => authenticate("login", data)
  );
}
function authPage() {
  if (path === "signup")
    return authView(
      "Create account",
      "Set up your rider, build a bike and plan your first ride before you open the Mac app.",
      emailInput +
        userInput +
        "<small>Other riders can find you by username. Use 3–24 letters, numbers or underscores.</small>" +
        password(true),
      "Create account",
      `<p>Already riding? <a href="/login#${current()}">Sign in</a></p>`,
      (data) => authenticate("register", { ...data, name: data.username })
    );
  if (path === "verify" || path === "reset") {
    const token = new URLSearchParams(hash()).get("token");
    if (!token && path === "verify")
      return authView(
        "Verify email",
        "Request a fresh confirmation email.",
        emailInput,
        "Send verification",
        loginLink,
        async ({ email }) => {
          await api("resend", { email });
          checkEmail(email, "signup");
        }
      );
    if (token && path === "verify")
      return authView(
        "Verify email",
        "Confirm your email to finish setting up your rider.",
        password(false, "Password you chose at signup"),
        "Confirm email",
        '<a href="/verify">Request another link</a> · ' + loginLink,
        (data) => authenticate("verify", { token, ...data })
      );
    if (token)
      return authView(
        "Reset password",
        "Choose a password for your rider account.",
        password(true),
        "Save password",
        '<a href="/login#forgot">Request another link</a>',
        async (data) => {
          await api("reset", { token, ...data });
          location.replace("/login#reset-saved");
        }
      );
  }
  if (hash() === "forgot" || path === "reset")
    return authView(
      "Forgot password?",
      "If there’s a matching account, you’ll receive a reset link and a code.",
      emailInput,
      "Send reset link",
      loginLink,
      async ({ email }) => {
        await api("forgot", { email });
        checkEmail(email, "reset");
      }
    );
  if (hash() === "reset-saved") return login(false, "Your password has been saved. Sign in with your new password.");
  return login(hash() === "legacy");
}

// Keep edits in memory until the rider explicitly saves or discards them.
let screen;
let edited = false;
function discardChanges() {
  return !edited || confirm("Discard your unsaved changes?");
}
function render() {
  const key = current();
  screen = key;
  edited = false;
  document.title = tabs[key][0] + " — openballern";
  for (const item of all("#tabs a")) {
    if (item.hash === "#" + key) item.setAttribute("aria-current", "page");
    else item.removeAttribute("aria-current");
  }
  page.className = "workspace";
  tabs[key][1]();
}
async function load() {
  const [data, social] = await Promise.all([api("companion"), api("social")]);
  state.data = data;
  state.social = social;
  render();
}
state.refresh = load;

async function start() {
  if (path === "reset" || path === "verify") return authPage();
  const user = await api("session");
  if (!user.id || user.guest) {
    // A login on /companion itself would only change the fragment and leave
    // the public sign-in view mounted after the cookie is issued.
    if (path === "companion") return location.replace("/login#" + current());
    window.addEventListener("hashchange", authPage);
    return authPage();
  }
  state.user = user;
  if (path !== "companion") {
    if (hash() === "legacy" && !user.email) return linkEmail();
    return location.replace("/companion#" + current());
  }
  $("#account").innerHTML = `<a href="#profile">@${esc(user.username)}</a><button id="logout">Sign out</button>`;
  bind("#logout", async () => {
    if (!discardChanges()) return;
    await api("logout", {});
    edited = false;
    location.replace("/login");
  });
  const result = await fetch("/assets/catalog.json");
  if (!result.ok) throw new Error("Couldn’t load the garage catalog.");
  state.catalog = await result.json();
  $("#shell").classList.add("library");
  const nav = $("#tabs");
  nav.hidden = false;
  nav.innerHTML =
    `<span class="eyebrow">My rider</span>` +
    Object.entries(tabs)
      .map(([id, [label]]) => `<a href="#${id}">${label}</a>`)
      .join("") +
    `<a href="/connections">Connections</a><button id="refresh">↻ Refresh library</button>`;
  bind("#refresh", async () => {
    if (!discardChanges()) return;
    await load();
    notice("Library refreshed.");
  });
  page.addEventListener("input", () => {
    edited = true;
  });
  page.addEventListener("click", (event) => {
    if (
      event.target.closest(
        "[data-wkg],[data-guess],#test-ftp,[data-look],[data-auto],#stock,[data-move],#repeat,#add-block,#more-session,#next-week,.session button"
      )
    )
      edited = true;
  });
  page.addEventListener("pointerdown", (event) => {
    if (event.target.closest(".logo-editor canvas")) edited = true;
  });
  window.addEventListener("beforeunload", (event) => {
    if (edited) {
      event.preventDefault();
      event.returnValue = true;
    }
  });
  await load();
  window.addEventListener("hashchange", () => {
    if (hash() === "content" || screen === current()) return;
    if (!discardChanges()) {
      history.replaceState(null, "", "#" + screen);
      return;
    }
    render();
    window.scrollTo(0, 0);
    page.focus({ preventScroll: true });
  });
  if (!user.email) {
    const prompt = document.createElement("a");
    prompt.href = "/login#legacy";
    prompt.textContent = "Link your email";
    $("#account").prepend(prompt);
  }
}
start().catch((e) => {
  page.innerHTML = `<div class="loading"><h2>Couldn’t open your companion</h2><p>${esc(e.message)}</p><a href="">Try again</a></div>`;
});
window.addEventListener("pageshow", (event) => {
  if (event.persisted) location.reload();
});
