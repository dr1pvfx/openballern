import { account as signIn, signedIn, connected, post, protocols, request as api } from "./account.js";
import { preference, remember } from "./library.js";
import { media } from "./media.js";
const get = id => document.getElementById(id);
// Start moving out at seven metres and clear the other bike by two.
const pass = gap => Math.min(1,Math.max(0,(7-Math.abs(gap))/5));
// Start once per signed-in ride. Never auto-rejoin after an account switch,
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

export function room(read,loadFriend,colors,refreshMap) {
  const button = get("online");
  const dialog = get("group");
  const join = get("join");
  const account = get("account");
  const blocked = new Map();
  function showHidden() {
    get("hidden-riders").hidden=!blocked.size;
    get("hidden-list").replaceChildren(...Array.from(blocked,([id,name])=>{
      const button=document.createElement("button");
      button.textContent="Show "+name+" · "+id.slice(-6);
      button.onclick=()=>{
        blocked.delete(id);
        saveHidden();
      };
      return button;
    }));
  }
  function saveHidden() {
    remember("hiddenRiders",Array.from(blocked));
    showHidden();
    report();
  }
  const voice = media();
  let designSupport=false,sentColors=false;
  let pace=0, received=0, sharing=false, publicRide=false, roamJoin=false, fixes=[],lastFix=0;
  const social=get("social");
  let socket, user, timer, code, latest = [], count = 0, request = 0;
  button.hidden = !connected;
  button.disabled = true;

  // Keep the offer within reach while riding, even when the controls fade.
  const pacerButton = document.createElement("button");
  pacerButton.id = "pacer";
  pacerButton.type = "button";
  pacerButton.className = "course";
  pacerButton.hidden = true;
  pacerButton.style.maxWidth = "100%";
  pacerButton.style.textAlign = "left";
  const action = document.createElement("span");
  Object.assign(action.style,{flexShrink:0,whiteSpace:"nowrap",padding:"7px 10px",borderRadius:"6px",color:"var(--ink)"});
  const leader = document.createElement("strong");
  const details = document.createElement("small");
  details.style.margin = "2px 0 0";
  const info = document.createElement("span");
  info.append(leader,details);
  pacerButton.append(action,info);
  get("parked").before(pacerButton);

  // Selection is local to this socket and this particular group. A late
  // acknowledgement cannot start assistance after Leave or switch leaders.
  let pacer, pacerID;
  function showPacer(offer) {
    if (pacer && pacer.id !== offer?.id) pace = 0;
    pacer = offer;
    if (pacerID !== pacer?.id) pacerID = undefined;
    pacerButton.hidden = !pacer;
    if (!pacer) return;
    pacerButton.setAttribute("aria-pressed",String(!!pacerID));
    action.textContent = pacerID ? "Leave pacer" : "Join pacer";
    action.style.background = pacerID ? "#87fbea" : "var(--orange)";
    leader.textContent = pacer.name.replace(/^Bot · /,"");
    details.textContent = Math.round(pacer.speed*3.6)+" km/h · "+pacer.size+" bots";
    const gap = Math.round(pacer.gap);
    pacerButton.title = gap ? Math.abs(gap)+" m "+(gap>0 ? "ahead" : "behind") : "Alongside";
  }
  function currentPacer(now) {
    if (pacer && (now-received>=1500 || socket?.readyState!==WebSocket.OPEN)) showPacer();
    return pacer;
  }
  pacerButton.onclick = () => {
    if (!currentPacer(performance.now())) return;
    pacerID = pacerID ? undefined : pacer.id;
    pace = 0;
    showPacer(pacer);
  };

  function labelFor(rider) {
    return rider.name+" · "+rider.watts+" W"+(Number.isFinite(rider.range)?" · "+Math.round(rider.range)+" m":"");
  }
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
      rows.forEach((row,i) => { row.firstChild.textContent = labelFor(visible[i]); });
      return;
    }
    get("peers").replaceChildren(...visible.map(rider => {
      const row = document.createElement("div");
      row.className = "row";
      row.dataset.id = rider.id;
      const label = document.createElement("span");
      label.textContent = labelFor(rider);
      row.append(label);
      if (!rider.bot) {
        const cheer = document.createElement("button");
        cheer.textContent = "Cheer";
        cheer.onclick = () => {
          if (socket?.readyState === WebSocket.OPEN) socket.send(JSON.stringify({ type: "cheer", id: rider.id }));
        };
        row.append(cheer);
      }
      const hide = document.createElement("button");
      hide.textContent = "Hide";
      hide.onclick = () => {
        blocked.set(rider.id,rider.name);
        if (rider.id === pacer?.id) showPacer();
        if (!rider.bot) {
          get("standings").textContent=get("cheer").textContent="";
          voice.leave();
        }
        saveHidden();
      };
      row.append(hide);
      return row;
    }));
  }
  function leave() {
    voice.leave();
    showPacer();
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
    sharing=publicRide=roamJoin=false;
    if (read().ride) read().ride.scene.markers=[];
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
    if (currentPacer(performance.now()) && pacerID && !idle && !ride.plan?.test) fix.pacerID = pacerID;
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
    fix.friends=true;
    // Older servers reject unknown tick fields. Wait for this socket's
    // advertised capability before adding public map and route join data.
    if (publicRide) fix.publicRide=true;
    const degrees=angle=>(angle*180/Math.PI%360+360)%360;
    if (sharing) {
      const [x,,z]=ride.scene.route;
      fix.heading=degrees(ride.heading);
      if (ride.scene.cells) {
        Object.assign(fix,ride.scene.coordinates(x,z),{liveMap:true});
        if (roamJoin) fix.roamBearing=fix.heading;
      } else Object.assign(fix,{gridX:x,gridZ:z});
    } else {
      fix.liveMap=true;
      if (ride.world.track) {
        const index=7*Math.round(ride.position),route=ride.scene.route;
        Object.assign(fix,ride.scene.coordinates(route[index],route[index+2]));
        if (publicRide) fix.routeBearing=degrees(Math.atan2(route[index+3],-route[index+5]));
      }
    }
    socket.send(JSON.stringify({ type: "tick", ...fix, ...voice.tick(idle), soloSpeed:Math.min(45,ride.soloSpeed??ride.speed), distance: ride.courseDistance, speed: Math.min(45, ride.speed),
      watts: Math.min(4000, Math.round(watts)), rpm: Math.round(rpm), ascent: ride.ascent,
      paused: idle, bike:ride.bike, color:ride.color }));
  }
  function prepare(session) {
    user=session;
    blocked.clear();
    const hidden=preference("hiddenRiders");
    if (Array.isArray(hidden)) for (const row of hidden) {
      if (Array.isArray(row) && typeof row[0]==="string" && typeof row[1]==="string") blocked.set(row[0],row[1]);
    }
    showHidden();
    social.open=false;
    get("friends").replaceChildren();get("events").replaceChildren();
    get("social-status").textContent="";
    get("logout").hidden=false;
    const {ride}=read();
    account.textContent = user.name + " · " + ride.world.name;
    get("share-track").hidden=!ride.world.track;
    get("ranked").checked=get("band").checked=false;
    get("rank-option").hidden=!ride.sensor;
    get("code").value="";
    get("schedule").hidden=!!ride.world.roam;
    social.hidden=join.hidden=!!(ride.replay || ride.done);
    if (join.hidden) account.textContent+=" · Start a live ride to join friends.";
  }
  function start(invite) {
    const {ride}=read();
    if (!signedIn || ride.replay || ride.done) {
      if (!signedIn && !ride.replay) button.textContent="Join public ride";
      return;
    }
    prepare(signedIn);
    if (invite?.rider===user.id) {
      get("code").value=invite.room;
      get("band").checked=invite.band;
    }
    connect();
  }
  button.onclick = async () => {
    dialog.showModal();
    if (socket) {
      social.open=false;
      report();
      return;
    }
    const token = ++request;
    social.hidden=get("logout").hidden=join.hidden=true;
    account.textContent = "Checking sign-in…";
    try {
      const session = await signIn();
      if (token !== request) return;
      if (!session) { dialog.close(); return; }
      prepare(session);
      if (!join.hidden) connect();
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
    connect(true);
  };
  function connect(closeDialog=false) {
    if (!user || signedIn?.id!==user.id) return;
    const { ride, input } = read();
    if (ride.replay || ride.done) return;
    const ranked=get("ranked").checked && !get("rank-option").hidden;
    if (ranked && (!ride.sensor || !input)) {
      account.textContent="Wait for fresh bike power and cadence before entering the measured class.";
      return;
    }
    if (socket) leave();
    code = get("code").value.toUpperCase();
    sharing=!!ride.world.roam;
    const band = get("band").checked;
    const url = new URL("/v1/ride", location.href);
    url.protocol = location.protocol === "https:" ? "wss:" : "ws:";
    url.search = new URLSearchParams({ world: ride.scene.roomWorld || ride.world.id, demo: ranked ? "0" : "1", room: code,
      band:Number(band),friends:1,
      ...(sharing ? {space:ride.scene.cells?"atlas":"grid"} : {}) });
    social.open=false;
    const connection = new WebSocket(url, protocols(user.id,ranked));
    socket = connection;
    get("leave").hidden = !code;
    report();
    connection.onopen = () => {
      if (socket !== connection) return;
      if (ranked && connection.protocol!==protocols(user.id,true)[0]) { leave(); return; }
      ride.ranked=ranked;
      tick();
      timer = setInterval(tick, 250);
      if (closeDialog && dialog.open) dialog.close();
    };
    connection.onmessage = event => {
      if (socket !== connection) return;
      const data = JSON.parse(event.data);
      if (!ride.world.track && !sharing && data.type==="map" && Array.isArray(data.course)) {
        lastFix=performance.now();
        fixes=data.course.filter(p=>p.id!==user.id && Number.isFinite(p.distance) && p.distance>=0).slice(0,512).map(p=>{
          const i=7*Math.round(p.distance%ride.scene.length);
          return {id:p.id,x:ride.scene.route[i],z:ride.scene.route[i+2]};
        });
      }
      if ((ride.world.track || sharing && ride.scene.cells) && data.type==="map" && Array.isArray(data.locations)) {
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
      if (sharing && !ride.scene.cells && data.type==="map" && Array.isArray(data.grid)) {
        lastFix=performance.now();
        fixes=data.grid.filter(p=>p.id!==user.id && Number.isFinite(p.x) && Number.isFinite(p.z) &&
          Math.abs(p.x)<=1e7 && Math.abs(p.z)<=1e7).slice(0,512);
      }
      // Paused rides have no animation loop, but their maps are still live.
      if (data.type==="map" && read().paused) refreshMap();
      if (data.type === "state") {
        publicRide=data.publicRide===true;
        roamJoin=data.roamJoin===true;
        designSupport=data.designs===true;
        get("share-design").hidden=!designSupport;
        get("standings").textContent=data.best>0 && (!blocked.size || data.leaderID && !blocked.has(data.leaderID)) ?
          "Sprint · "+data.leader+" · "+data.best.toFixed(2)+" s"+(data.last>0?" · Yours "+data.last.toFixed(2)+" s":"") : "";
        const now = performance.now();
        const previous = latest;
        latest = data.riders.map(rider => {
          const old = previous.find(value => value.id === rider.id);
          const turns = old ? old.turns + (now-old.at)*old.rpm/60000 : 0;
          const palette=rider.design===undefined && old?.bike===rider.bike ? old?.palette : appearance(rider.design,rider.bike,colors);
          const point=sharing && (ride.scene.cells ? ride.scene.project(rider.latitude,rider.longitude) : {x:rider.x,z:rider.z});
          const d=Math.abs(ride.courseDistance-rider.distance), length=ride.scene.length;
          const range=sharing ? rider.range : ride.world.track ? d : Math.abs(d-length*Math.round(d/length));
          const lateral=sharing ? (point.x-ride.scene.route[0])*Math.cos(ride.heading)+
            (point.z-ride.scene.route[2])*Math.sin(ride.heading) : -1.2*Math.max(0,1-range/3);
          const pan=Number.isFinite(lateral) ? Math.min(1,Math.max(-1,lateral/Math.max(2,range))) : 0;
          return { ...rider, range, pan, at:now, turns, palette,point,prior:old?.point,interval:old ? Math.min(500,now-old.at) : 0 };
        });
        voice.state(data,latest.filter(r=>!r.bot && !blocked.has(r.id)));
        count = data.count;
        currentPacer(now);
        const offer = data.pacer;
        const eligible = !band && !code && !sharing && !ride.world.track && !ride.plan?.test &&
          offer && typeof offer.id==="string" && /^bot-[a-zA-Z0-9_-]{1,28}$/.test(offer.id) &&
          typeof offer.name==="string" && Number.isFinite(offer.gap) &&
          Number.isFinite(offer.speed) && offer.speed>0 && offer.speed<=45 && Number.isInteger(offer.size) && offer.size>0 &&
          !blocked.has(offer.id) && latest.some(r=>r.id===offer.id && r.bot && r.pacer);
        showPacer(eligible ? offer : undefined);
        received=now;
        const following = pacerID && pacer.joined===true;
        pace = (band || following) && Number.isFinite(data.pace) ? data.pace : 0;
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
  }
  const notice=get("social-status");
  let operation=0;
  async function roster(path,body) {
    const current=user, connection=socket, token=++operation;
    const valid=()=>token===operation && dialog.open && social.open && user===current && socket===connection;
    notice.textContent="Updating…";
    try {
      if (path) {
        const reply=await post(current,path,body);
        if (!valid()) return;
        if (path==="join") {
          if (typeof reply.room!=="string" || !/^[A-Z0-9]{0,16}$/.test(reply.room) ||
              !Number.isFinite(reply.distance) || reply.distance<0 || reply.distance>1e7) throw Error("Invalid ride invitation.");
          notice.textContent="Loading your friend’s ride…";
          if (!await loadFriend({...reply,rider:current.id},valid)) {
            if (valid()) notice.textContent="Choose a friend to join.";
            return;
          }
          if (valid()) dialog.close();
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
        if (f.live && f.status==="friend") action(el,"Join","join",f.liveEvent ? {id:f.liveEvent} : {username:f.username});
        action(el,"Remove","friends",{username:f.username,action:f.status==="incoming"?"decline":"remove"});
        return el;
      }));
      get("events").replaceChildren(...rides.map(r=>{
        const el=row([r.title,new Date(r.startsAt*1000).toLocaleString(),r.routeName||r.world,r.rsvp].join(" · "));
        if (r.startsAt*1000<=Date.now()+900000) action(el,"Join","join",{id:r.id});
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
  get("leave").onclick = () => {
    get("code").value="";
    get("band").checked=false;
    get("ranked").checked=false;
    connect(true);
  };
  get("close-group").onclick = () => dialog.close();
  dialog.onclose = () => request++;
  window.addEventListener("pagehide", leave);
  return {
    leave, start,
    mute: voice.leave,
    talkEnabled:voice.talkEnabled, controllerTalk:voice.controllerTalk,
    pace(now) {
      if (currentPacer(now)) {
        const {ride, paused, input} = read();
        if (!pacerID || paused || document.hidden || ride.done || ride.plan?.test || (ride.sensor && !input)) return 0;
      }
      return now-received<1500 ? pace : 0;
    },
    nearby(ride, now) {
      const result = [];
      if (ride.world.roam) {
        const scene=ride.scene;
        const markers=new Map();
        if (now-lastFix<3000) for (const fix of fixes) {
          if (!blocked.has(fix.id)) markers.set(fix.id,fix);
        }
        for (const rider of latest) {
          if (blocked.has(rider.id) || now-rider.at>1500 || !rider.point || !Number.isFinite(rider.heading)) continue;
          let {x,z}=rider.point;
          if (!Number.isFinite(x) || !Number.isFinite(z)) continue;
          const heading=rider.heading*Math.PI/180;
          const seconds=Math.max(0,Math.min(.4,(now-rider.at)/1000));
          // Smooth the correction between predictions, without interpolating
          // across teleports or allowing stale peers to keep moving.
          const prev=rider.prior,step=rider.speed*rider.interval/1000;
          if (prev && rider.interval>0 && Math.hypot(x-prev.x,z-prev.z)<20) {
            const blend=Math.max(0,1-1000*seconds/rider.interval);
            x+=(prev.x+Math.sin(heading)*step-x)*blend;
            z+=(prev.z-Math.cos(heading)*step-z)*blend;
          }
          x+=Math.sin(heading)*seconds*rider.speed;
          z-=Math.cos(heading)*seconds*rider.speed;
          markers.set(rider.id,{x,z});
          const dx=x-scene.route[0],dz=z-scene.route[2],range=Math.hypot(dx,dz);
          if (range>120) continue;
          const gap=dx*Math.sin(ride.heading)-dz*Math.cos(ride.heading);
          const lane=dx*Math.cos(ride.heading)+dz*Math.sin(ride.heading);
          const offset=(rider.id<user.id?-1:1)*Math.max(0,1-range/3);
          result.push({gap,lane,position:[x+offset*Math.cos(heading),scene.elevation?.(x,z)??0,z+offset*Math.sin(heading)],heading,
            bike:rider.bike,palette:rider.palette,color:rider.color,speed:rider.speed,
            distance:rider.distance+rider.speed*seconds,turns:rider.turns+seconds*rider.rpm/60});
        }
        // Keep legacy map-only riders visible without assigning voice or draft.
        for (const fix of markers.values()) {
          if (fix.id && scene.cells && Math.hypot(fix.x-scene.route[0],fix.z-scene.route[2])<120)
            result.push({gap:0,position:[fix.x,scene.elevation(fix.x,fix.z),fix.z],heading:fix.heading??0,distance:0,turns:0});
        }
        scene.markers=Array.from(markers.values());
        return result;
      }
      const length = ride.scene.length;
      const bots = [];
      const mapVisible=!get("course-map").hasAttribute("hidden");
      const markers=new Map();
      if (mapVisible && now-lastFix<3000) for (const fix of fixes) if (!blocked.has(fix.id)) markers.set(fix.id,fix);
      for (const rider of latest) {
        if (blocked.has(rider.id) || now-rider.at > 3000) continue;
        const seconds = Math.max(0, Math.min(.5, (now-rider.at)/1000));
        const distance = rider.distance + seconds*rider.speed;
        if (mapVisible && !rider.bot) {
          const i=7*Math.round(ride.world.track ? Math.min(length,distance) : distance%length);
          markers.set(rider.id,{x:ride.scene.route[i],z:ride.scene.route[i+2]});
        }
        const d = distance - ride.courseDistance;
        const gap = ride.world.track ? d : d - Math.round(d/length)*length;
        if (!(gap > -10 && gap < 120)) continue;
        const peer = {gap, distance, speed:rider.speed, bike:rider.bike, palette:rider.palette,
          lane:-1.2*Math.max(0,1-Math.abs(gap)/3), color:rider.green ? 0x31c571 : rider.color,
          turns:rider.turns + seconds*rider.rpm/60};
        // Simulated riders use the same no-draft rule as lap ghosts.
        if (rider.bot) bots.push({...peer, id:rider.id, ghost:true});
        else result.push(peer);
      }
      // Real riders keep their line. Give each bot a stable passing order
      // so they don't swap lanes when the server reorders nearby riders.
      bots.sort((a,b)=>a.id.localeCompare(b.id));
      for (const bot of bots) {
        bot.lane = -1.1*pass(bot.gap);
        for (const other of result) {
          bot.lane = Math.min(bot.lane,(other.lane-1.1)*pass(bot.gap-other.gap));
        }
        bot.lane = Math.max(-3.3,bot.lane);
        result.push(bot);
      }
      ride.scene.markers=mapVisible ? Array.from(markers.values()) : [];
      return result;
    }
  };
}
