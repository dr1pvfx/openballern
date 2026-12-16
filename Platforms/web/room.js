import { account as signIn, connected, post, protocols, request as api } from "./account.js";
import { media } from "./media.js";
const get = id => document.getElementById(id);
// One explicit join per ride. Never auto-rejoin after an account switch,
// session revocation or a newer ride taking over on another device.
// SharedDesign on Mac uses a base64-encoded string map. Only consume
// known color keys. Never interpret incoming text, files or geometry.
function appearance(value,bike,colors) {
  if (!value || value.length>6144) return;
  try {
    const data=JSON.parse(atob(value));
    if (data.clubBike!==bike) return;
    const palette=new Float32Array(48*4);
    for (const [i,key] of [...colors,"frameColor"].entries()) {
      if (!Object.hasOwn(data,key)) continue;
      if (typeof data[key]!=="string" || !/^#[0-9a-f]{6}$/i.test(data[key])) return;
      const n=parseInt(data[key].slice(1),16);
      palette.set([(n>>16)/255,(n>>8&255)/255,(n&255)/255,1],(key==="frameColor"?47:i)*4);
    }
    return palette;
  } catch {return;}
}

export function room(read,loadFriend,colors) {
  const button = get("online");
  const dialog = get("group");
  const join = get("join");
  const account = get("account");
  const blocked = new Set();
  const voice = media();
  let designSupport=false,sentColors=false;
  let pace=0, received=0, sharing=false, presence=false, fixes=[],lastFix=0;
  const social=get("social");
  let socket, user, timer, code, latest = [], count = 0, request = 0;
  button.hidden = !connected;
  button.disabled = true;

  function report() {
    button.textContent = count ? count + " in ride" : "Ride together";
    if (!socket) return;
    account.textContent = socket.readyState === WebSocket.OPEN ?
      user.name + " · " + (code || "Public") + " · " + count + " in ride" + (read().ride.ranked?" · Measured":" · Unranked") : "Connecting…";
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
      hide.onclick = () => { blocked.add(rider.id); voice.leave(); report(); };
      row.append(label, cheer, hide);
      return row;
    }));
  }
  function leave() {
    voice.leave();
    designSupport=sentColors=false;
    get("standings").textContent="";
    get("share-design").hidden=true;
    get("share-colors").checked=false;
    request++;
    clearInterval(timer);
    if (socket?.readyState === WebSocket.OPEN) socket.send('{"type":"finish"}');
    socket?.close();
    socket = null;
    fixes=[];
    sharing=presence=false;
    if (read().ride?.scene.cells) read().ride.scene.markers=[];
    count = pace = 0;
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
    const idle = paused || document.hidden || ride.done || (ride.sensor && !input);
    const fix={};
    if (designSupport && sentColors!==get("share-colors").checked) {
      sentColors=get("share-colors").checked;
      const hex=n=>"#"+n.toString(16).padStart(6,"0");
      const data={clubBike:ride.bike,jerseyColor:hex(ride.color)};
      if (ride.options.paint!=null) data.frameColor=hex(ride.options.paint);
      for (const key of colors) {
        const color=ride.options.design?.colors?.[key];
        if (Number.isInteger(color) && color>=0 && color<=0xffffff) data[key]=hex(color);
      }
      fix.design=sentColors ? btoa(JSON.stringify(data)) : "";
    }
    if (sharing && ride.scene.cells) {
      const [x,,z]=ride.scene.route;
      Object.assign(fix,ride.scene.coordinates(x,z),{liveMap:true,mapDemand:true,friends:presence});
      if (presence) fix.roamBearing=(ride.heading*180/Math.PI%360+360)%360;
    }
    socket.send(JSON.stringify({ type: "tick", ...fix, ...(!sharing && voice.tick(idle)), soloSpeed:Math.min(45,ride.soloSpeed??ride.speed), distance: ride.distance, speed: Math.min(45, ride.speed),
      watts: Math.min(4000, Math.round(watts)), rpm: Math.round(rpm), ascent: ride.ascent,
      paused: idle, bike:ride.bike, color:ride.color }));
  }
  button.onclick = async () => {
    dialog.showModal();
    if (socket) { report(); return; }
    const token = ++request;
    social.open=false;
    social.hidden=get("logout").hidden=join.hidden=true;
    get("friends").replaceChildren();get("events").replaceChildren();
    get("social-status").textContent="";
    account.textContent = "Checking sign-in…";
    try {
      const session = await signIn();
      if (token !== request) return;
      if (!session) { dialog.close(); return; }
      get("logout").hidden = false;
      user = session;
      account.textContent = user.name + " · " + read().ride.world.name;
      get("share-track").hidden=!read().ride.world.track;
      const streets=!!read().ride.scene.cells;
      get("share-design").hidden=false;
      get("share-colors").checked=false;
      get("ranked").checked=false;
      get("rank-option").hidden=!read().ride.sensor || !!read().ride.world.track || !!read().ride.world.roam;
      get("share-streets").hidden=!streets;
      get("location-share").checked=false;
      get("location-share").required=get("code").required=streets;
      get("code").value=read().ride.scene.invite || "";
      get("band").disabled=streets;
      get("schedule").hidden=streets;
      get("presence").checked=false;
      const unavailable=read().ride.replay || (read().ride.world.roam && !streets) || read().ride.done;
      social.hidden = join.hidden = unavailable;
      if (unavailable) account.textContent+=" · Start a world or GPX ride to join friends.";
    } catch {
      if (token === request) account.textContent = "Could not check sign-in. Try again later.";
    }
  };
  get("logout").onclick = async () => {
    if (read().ride.sensor && read().ride.points.length && !read().ride.saved &&
        !confirm("Sign out and discard this unsaved recording?")) return;
    leave();
    social.hidden = join.hidden = true;
    try {
      await post(user,"logout",{});
      location.reload();
    } catch { account.textContent = "Sign-out failed. Check your connection and retry."; }
  };
  join.onsubmit = event => {
    event.preventDefault();
    if (socket || !user) return;
    const { ride, input } = read();
    const ranked=get("ranked").checked && !get("rank-option").hidden;
    if (ranked && (!ride.sensor || !input || ride.replay || ride.done || ride.world.track || ride.world.roam)) {
      account.textContent="Wait for fresh bike power and cadence before entering the measured class.";
      return;
    }
    code = get("code").value.toUpperCase();
    sharing=!!ride.scene.cells;
    if (sharing && (!code || !get("location-share").checked)) return;
    presence=get("presence").checked;
    const url = new URL("/v1/ride", location.href);
    url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
    url.search = new URLSearchParams({ world: ride.scene.roomWorld || ride.world.id, demo: ranked ? "0" : "1", room: code,
      band:Number(!sharing && get("band").checked),friends:Number(presence) });
    social.hidden=true;
    const connection = new WebSocket(url, protocols(user.id,ranked));
    socket = connection;
    join.hidden = true;
    get("leave").hidden = false;
    report();
    connection.onopen = () => {
      if (socket !== connection) return;
      if (ranked && connection.protocol!==protocols(user.id,true)[0]) { leave(); return; }
      ride.ranked=ranked;
      tick();
      timer = setInterval(tick, 250);
      if (dialog.open) dialog.close();
    };
    connection.onmessage = event => {
      if (socket !== connection) return;
      const data = JSON.parse(event.data);
      if (sharing && data.type==="map" && Array.isArray(data.locations)) {
        const before=fixes;
        lastFix=performance.now();
        fixes=data.locations.filter(p=>p.id!==user.id && Math.abs(p.latitude)<=85 && Math.abs(p.longitude)<=180)
          .slice(0,256).map(p=>{
            const {x,z}=ride.scene.project(p.latitude,p.longitude);
            const prev=before.find(old=>old.id===p.id);
            const heading=prev && Math.hypot(x-prev.x,z-prev.z)>.1 ? Math.atan2(x-prev.x,prev.z-z) : prev?.heading || 0;
            return {id:p.id,x,z,heading};
          });
      }
      if (data.type === "state") {
        designSupport=data.designs===true;
        get("share-design").hidden=!designSupport;
        get("standings").textContent=data.best>0 && !blocked.has(data.leaderID) ?
          "Sprint · "+data.leader+" · "+data.best.toFixed(2)+" s"+(data.last>0?" · Yours "+data.last.toFixed(2)+" s":"") : "";
        const now = performance.now();
        const previous = latest;
        latest = data.riders.map(rider => {
          const old = previous.find(value => value.id === rider.id);
          const turns = old ? old.turns + (now-old.at)*old.rpm/60000 : 0;
          const palette=rider.design===undefined && old?.bike===rider.bike ? old?.palette : appearance(rider.design,rider.bike,colors);
          return { ...rider, at: now, turns, palette };
        });
        if (!sharing) voice.state(data,latest.filter(r=>!blocked.has(r.id)));
        count = data.count;
        received=now; pace=data.pace || 0;
        report();
      }
      if (data.type === "voice") voice.ticket(data);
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
  const notice=get("social-status");
  let operation=0;
  async function roster(path,body) {
    const current=user, token=++operation;
    const valid=()=>token===operation && dialog.open && social.open && user===current && !socket;
    notice.textContent="Updating…";
    try {
      if (path) {
        const reply=await post(current,path,body);
        if (!valid()) return;
        if (path==="join") {
          if (reply.roamLatitude!=null) {
            if (!/^gpx-[a-f0-9]{32}$/.test(reply.world) || !/^[a-zA-Z0-9]{1,16}$/.test(reply.room) ||
              !Number.isFinite(reply.roamLatitude) || !Number.isFinite(reply.roamLongitude) || !Number.isFinite(reply.roamBearing)) throw Error("Invalid free roam invitation.");
            if (!confirm("Load your friend’s streets? The server receives nearby map tile addresses. You can choose whether to share your position after starting.")) return;
            notice.textContent="Loading streets…";
            try {await loadFriend(reply,valid);} catch {throw Error("Streets unavailable near this rider.");}
            if (valid()) dialog.close();
            return;
          }
          if (reply.world!==read().ride.world.id) throw Error("Start the matching course before joining.");
          get("code").value=reply.room;
          get("band").checked=reply.band;
          social.open=false;
          join.requestSubmit();
          return;
        }
      }
      const res=await api("/v1/social",{headers:{"X-Rider-ID":current.id}});
      if (!res.ok) throw Error("Could not load friends.");
      const {friends,rides}=await res.json();
      if (!valid()) return;
      notice.textContent=friends.length+" friends and requests · "+rides.length+" planned rides";
      function row(label) {
        const el=document.createElement("div"), span=document.createElement("span");
        el.className="row";
        span.textContent=label;
        el.append(span);
        return el;
      }
      function action(el,text,path,data) {
        const b=document.createElement("button");
        b.textContent=text;
        b.type="button";
        b.onclick=()=>{
          if (["Cancel ride","Remove","Join"].includes(text) && !confirm(text+" · "+el.firstChild.textContent+"?")) return;
          b.disabled=true;
          roster(path,data).finally(()=>{b.disabled=false;});
        };
        el.append(b);
      }
      get("friends").replaceChildren(...friends.map(f=>{
        const el=row("@"+f.username+" · "+(f.live ? f.liveWorld : f.status));
        if (f.status==="incoming") action(el,"Accept","friends",{username:f.username,action:"accept"});
        if (f.live && (f.liveRoam || read().ride.world.id===f.liveWorld)) action(el,"Join","join",{username:f.username});
        action(el,"Remove","friends",{username:f.username,action:f.status==="incoming"?"decline":"remove"});
        return el;
      }));
      get("events").replaceChildren(...rides.map(r=>{
        const el=row([r.title,new Date(r.startsAt*1000).toLocaleString(),r.routeName||r.world,r.rsvp].join(" · "));
        if (r.world===read().ride.world.id && r.startsAt*1000<=Date.now()+900000) action(el,"Join","join",{id:r.id});
        if (r.rsvp==="host") action(el,"Cancel ride","schedule",{action:"cancel",id:r.id});
        else {
          for (const rsvp of ["going","declined"]) if (r.rsvp!==rsvp)
            action(el,rsvp==="going"?"Going":"Decline","schedule",{action:"rsvp",id:r.id,rsvp});
        }
        return el;
      }));
    } catch (error) { if (valid()) notice.textContent=error.message; }
  }
  social.ontoggle=()=>{ if (social.open && !social.hidden) roster(); };
  for (const id of ["invite","schedule"]) get(id).onsubmit=async event=>{
    event.preventDefault();
    const button=get(id).querySelector("button");
    button.disabled=true;
    if (id==="invite") await roster("friends",{action:"request",username:get("friend").value.trim()});
    else await roster("schedule",{action:"create",world:read().ride.world.id,title:get("event-title").value,
      startsAt:Math.round(new Date(get("event-date").value).getTime()/1000),band:get("band").checked,
      invitees:get("guests").value.split(",").map(x=>x.trim()).filter(Boolean)});
    button.disabled=false;
  };
  get("leave").onclick = () => { leave(); dialog.close(); };
  get("close-group").onclick = () => dialog.close();
  dialog.onclose = () => request++;
  window.addEventListener("pagehide", leave);
  return {
    leave,
    mute: voice.leave,
    pace:now=>now-received<1500 ? pace : 0,
    nearby(ride, now) {
      const result = [];
      if (ride.scene.cells) {
        const scene=ride.scene;
        scene.markers=now-lastFix<3000 ? fixes.filter(p=>!blocked.has(p.id)) : [];
        for (const p of scene.markers) {
          const gap=Math.hypot(p.x-scene.route[0],p.z-scene.route[2]);
          if (gap<1 || gap>120) continue;
          const rider=latest.find(r=>r.id===p.id);
          result.push({gap,position:[p.x,scene.elevation(p.x,p.z),p.z],heading:p.heading,
            bike:rider?.bike,palette:rider?.palette,color:rider?.color,distance:rider?.distance || 0,turns:rider?.turns || 0});
        }
        return result;
      }
      const length = ride.scene.length;
      for (const rider of latest) {
        if (blocked.has(rider.id) || now-rider.at > 3000) continue;
        const seconds = Math.max(0, Math.min(.5, (now-rider.at)/1000));
        const distance = rider.distance + seconds*rider.speed;
        const d = distance - ride.distance;
        const gap = ride.world.track ? d : d - Math.round(d/length)*length;
        if (gap > -10 && gap < 120) result.push({gap, distance,speed:rider.speed,bike:rider.bike,palette:rider.palette, lane: -1.2 * Math.max(0, 1-Math.abs(gap)/3), color:rider.green ? 0x31c571 : rider.color, turns: rider.turns + seconds*rider.rpm/60});
      }
      return result;
    }
  };
}
