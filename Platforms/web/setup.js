import { connected, account, request, post } from "./account.js";
import { readTrack, district, streetScene } from "./routes.js";
import { recovery, storePlan } from "./library.js";
import { clock, targetFor } from "./session.js";

const get = id => document.getElementById(id);
const svg = (name, attrs) => {
  const shape = document.createElementNS("http://www.w3.org/2000/svg", name);
  for (const [key, value] of Object.entries(attrs)) shape.setAttribute(key, value);
  return shape;
};

export function setup({ worlds, plans, bikes }, start, local) {
  const dialog = get("setup");
  const mode = get("plan");
  const form = get("settings");
  const chart = get("chart");
  const blocks = get("blocks");
  const duration = plan => plan.blocks.reduce((sum, block) => sum + block.seconds, 0);
  let selected = 0;
  let imported = [];
  let generation = 0;
  let extra = null, owner;
  const tracks = get("tracks"), info = get("route-info");
  const routes = new Map();
  function use(scene) {
    extra=scene;
    get("roam").setAttribute("aria-pressed",!!scene?.world.roam);
    tracks.value=scene?.world.id||"";
    info.textContent=scene?.world.roam ? "Free roam · Steer with A / D or touch. Hold B to brake." :
      scene ? scene.world.name+" · "+(scene.length/1000).toFixed(2)+" km · "+scene.world.ascent+" m up" : "";
    [...get("worlds").children].forEach((el,i)=>el.setAttribute("aria-pressed",!extra && selected===i));
    mode.querySelector('[value=replay]').disabled=!!extra;
    if (extra && mode.value==="replay") {mode.value="free";preview();}
  }
  async function addTrack(source,name,token) {
    const scene=await readTrack(source,name);
    if (token!==generation) return;
    if (!routes.has(scene.world.id)) {
      if (routes.size>=4) throw Error("Reload before importing more than four tracks.");
      tracks.add(new Option(scene.world.name,scene.world.id));
    }
    routes.set(scene.world.id,scene);
    tracks.hidden=false;
    use(scene);
  }
  get("roam").onclick=()=>{generation++;use(extra?.world.roam ? null : district());};
  get("open-track").onclick=()=>get("track-file").click();
  get("track-file").onchange=async e=>{
    const file=e.target.files[0];
    e.target.value="";
    if (!file) return;
    const token=++generation;
    try {
      if (file.size>8*1024*1024) throw Error("Choose a GPX file up to 8 MiB.");
      await addTrack(await file.text(),file.name.replace(/\.gpx$/i,""),token);
    } catch (error) { info.textContent=error.message; }
  };
  tracks.add(new Option("Choose a route",""));
  tracks.onchange=async()=>{
    const id=tracks.value, token=++generation;
    if (!id.startsWith("remote:")) { use(routes.get(id)); return; }
    info.textContent="Loading Companion route…";
    try {
      const res=await request("/v1/companion/routes/"+id.slice(7),{headers:{"X-Rider-ID":owner}});
      if (!res.ok) throw Error();
      const route=await res.json();
      await addTrack(route.gpx,route.name,token);
    } catch { info.textContent="Unable to load this Companion route."; }
  };

  const classic=get("classic"), atlasMessage=get("atlas-message");
  get("atlas").hidden=!connected;
  const publicFile=path=>request("/v1/"+path,{credentials:"omit",signal:AbortSignal.timeout(10000)});
  get("classics").onclick=async()=>{
    atlasMessage.textContent="Loading…";
    try {
      const res=await publicFile("atlas-classics");
      if (!res.ok) throw Error();
      const items=await res.json();
      classic.replaceChildren(new Option("Select a route",""));
      for (const item of items.slice(0,256)) {
        if (/^[a-z0-9-]{1,60}$/.test(item.id)) classic.add(new Option(item.name+" · "+item.country,item.id));
      }
      classic.hidden=classic.options.length===1;
      atlasMessage.textContent=classic.hidden?"No featured routes available.":"";
    } catch {atlasMessage.textContent="Featured routes unavailable. Try a local GPX.";}
  };
  classic.onchange=async()=>{
    if (!classic.value) return;
    const token=++generation;
    try {
      const res=await publicFile("atlas-classics/"+classic.value);
      if (!res.ok) throw Error();
      await addTrack(await res.text(),classic.selectedOptions[0].textContent,token);
      if (token===generation) extra.world.credit="© OpenStreetMap contributors · FOSSGIS · Mapzen";
    } catch {atlasMessage.textContent="Unable to load this route.";}
  };
  get("streets").onclick=async()=>{
    const lat=get("lat").valueAsNumber,lon=get("lon").valueAsNumber;
    if (!(Math.abs(lat)<=85 && Math.abs(lon)<180)) {atlasMessage.textContent="Enter a valid latitude and longitude.";return;}
    const token=++generation;
    atlasMessage.textContent="Looking up streets…";
    try {
      const scene=await streetScene(lat,lon,publicFile);
      if (token!==generation) return;
      use(scene);
      atlasMessage.textContent="Loaded one map tile. Turn back at its edges.";
    } catch {atlasMessage.textContent="No street coverage for this start. Try another location or offline free roam.";}
  };

  function select(index) {
    generation++;
    selected = index;
    use(null);
  }
  worlds.forEach((world, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.id = world.id;
    button.textContent = world.name;
    const info = document.createElement("span");
    info.textContent = world.length / 1000 + " km · " + world.ascent + " m up";
    button.append(info);
    button.onclick = () => select(index);
    get("worlds").append(button);
  });

  const model = get("model");
  bikes.forEach((bike,i) => model.add(new Option(bike.name,String(i))));
  const selectBike = () => {
    const bike=bikes[model.selectedIndex];
    get("bike-name").textContent=bike.name;
    get("paint").value=bike.paint || "#244587";
  };
  model.onchange = selectBike;
  selectBike();

  mode.add(new Option("Free ride", "free"));
  for (const [i, plan] of plans.entries()) {
    mode.add(new Option(plan.name + " · " + clock(duration(plan)), String(i)));
  }
  mode.add(new Option("Build a workout", "custom"));
  mode.add(new Option("One-lap replay", "replay"));

  select(0);
  function refreshPlans() {
    mode.querySelectorAll('option[value^="local-"]').forEach(option=>option.remove());
    local.forEach((plan,i)=>mode.add(new Option("Device · "+plan.name,"local-"+i)));
  }
  refreshPlans();
  get("push-plan").hidden=!connected;
  for (const id of ["save-plan","push-plan"]) get(id).onclick=async()=>{
    if (!form.reportValidity()) return;
    const plan={name:get("plan-name").value.trim()||"My intervals",id:crypto.randomUUID(),
      blocks:readBlocks().map(b=>({...b,id:crypto.randomUUID()}))};
    const output=get("plan-status");
    get(id).disabled=true;
    try {
      if (id==="push-plan") {
        const user=await account();
        if (!user || !confirm("Save "+plan.name+" to "+user.name+"’s Companion library?")) return;
        await post(user,"companion/workouts",plan);
        output.textContent="Saved to Companion.";
      } else {
        await storePlan(plan);
        local=[plan,...local.filter(p=>p.name!==plan.name)].slice(0,100);
        refreshPlans();
        output.textContent="Saved on device.";
      }
    } catch { output.textContent="Could not save this workout."; }
    finally { get(id).disabled=false; }
  };
  function readBlocks() {
    return [...blocks.children].map((row, i) => {
      const [length, target, unit] = row.querySelectorAll("input,select");
      return { name: "Interval " + (i+1), seconds: +length.value, percent: +target.value, absolute: unit.value === "W" };
    });
  }
  function chosen() {
    if (mode.value.startsWith("local-")) return local[Number(mode.value.slice(6))];
    if (mode.value === "custom") return { name: get("plan-name").value.trim() || "Custom workout", blocks: readBlocks() };
    if (mode.value.startsWith("saved-")) return imported[Number(mode.value.slice(6))];
    return mode.value === "free" || mode.value === "replay" ? null : plans[Number(mode.value)];
  }
  function preview() {
    const plan = chosen();
    get("editor").hidden = mode.value !== "custom";
    for (const el of blocks.querySelectorAll("input,select")) el.disabled = get("editor").hidden;
    get("add").disabled = blocks.children.length >= 100;
    get("repeat").disabled = blocks.children.length < 2 || blocks.children.length > 98;
    chart.toggleAttribute("hidden", !plan);
    chart.replaceChildren();
    const label = get("preview");
    if (!plan) {
      label.textContent = mode.value === "free" ? "Change gears or switch to a fixed target during your ride." :
        "Watch the recorded demo for one lap. Power controls are off.";
      return;
    }
    const ftp = +get("ftp").value;
    if (!form.checkValidity()) { label.textContent = "Check your interval and rider settings."; return; }
    const total = duration(plan);
    const targets = plan.blocks.map(block => targetFor(block, ftp));
    const max = Math.max(...targets, ftp);
    let offset = 0;
    plan.blocks.forEach((block, i) => {
      const power = targets[i];
      const width = 480 * block.seconds / total;
      const height = 50 * (power ?? ftp) / max;
      const bar = svg("rect", { x: offset, width, y: 54-height, height, stroke: "#0e1629",
        fill: !power ? "#929db6" : power > ftp ? "#ff752e" : power >= .8*ftp ? "#ffbe5a" : "#62d8c6" });
      const title = svg("title", {});
      title.textContent = block.name + " · " + clock(block.seconds) + " · " + (power ? power + " W" : "Self-paced");
      bar.append(title);
      chart.append(bar);
      offset += width;
    });
    const fixed = targets.filter(Boolean);
    label.textContent = clock(total) + " · " + plan.blocks.length + " intervals · " +
      Math.min(...fixed) + "–" + Math.max(...fixed) + " W" + (targets.includes(null) ? " + self-paced effort" : "");
  }

  function add(block) {
    if (blocks.children.length >= 100) return;
    const row = document.createElement("div");
    row.innerHTML = '<label>Seconds<input type="number" min="5" max="10800" required></label>' +
      '<label>Target<input type="number" required></label><label>Unit<select><option>% FTP</option><option>W</option></select></label>' +
      '<button type="button" aria-label="Remove interval">×</button>';
    const [length, target, unit, remove] = row.querySelectorAll("input,select,button");
    length.value = block.seconds;
    target.value = block.percent;
    unit.value = block.absolute ? "W" : "% FTP";
    function range() {
      [target.min, target.max] = unit.value === "W" ? [30,800] : [20,250];
    }
    unit.oninput = range;
    range();
    remove.onclick = () => { if (blocks.children.length > 1) row.remove(); preview(); };
    blocks.append(row);
  }
  add({seconds: 60, percent: 60});
  add({seconds: 30, percent: 95});
  get("add").onclick = () => { add({ seconds: 60, percent: 70 }); preview(); blocks.lastChild.querySelector("input").focus(); };
  get("repeat").onclick = () => { readBlocks().slice(-2).forEach(add); preview(); blocks.scrollTop = blocks.scrollHeight; };
  form.oninput = preview;
  mode.onchange = preview;

  const sync = get("companion");
  sync.hidden = !connected;
  sync.onclick = async () => {
    const token = ++generation;
    sync.disabled = true;
    const status = get("sync");
    status.textContent = "Reading your setup…";
    try {
      const user = await account();
      if (!user || token !== generation) { status.textContent = ""; return; }
      const res = await request("/v1/companion",{headers:{"X-Rider-ID":user.id}});
      if (!res.ok) throw Error();
      const library = await res.json();
      if (token !== generation) return;
      const { profile, workouts, garage } = library;
      owner=user.id;
      tracks.querySelectorAll('option[value^="remote:"]').forEach(o=>o.remove());
      for (const route of library.routes) tracks.add(new Option("Companion · "+route.name,"remote:"+route.id));
      tracks.hidden=tracks.options.length===1;
      const frame = bikes.findIndex(bike => bike.id === garage?.clubBike);
      if (frame >= 0) { model.selectedIndex = frame; selectBike(); }
      if (/^#[0-9a-f]{6}$/i.test(garage?.frameColor)) get("paint").value=garage.frameColor;
      if (/^#[0-9a-f]{6}$/i.test(garage?.jerseyColor)) get("jersey").value = garage.jerseyColor;
      if (profile) {
        get("traffic").checked=profile.trafficEnabled;
        get("ghost").checked=profile.showGhost!==false;
        get("bike-kg").value=profile.speedSettings?.bikeKg ?? 9;
        get("cda").value=profile.speedSettings?.cda ?? .32;
        get("crr").value=profile.speedSettings?.crr ?? .004;
        get("weight").value = profile.weight;
        get("ftp").value = profile.ftp;
        const index = worlds.findIndex(world => world.id === profile.preferredWorld);
        if (index >= 0) select(index);
      }
      mode.querySelectorAll('option[value^="saved-"]').forEach(option => option.remove());
      imported = workouts;
      workouts.forEach((workout, i) => mode.add(new Option("Companion · " + workout.name, "saved-" + i)));
      status.textContent = (profile ? "Rider settings loaded. " : "") + workouts.length + " saved workouts in Ride mode.";
      preview();
    } catch {
      if (token === generation) status.textContent = "Could not read Companion. Check your sign-in and retry.";
    } finally { sync.disabled = false; }
  };
  get("recover").onclick=()=>{
    const record=recovery();
    if (!record) return;
    const i=worlds.findIndex(w=>w.id===record.world);
    const route=record.world==="roam" ? district() : extra?.world.id===record.world ? extra : routes.get(record.world);
    if (i<0 && !route) {info.textContent="Reimport the matching GPX to resume.";return;}
    if (i>=0) select(i); else use(route);
    start(i,{...record.config,extra:route},false,record);
  };
  form.onsubmit = event => {
    event.preventDefault();
    const bikeKg=+get("bike-kg").value,cda=+get("cda").value,crr=+get("crr").value;
    start(selected, {extra,ghost:get("ghost").checked,paint:parseInt(get("paint").value.slice(1),16),traffic:get("traffic").checked,bikeKg,cda,crr,tuned:bikeKg!==9||cda!==.32||crr!==.004, model: model.selectedIndex, jersey: parseInt(get("jersey").value.slice(1),16), plan: chosen(), replay: mode.value === "replay",
      weight: +get("weight").value, ftp: +get("ftp").value });
  };
  get("cancel").onclick = () => dialog.close();
  dialog.addEventListener("close", () => { generation++; get("sync").textContent = ""; });
  preview();
  return () => { preview(); dialog.showModal(); };
}
