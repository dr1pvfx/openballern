const get = id => document.getElementById(id);
export const hosted = ["/ride/", "/ride/index.html"].includes(location.pathname);

// One explicit join per ride. Never auto-rejoin after an account switch,
// session revocation or a newer ride taking over on another device.
export function room(read) {
  const button = get("online");
  const dialog = get("group");
  const join = get("join");
  const account = get("account");
  const blocked = new Set();
  let socket, user, timer, code, latest = [], count = 0, request = 0;
  button.hidden = !hosted;
  button.disabled = true;

  function report() {
    button.textContent = count ? count + " in ride" : "Ride together";
    if (!socket) return;
    account.textContent = socket.readyState === WebSocket.OPEN ?
      user.name + " · " + (code || "Public") + " · " + count + " in ride" : "Connecting…";
    if (!dialog.open) return;
    const visible = latest.filter(rider => !blocked.has(rider.id));
    const rows = [...get("peers").children];
    if (rows.length === visible.length && rows.every((row,i) => row.dataset.id === visible[i].id)) {
      // Preserve button focus and pointer presses across state updates.
      rows.forEach((row,i) => { row.firstChild.textContent = visible[i].name + " · " + visible[i].watts + " W"; });
      return;
    }
    get("peers").replaceChildren(...visible.map(rider => {
      const row = document.createElement("div");
      row.className = "row";
      row.dataset.id = rider.id;
      const label = document.createElement("span");
      label.textContent = rider.name + " · " + rider.watts + " W";
      const cheer = document.createElement("button");
      cheer.textContent = "Cheer";
      cheer.onclick = () => {
        if (socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify({ type: "cheer", id: rider.id }));
      };
      const hide = document.createElement("button");
      hide.textContent = "Hide";
      hide.onclick = () => { blocked.add(rider.id); report(); };
      row.append(label, cheer, hide);
      return row;
    }));
  }
  function leave() {
    request++;
    clearInterval(timer);
    if (socket?.readyState === WebSocket.OPEN) socket.send('{"type":"finish"}');
    socket?.close();
    socket = null;
    count = 0;
    latest = [];
    get("peers").replaceChildren();
    get("leave").hidden = true;
    get("cheer").textContent = "";
    report();
  }
  function tick() {
    if (socket?.readyState !== WebSocket.OPEN || socket.bufferedAmount > 8192) return;
    const { ride, paused, input } = read();
    const [watts, rpm] = ride.power(input);
    socket.send(JSON.stringify({ type: "tick", distance: ride.distance, speed: Math.min(45, ride.speed),
      watts: Math.min(4000, Math.round(watts)), rpm: Math.round(rpm), ascent: ride.ascent,
      paused: paused || document.hidden || ride.done || (ride.sensor && !input), bike:ride.bike, color:ride.color }));
  }
  button.onclick = async () => {
    dialog.showModal();
    if (socket) { report(); return; }
    const token = ++request;
    get("login").hidden = join.hidden = true;
    account.textContent = "Checking sign-in…";
    try {
      const response = await fetch("/v1/session", { headers: {"X-Companion":"web"}, cache:"no-store", mode:"same-origin" });
      if (!response.ok) throw Error();
      const session = await response.json();
      if (token !== request) return;
      if (!session.id || session.guest) {
        account.textContent = "A rider account is required.";
        get("login").hidden = false;
        return;
      }
      user = session;
      account.textContent = user.name + " · " + read().ride.world.name;
      join.hidden = false;
    } catch {
      if (token === request) account.textContent = "Could not check sign-in. Try again later.";
    }
  };
  join.onsubmit = event => {
    event.preventDefault();
    if (socket || !user) return;
    const { ride } = read();
    code = get("code").value.toUpperCase();
    const url = new URL("/v1/ride", location.href);
    url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
    url.search = new URLSearchParams({ world: ride.world.id, demo: "1", room: code });
    const connection = new WebSocket(url, "openballern.demo." + user.id);
    socket = connection;
    join.hidden = true;
    get("leave").hidden = false;
    report();
    connection.onopen = () => {
      if (socket !== connection) return;
      tick();
      timer = setInterval(tick, 250);
      if (dialog.open) dialog.close();
    };
    connection.onmessage = event => {
      if (socket !== connection) return;
      const data = JSON.parse(event.data);
      if (data.type === "state") {
        const now = performance.now();
        const previous = latest;
        latest = data.riders.map(rider => {
          const old = previous.find(value => value.id === rider.id);
          const turns = old ? old.turns + (now-old.at)*old.rpm/60000 : 0;
          return { ...rider, at: now, turns };
        });
        count = data.count;
        report();
      }
      if (data.type === "cheer" && data.id && !blocked.has(data.id)) {
        get("cheer").textContent = data.name + " cheered you on!";
      }
    };
    connection.onclose = () => {
      if (socket !== connection) return;
      leave();
      account.textContent = "Room disconnected. Check your sign-in and reopen this panel to join again.";
      button.textContent = "Reconnect";
    };
  };
  get("leave").onclick = () => { leave(); dialog.close(); };
  get("close-group").onclick = () => dialog.close();
  dialog.onclose = () => request++;
  window.addEventListener("pagehide", leave);
  return {
    leave,
    nearby(ride, now) {
      const result = [];
      const length = ride.scene.length;
      for (const rider of latest) {
        if (blocked.has(rider.id) || now-rider.at > 3000) continue;
        const seconds = Math.max(0, Math.min(.5, (now-rider.at)/1000));
        const distance = rider.distance + seconds*rider.speed;
        const d = distance - ride.distance;
        const gap = d - Math.round(d/length)*length;
        if (gap > -10 && gap < 120) result.push({gap, distance, color:rider.color, turns: rider.turns + seconds*rider.rpm/60});
      }
      return result;
    }
  };
}
