import { accountEvents, desktop, request, signedIn } from "./account.js";
import { clock, recordCareer, awardsFor } from "./session.js";

const get = id=>document.getElementById(id);
const key = "openballern.rides.v1";
const fields = ["time","started","distance","routeOffset","ascent","speed","turns","points","joules","peak","index","blockTime","bias",
  "best","gear","lapStart","laps","reports","lastSprint","skipped","id","saved","erg","setpoint","heading","lastDrinkBreak","workoutStats"];
let goal, book, awards=[], unlocks=[], data = {}, saving = Promise.resolve();
const warning = () => { get("storage").textContent="Device storage unavailable. Export your ride before leaving."; };

function write() {
  if (!book) {warning();return Promise.resolve(false);}
  book.riders[book.active].data=data;
  const value = JSON.stringify(book);
  saving = saving.then(async () => {
    if (desktop) {
      const res = await request("/library",{method:"PUT",body:value});
      if (!res.ok) throw Error();
    } else localStorage.setItem(key,value);
    return true;
  }).catch(()=>{ warning(); return false; });
  return saving;
}
function level(distance) {
  const anchors = [[1,0],[2,10],[5,46],[10,150],[15,350],[20,650],[30,1800],[40,3500],[50,6000],
    [60,9000],[70,13000],[80,17600],[90,23300],[100,30000]];
  for (let i=1;i<anchors.length;i++) {
    const [a,x]=anchors[i-1],[b,y]=anchors[i];
    for (let n=a+1;n<=b;n++) if (distance<1000*Math.round(x+(y-x)*(n-a)/(b-a))) return n-1;
  }
  return 100;
}
export function riderLevel() {return level(data.career?.distance||0);}
export function preference(key) {return data[key];}
export function remember(key,value) {
  data[key]=value;
  return write();
}

const uuid = /^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$/i;
const validID = id => typeof id === "string" && uuid.test(id);

// Custom workouts are account records, separate from the optional bookmark
// link. Never copy them into another rider's device storage or adopt a stale
// response after a sign-out, a different session or a newer save.
export function companionWorkouts(changed, visible) {
  const rider = data;
  let owner = signedIn?.id, revision = 0, pending, current = [];
  function replace(user, workouts) {
    if (rider !== data || !user || user !== signedIn) return;
    const seen = new Set();
    if (!Array.isArray(workouts) || workouts.length > 100) throw Error();
    const next = workouts.map(({id, name, blocks}) => {
      if (!validID(id) || seen.has(id.toLowerCase()) || typeof name !== "string" || !name.trim() ||
          !Array.isArray(blocks) || !blocks.length || blocks.length > 100) throw Error();
      seen.add(id.toLowerCase());
      const clean = blocks.map(({name, seconds, percent, absolute}) => {
        if (typeof name !== "string" || !Number.isInteger(seconds) || seconds < 5 || seconds > 10800 ||
            typeof absolute !== "boolean" || !Number.isInteger(percent) ||
            (absolute ? percent < 30 || percent > 800 : percent < 20 || percent > 250)) throw Error();
        return {name, seconds, percent, absolute};
      });
      return {id:id.toLowerCase(), name, blocks:clean};
    });
    revision++;
    pending = null;
    current = next;
    changed(current, "");
  }
  async function refresh() {
    const user = signedIn;
    if (!user || rider !== data || pending === user) return;
    pending = user;
    const token = ++revision;
    const active = () => token === revision && rider === data && signedIn === user;
    try {
      const res = await request("/v1/companion", {headers:{"X-Rider-ID":user.id}, signal:AbortSignal.timeout(10000)});
      if (!active()) return;
      if ([401,403,409].includes(res.status)) current = [];
      if (!res.ok) throw Error();
      const library = await res.json();
      if (active()) replace(user, library.workouts);
    } catch {
      if (active()) changed(current, "Could not refresh Companion workouts.");
    } finally {
      if (active()) pending = null;
    }
  }
  accountEvents.addEventListener("change", () => {
    if (rider !== data) return;
    if (owner !== signedIn?.id) {
      owner = signedIn?.id;
      current = [];
      changed(current, "");
    }
    if (visible()) refresh();
  });
  return {refresh, replace};
}

// Each local rider can link one Companion account. Only explicit changes
// since the last acknowledgement travel back, never an old offline snapshot.
export function workoutBookmarks(training, changed) {
  const rider = data;
  // Use catalogue casing on device. Never upload custom workouts, winter
  // slots or IDs this client doesn't recognize.
  const catalogue = new Map();
  for (const {libraryID} of training) if (validID(libraryID)) catalogue.set(libraryID.toLowerCase(), libraryID);
  const known = id => validID(id) && catalogue.get(id.toLowerCase());
  const bookmarks = ids => new Set(Array.isArray(ids) ? ids.map(known).filter(Boolean) : []);
  // The launcher uses a fresh loopback port each run and a fixed upstream.
  const server = desktop ? "https://ballern.finn.wtf" : location.origin;
  let editing = Promise.resolve(), generation = 0, running = false, again = false;
  const matches = () => rider === data && signedIn && rider.workoutSync?.accountID === signedIn.id &&
    rider.workoutSync.server === server;
  function report(message = "") {
    if (rider !== data) return;
    const linked = !!rider.workoutSync;
    if (!linked && running) message = "";
    else if (linked && !matches()) message = "Sync paused. Sign in to this rider’s linked Companion account.";
    changed({saved:bookmarks(rider.savedWorkoutIDs), linked, busy:running && !!matches(), message});
  }

  // Serialize only device writes. An edit never waits for a network request.
  function edit(update) {
    editing = editing.then(async () => {
      if (rider !== data) return false;
      const previous = {savedWorkoutIDs:rider.savedWorkoutIDs, workoutSync:rider.workoutSync};
      const saved = bookmarks(rider.savedWorkoutIDs);
      if (!update(saved, rider.workoutSync)) return false;
      rider.savedWorkoutIDs = [...saved];
      if (await write()) return rider === data;
      Object.assign(rider, previous);
      report("Could not update My Workouts on this device. Try again.");
      return false;
    });
    return editing;
  }
  async function save(id, wanted) {
    id = known(id);
    if (!id) return false;
    const ok = await edit((saved, link) => {
      if (wanted) saved.add(id);
      else saved.delete(id);
      if (link) rider.workoutSync = {...link, pending:{...link.pending, [id]:wanted}};
      return true;
    });
    if (ok) refresh();
    return ok;
  }
  async function connect(user) {
    const ok = await edit((saved, link) => {
      if (link || !user?.id || user !== signedIn) return false;
      generation++;
      const pending = Object.fromEntries([...saved].map(id => [id, true]));
      rider.workoutSync = {server, accountID:user.id, pending};
      return true;
    });
    if (ok) await refresh();
    return ok;
  }
  async function disconnect() {
    const ok = await edit(() => {
      generation++;
      delete rider.workoutSync;
      return true;
    });
    if (ok) report();
    return ok;
  }

  async function exchange() {
    const user = signedIn, version = generation;
    const current = () => matches() && version === generation && user === signedIn;
    const {accountID, pending} = rider.workoutSync;
    const sent = Object.fromEntries(Object.entries(pending).filter(([id]) => known(id)));
    const add = [], remove = [];
    for (const [id, wanted] of Object.entries(sent)) (wanted ? add : remove).push(id.toLowerCase());
    const options = {headers:{"X-Rider-ID":accountID}, signal:AbortSignal.timeout(10000)};
    if (add.length || remove.length) {
      options.method = "POST";
      options.headers["Content-Type"] = "application/json";
      options.body = JSON.stringify({accountID, add, remove});
    }
    const response = await request("/v1/companion/bookmarks", options);
    if (!response.ok) throw Error();
    const result = await response.json();
    if (!current()) return;
    if (result.accountID !== accountID || !Array.isArray(result.ids) || !result.ids.every(validID)) throw Error();
    const remote = bookmarks(result.ids);
    if (Object.entries(sent).some(([id, wanted]) => remote.has(id) !== wanted)) throw Error();

    if (Object.keys(sent).length === 0 && !Object.keys(rider.workoutSync.pending).length) {
      const saved = bookmarks(rider.savedWorkoutIDs);
      if (saved.size === remote.size && [...saved].every(id => remote.has(id))) return true;
    }
    return edit((saved, link) => {
      if (!current()) return false;
      const pending = {...link.pending};
      // Reapply edits made while awaiting Companion, including reversals.
      for (const [id, wanted] of Object.entries(pending)) {
        if (sent[id] === wanted) delete pending[id];
        else if (wanted && known(id)) remote.add(id);
        else remote.delete(id);
      }
      saved.clear();
      for (const id of remote) saved.add(id);
      rider.workoutSync = {...link, pending};
      return true;
    });
  }
  async function refresh() {
    if (running) { again = true; report("Syncing My Workouts…"); return; }
    running = true;
    let message;
    do {
      again = false;
      await editing;
      if (!matches()) break;
      report("Syncing My Workouts…");
      try {
        message = await exchange() ? "My Workouts synced with Companion." : "Could not update My Workouts on this device.";
      } catch {
        message = "Saved on this device. Could not sync with Companion. Try again later.";
      }
    } while (again);
    running = false;
    report(rider.workoutSync ? message : "");
  }
  accountEvents.addEventListener("change", refresh);
  window.addEventListener("online", refresh);
  report();
  return {save, connect, disconnect, refresh};
}

export function mission(ride) {
  if (!goal) return;
  let value=goal.value;
  if (data.enabled && ride?.sensor && !ride.recorded) {
    if (goal.id==="week.time") value+=ride.time/60;
    if (goal.id.startsWith("hours.") || goal.id==="month.time") value+=ride.time/3600;
    if (goal.id.startsWith("km.") || goal.id==="week.coast") value+=ride.distance/1000;
    if (goal.id.startsWith("climb.") || goal.id==="month.climb") value+=ride.ascent;
  }
  const text=goal.name+" · "+(goal.earned?"Complete":Math.floor(value*10)/10+" / "+goal.target+" "+goal.unit);
  if (get("mission").textContent!==text) get("mission").textContent=text;
}

function display() {
  const list = data.history || [];
  const {distance=0,ascent=0,seconds=0,count=0}=data.career || {};
  get("career").textContent="Level "+level(distance)+" · "+count+" measured rides · "+(distance/1000).toFixed(1)+" km · "+Math.round(ascent)+" m up · "+clock(seconds);
  const c=data.career || {};
  get("achievements").hidden=!count && !unlocks.length;
  get("career").textContent+=" · "+(c.xp||0)+" XP";
  const current=level(distance);
  const next=unlocks.findIndex((items,i)=>i>=current && items.length);
  if (next>=0) get("career").textContent+=" · Next at level "+(next+1)+" · "+unlocks[next].join(", ");
  get("level-rewards").replaceChildren(...unlocks.flatMap((items,i)=>{
    if (!items.length) return [];
    const row=document.createElement("div");
    row.className=i<current ? "earned" : "locked";
    row.textContent=(i<current?"✓ ":"")+"Level "+(i+1)+" · "+items.join(", ");
    return [row];
  }));
  get("records").textContent="Records · "+Math.round(c.peak||0)+" W · "+((c.longest||0)/1000).toFixed(2)+" km · "+
    Math.round(c.mostClimb||0)+" m up · "+clock(c.duration||0);
  const badges=awardsFor(awards,c);
  const pin=badges.find(a=>a.id===data.pin && a.earned);
  if (pin) get("career").textContent+=" · "+pin.name;
  goal=badges.find(a=>a.id===data.goal);
  get("mission").hidden=!goal;
  mission();
  get("awards").replaceChildren(...badges.map(a=>{
    const row=document.createElement("div"),name=document.createElement("strong"),detail=document.createElement("small");
    name.textContent=(a.earned?"✓ ":"")+a.name;
    const n=Math.floor(a.value*10)/10;
    detail.textContent=[a.period,n+" / "+a.target+" "+a.unit,a.xp ? a.xp+" XP" : ""].filter(Boolean).join(" · ");
    row.title=a.detail;
    const action=document.createElement("button"),key=a.earned?"pin":"goal";
    action.type="button";
    action.textContent=data[key]===a.id ? "Remove" : a.earned ? "Pin" : "Track";
    action.onclick=()=>{remember(key,data[key]===a.id ? null : a.id);display();};
    row.append(name,detail,action);
    return row;
  }));
  get("history").replaceChildren(...list.map(row=>{
    const item=document.createElement("div");
    item.textContent=new Date(row.date).toLocaleDateString()+" · "+row.name+" · "+clock(row.time)+" · "+row.avg+" W";
    return item;
  }));
  get("recover").hidden = !data.resume;
  if (data.resume) get("recover").textContent="Resume "+data.resume.name+" · "+clock(data.resume.state.time);
  get("remember").checked=!!data.enabled;
}
export async function library(catalog,canSwitch) {
  awards=catalog.awards || [];
  unlocks=catalog.unlocks || [];
  try {
    if (desktop) {
      const res=await request("/library");
      if (!res.ok) throw Error();
      data=await res.json();
    } else data=JSON.parse(localStorage.getItem(key)||"{}");
    book=data.version===2 ? data : {version:2,active:0,riders:[{name:"Rider 1",data}]};
    data=book.riders[book.active].data;
    const riders=get("riders");
    for (const [i,rider] of book.riders.entries()) riders.add(new Option(rider.name,String(i)));
    riders.selectedIndex=book.active;
    async function change(index) {
      if (!canSwitch()) {riders.selectedIndex=book.active;return;}
      const old=book.active;
      book.active=index;
      const previous=data;
      data=book.riders[index].data;
      if (await write()) location.reload();
      else {book.active=riders.selectedIndex=old;data=previous;}
    }
    riders.onchange=()=>change(riders.selectedIndex);
    get("create-rider").onclick=async()=>{
      const name=get("new-rider").value.trim();
      if (!name || book.riders.some(r=>r.name===name) || book.riders.length>=12) {
        get("storage").textContent="Choose a unique name. This library holds up to 12 riders.";
        return;
      }
      book.riders.push({name,data:{}});
      riders.add(new Option(name,String(book.riders.length-1)));
      await write();
    };
    display();
  } catch { book=null;data={};warning(); }
  get("remember").onchange=async e=>{
    data.enabled=e.target.checked;
    if (!data.enabled) delete data.resume;
    display();
    await write();
  };
  get("clear-library").onclick=async()=>{
    if (!confirm("Clear records, looks, recovery, trainer settings and workouts for this local rider?")) return;
    data={};
    if (await write()) location.reload();
  };
  return data.workouts || [];
}
export function recovery() { return data.resume; }

export async function storePlan(plan) {
  data.workouts=[plan,...(data.workouts||[]).filter(p=>p.name!==plan.name)].slice(0,100);
  if (!await write()) throw Error();
}
export function checkpoint(ride,complete=false) {
  if (!data.enabled || !ride.sensor || !ride.points.length || ride.recorded) return;
  if (complete) {
    ride.recorded=true;
    saveBest(ride);
    if (data.resume?.state.id===ride.id) delete data.resume;
    const c=data.career??={distance:0,ascent:0,seconds:0,count:0};
    const before=riderLevel();
    const previous={longest:c.longest,mostClimb:c.mostClimb,duration:c.duration,peak:c.peak};
    ride.rewards=recordCareer(c,ride,awards);
    if (ride.rewards) {
      ride.rewards.unlocks=unlocks.slice(before,riderLevel()).flat();
      ride.rewards.records=Object.entries({longest:"Distance",mostClimb:"Climbing",duration:"Time",peak:"Power"})
        .filter(([key])=>previous[key]!=null && c[key]>previous[key]).map(([,name])=>name);
    }
    data.history=[{date:ride.started,name:ride.world.name,time:ride.time,avg:ride.average},...(data.history||[])].slice(0,100);
  } else {
    if (ride.scene.terrain) return;
    const state=Object.fromEntries(fields.map(k=>[k,ride[k]]));
    state.pulseOffset=ride.pulse.offset;
    const {plan,thresholdHR,weight,ftp,model,fit,jersey,paint,custom,weeklyMinutes,ghost,traffic,bikeKg,cda,crr,tuned,inertia,efficiency,design,art}=ride.options;
    data.resume={world:ride.world.id,name:ride.world.name,state,
      config:{plan,thresholdHR,weight,ftp,model,fit,jersey,paint,custom,weeklyMinutes,ghost,traffic,bikeKg,cda,crr,tuned,inertia,efficiency,design,art}, pose:ride.world.roam ? [...ride.scene.route.slice(0,7)] : null};
  }
  display();
  write();
}
export function restore(ride,record) {
  for (const k of fields) if (Object.hasOwn(record.state,k)) ride[k]=record.state[k];
  if (record.pose && ride.world.roam) ride.scene.route.set(record.pose);
  const offset = record.state.pulseOffset;
  if (Number.isInteger(offset)) ride.pulse.offset = Math.max(-Math.floor(ride.ftp / 10), Math.min(0, offset));
  ride.assessment.interrupted=true;
  ride.speed=ride.soloSpeed=0;
}

// Keep one compact, distance-indexed best lap for each built-in world.
function saveBest(ride) {
  if (!ride.laps.length || ride.world.track || ride.world.roam) return;
  const time=Math.min(...ride.laps);
  const ghosts=data.ghosts??={};
  if (ghosts[ride.world.id]?.time<=time) return;
  const lap=ride.laps.indexOf(time), length=ride.scene.length;
  // lapStart includes any partial first lap when joining a friend.
  const start=ride.lapStart-ride.laps.slice(lap).reduce((a,b)=>a+b,0);
  let i=Math.max(0,Math.floor(start));
  const marks=[[0,0]];
  for (let d=40;d<length;d+=40) {
    const position=d+lap*length+(ride.routeOffset ? length-ride.routeOffset : 0);
    while (i<ride.points.length && Number(ride.points[i][4])<position) i++;
    if (i>=ride.points.length) return;
    const before=Number(ride.points[i-1]?.[4]||0);
    const at=i+(position-before)/Math.max(.01,Number(ride.points[i][4])-before)-start;
    marks.push([at,ride.points[i][2]]);
  }
  marks.push([time,marks.at(-1)[1]]);
  ghosts[ride.world.id]={marks,time};
}
export function ghostPose(ride) {
  if (ride.replay || (ride.routeOffset && !ride.lapStart) || !ride.options.ghost || !data.enabled) return null;
  const best=data.ghosts?.[ride.world.id];
  const elapsed=ride.time-ride.lapStart;
  if (!best || elapsed<0 || elapsed>=best.time) return null;
  let a=0,b=best.marks.length-1;
  while (b-a>1) {
    const mid=(a+b)>>1;
    if (best.marks[mid][0]<elapsed) a=mid;
    else b=mid;
  }
  const time=best.marks[a][0];
  const distance=40*(a+(elapsed-time)/Math.max(.001,best.marks[b][0]-time));
  const gap=distance-ride.position;
  if (gap < -10 || gap>120) return null;
  return {gap,distance,lane:-1.1,color:0xbbf6ff,turns:distance/6,ghost:true};
}
