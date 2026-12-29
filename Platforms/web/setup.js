import { garage } from "./garage.js";
import { shiftFields, shiftProfile, gradeTarget } from "./trainer.js";
import { connected, account, signedIn, request, post } from "./account.js";
import { readTrack, routeVariant, district, streetScene, saveArea, openArea, mappedTrack } from "./routes.js";
import { recovery, storePlan, workoutBookmarks, companionWorkouts, preference, remember } from "./library.js";
import { clock, targetFor, heartTarget, winterDate, winterWeek, winterWeeks, featuredWorkouts } from "./session.js";

const get = id => document.getElementById(id);
const svg = (name, attrs) => {
  const shape = document.createElementNS("http://www.w3.org/2000/svg", name);
  for (const [key, value] of Object.entries(attrs)) shape.setAttribute(key, value);
  return shape;
};

// Rate the hardest prescribed block, before rounding or trainer adjustments.
function workoutIntensity(plan, ftp) {
  let level = "Easy";
  for (const {absolute, percent} of plan.blocks) {
    if (absolute && !ftp) return "Set FTP";
    const power = absolute ? percent * 100 : percent;
    const scale = absolute ? ftp : 1;
    if (power > 95 * scale) return "Hard";
    if (power > 75 * scale) level = "Medium";
  }
  return level;
}

export function setup(catalog, start, local, updatePower) {
  const {worlds, plans, bikes, fits}=catalog;
  if (catalog.circuitLicenses) {
    const details = document.createElement("details");
    const summary = document.createElement("summary");
    summary.textContent = "Course data and licenses";
    const text = document.createElement("pre");
    text.textContent = catalog.circuitLicenses.join("\n");
    details.append(summary,text);
    get("gp-credit").append(details);
  }
  const dialog = get("setup");
  const mode = get("plan");
  const form = get("settings");
  const chart = get("chart");
  const blocks = get("blocks");
  const duration = plan => plan.blocks.reduce((sum, block) => sum + block.seconds, 0);
  let selected = 0, weeklyMinutes;
  const training = new Map(catalog.training.map((plan, i) => [String(i), plan]));
  const personal = new Map();
  let imported = [];
  let generation = 0;
  let extra = null, owner, invitation, localArea;
  const tracks = get("tracks"), info = get("route-info");
  const routes = new Map();
  const atlasStream=get("atlas-stream");
  let preferOnline=true;
  atlasStream.onchange=()=>{if (extra?.published) preferOnline=atlasStream.checked;};
  dialog.addEventListener("close",()=>{atlasStream.checked=false;});
  function clearInvite() {
    invitation=null;
    get("invite-start").textContent="";
  }
  function filterCircuits() {
    const gp = !!worlds[selected].circuit;
    get("gp-filter").hidden = get("gp-credit").hidden = !gp;
    get("worlds").classList.toggle("circuits",gp);
    const era = get("gp-era").value;
    const fold = text => text.toLowerCase().normalize("NFD").replace(/\p{M}/gu,"");
    const term = fold(get("gp-search").value.trim());
    let matches = 0;
    [...get("worlds").children].forEach((el,i)=>{
      const {circuit,group,name} = worlds[i];
      let visible = group === worlds[selected].group;
      if (gp && circuit) {
        const {year,country,seasons} = circuit;
        const season = /^\d{4}$/.test(term) && seasons.split(",").some(range=>{
          const [first, last=first] = range.split("-").map(Number);
          return +term >= first && +term <= last;
        });
        visible = (era==="all" || (year>0 && (year===2026)===(era==="current"))) &&
          (season || fold(name+" "+country+" "+seasons+" "+circuit.aliases).includes(term));
        if (visible) matches++;
      }
      el.hidden = !visible;
      el.setAttribute("aria-pressed",!extra && selected===i);
    });
    if (gp) get("gp-match").textContent = matches+" layouts · Selected "+worlds[selected].name;
  }
  get("gp-era").onchange = get("gp-search").oninput = () => {
    filterCircuits();
    get("worlds").scrollTop = 0;
  };
  function use(scene) {
    clearInvite();
    if (scene?.world.id!==extra?.world.id || scene?.cells!==extra?.cells) get("weather").checked=false;
    get("weather-choice").hidden=!scene?.coordinates;
    get("open-area").textContent=scene?.world.track ? "Add area to GPX" : "Open area";
    get("atlas-choice").hidden=!connected || !scene?.world.track;
    // Keep an explicit choice when changing direction on the same GPX.
    // A private import always starts with local maps only.
    if ((scene?.source||scene)!==(extra?.source||extra)) {
      atlasStream.checked=!!(scene?.published && signedIn && preferOnline && !localArea);
    }
    extra=scene;
    get("gpx-start").disabled=!scene?.anchor;
    get("roam").setAttribute("aria-pressed",!!scene?.world.roam);
    tracks.value=(scene?.source||scene)?.world.id||"";
    get("directions").hidden=!scene?.world.track;
    get("reverse-route").checked=!!scene?.reverse;
    get("return-route").checked=!!scene?.returning;
    get("return-option").hidden=!!scene?.loop;
    info.textContent=scene?.world.roam ? "Free roam · Steer with A / D, arrows, touch or gamepad. Brake with X, B or either trigger." :
      scene ? scene.world.name+" · "+(scene.length/1000).toFixed(2)+" km · "+scene.world.ascent+" m up" : "";
    const group = worlds[selected].group;
    for (const button of get("route-groups").children) {
      button.setAttribute("aria-pressed",button.textContent === group);
    }
    filterCircuits();
    mode.querySelector('[value=replay]').disabled=!!extra;
    if (extra && mode.value==="replay") {mode.value="free";preview();}
  }
  function direction() {
    if (!extra?.world.track) return;
    generation++;
    use(routeVariant(extra.source||extra,get("reverse-route").checked,get("return-route").checked));
  }
  get("reverse-route").onchange=get("return-route").onchange=direction;
  const premade=get("premade");
  premade.onchange=async()=>{
    if (!premade.value) return;
    const token=++generation, name=premade.selectedOptions[0].textContent, file=premade.value;
    premade.value="";
    try {
      const response=await fetch(file+".gpx");
      if (!response.ok) throw Error();
      const credit=file==="Hamburg" ? "" : "RSVE · Mapzen · Copernicus / EU-DEM";
      await addTrack(await response.text(),name,token,credit,"bundle");
    } catch { if (token===generation) info.textContent="Unable to open the bundled route."; }
  };
  async function addTrack(source,name,token,credit="",origin="private") {
    const scene=await readTrack(source,name);
    if (token!==generation) return;
    const preset=origin==="bundle";
    if (!routes.has(scene.world.id)) {
      if (!preset && [...routes.values()].filter(r=>!r.preset).length>=4) throw Error("Reload before importing more than four tracks.");
      tracks.add(new Option(scene.world.name,scene.world.id));
    }
    scene.preset=preset;
    scene.published=preset || origin==="featured";
    scene.world.credit=credit;
    routes.set(scene.world.id,scene);
    tracks.hidden=false;
    use(routeVariant(scene,false,true));
  }
  const activity=get("strava-route"),notice=get("import-message"),save=get("import-ride");
  const browse=get("browse-rides"),older=get("older-rides");
  get("strava").hidden=!connected;
  let provider,member,nextPage,choices=[];
  function clearActivities() {
    choices=[];
    provider=member=null;
    activity.replaceChildren();
    save.hidden=older.hidden=activity.hidden=true;
    notice.textContent="";
  }
  dialog.addEventListener("close",clearActivities);
  dialog.addEventListener("close",clearInvite);
  function working(busy) {
    browse.disabled=older.disabled=save.disabled=activity.disabled=busy;
  }
  async function activities(page) {
    const token=++generation;
    if (page===1) clearActivities();
    working(true);
    try {
      if (!member) {
        const user=await account();
        if (!user || token!==generation) return;
        const res=await request("/v1/connections",{headers:{"X-Rider-ID":user.id}});
        if (!res.ok) throw Error("Connections unavailable.");
        const {providers}=await res.json();
        if (token!==generation) return;
        provider=providers.find(p=>p.id==="strava" && p.connected && p.available && p.readRides);
        if (!provider) throw Error("Connect Strava with activity access in Companion first.");
        member=user;
      }
      notice.textContent="Loading outdoor rides…";
      const result=await post(member,"connections/strava/rides",{account:provider.account,page});
      if (token!==generation) return;
      choices=result.rides;
      activity.replaceChildren(...choices.map((ride,i)=>new Option(
        [ride.date,ride.name,(ride.distance/1000).toFixed(1)+" km"].filter(Boolean).join(" · "),String(i))));
      save.hidden=activity.hidden=!choices.length;
      older.hidden=!result.more;
      nextPage=page+1;
      notice.textContent=choices.length?"":"No eligible rides on this page.";
    } catch (error) {
      if (token===generation) {clearActivities();notice.textContent=error.message;}
    } finally {working(false);}
  }
  browse.onclick=()=>activities(1);
  older.onclick=()=>activities(nextPage);
  save.onclick=async()=>{
    const choice=choices[activity.selectedIndex];
    if (!choice || !member || !confirm("Save "+choice.name+" with GPS and elevation to Companion?")) return;
    const token=++generation,user=member;
    working(true);
    let saved=false;
    try {
      const result=await post(user,"connections/strava/rides",{account:provider.account,selection:choice.selection});
      if (token!==generation) return;
      saved=true;
      if (!/^[a-f0-9]{32}$/.test(result.id)) throw Error();
      const response=await request("/v1/companion/routes/"+result.id,{headers:{"X-Rider-ID":user.id}});
      if (!response.ok) throw Error();
      const route=await response.json();
      await addTrack(route.gpx,route.name,token);
      if (token===generation) notice.textContent="Saved to Companion · Route ready";
    } catch (error) {
      if (token===generation) notice.textContent=saved ? "Saved. Reload the route from Companion." : error.message;
    } finally {working(false);}
  };

  get("roam").onclick=()=>{generation++;use(extra?.world.roam ? null : district());};
  get("open-track").onclick=()=>get("track-file").click();
  get("track-file").onchange=async e=>{
    const file=e.target.files[0];
    e.target.value="";
    if (!file) return;
    const token=++generation;
    try {
      if (file.size>32*1024*1024) throw Error("Choose a GPX file up to 32 MiB.");
      await addTrack(await file.text(),file.name.replace(/\.gpx$/i,""),token);
    } catch (error) { info.textContent=error.message; }
  };
  tracks.add(new Option("Choose a route",""));
  tracks.onchange=async()=>{
    const id=tracks.value, token=++generation;
    if (!id.startsWith("remote:")) {
      const scene=routes.get(id);
      use(scene && routeVariant(scene,false,true));
      return;
    }
    info.textContent="Loading Companion route…";
    try {
      const res=await request("/v1/companion/routes/"+id.slice(7),{headers:{"X-Rider-ID":owner}});
      if (!res.ok) throw Error();
      const route=await res.json();
      await addTrack(route.gpx,route.name,token);
    } catch { info.textContent="Unable to load this Companion route."; }
  };

  const classic=get("classic"), atlasMessage=get("atlas-message");
  get("atlas").hidden=false;
  get("streets").hidden=get("classics").hidden=get("download-area").hidden=!connected;
  const publicFile=path=>request("/v1/"+path,{credentials:"omit",signal:AbortSignal.timeout(10000)});
  function scenery(track) {
    if (!track?.world.track) return track;
    const stream=connected && atlasStream.checked;
    return mappedTrack(track,localArea,stream ? publicFile : null);
  }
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
      await addTrack(await res.text(),classic.selectedOptions[0].textContent,token,"© OpenStreetMap contributors · FOSSGIS · Mapzen","featured");
    } catch {atlasMessage.textContent="Unable to load this route.";}
  };
  get("city-start").onchange=e=>{
    if (!e.target.value) return;
    [get("lat").value,get("lon").value,get("bearing").value]=e.target.value.split(",");
    e.target.value="";
  };
  get("gpx-start").onclick=()=>{
    if (!extra?.anchor) return;
    const start=extra.startGPS||extra.anchor;
    get("lat").value=start.lat;
    get("lon").value=start.lon;
    get("bearing").value=(Math.atan2(extra.route[3],-extra.route[5])*180/Math.PI+360)%360;
  };
  get("download-area").onclick=async()=>{
    const button=get("download-area");
    button.disabled=true;
    atlasMessage.textContent="Downloading nearby streets…";
    try {
      const area=await saveArea(get("lat").valueAsNumber,get("lon").valueAsNumber,publicFile);
      const a=document.createElement("a");
      a.download="openballern.obarea";
      a.href=URL.createObjectURL(area);
      a.click();
      setTimeout(()=>URL.revokeObjectURL(a.href),30000);
      atlasMessage.textContent="Area downloaded. Choose Open area to use it.";
    } catch {atlasMessage.textContent="Check the virtual start, coverage and network connection.";}
    finally {button.disabled=false;}
  };
  get("open-area").onclick=()=>get("area-file").click();
  get("area-file").onchange=async e=>{
    const token=++generation,file=e.target.files[0];
    e.target.value="";
    try {
      const {lat,lon,count,fetchMap}=await openArea(file);
      if (token!==generation) return;
      if (extra?.world.track) {
        localArea=fetchMap;
        atlasStream.checked=false;
        atlasMessage.textContent="GPX scenery ready · "+count+" local tiles · Online map requests off";
        return;
      }
      const scene=await streetScene(lat,lon,fetchMap,get("bearing").valueAsNumber);
      if (token!==generation) return;
      localArea=fetchMap;
      use(scene);
      get("lat").value=lat;
      get("lon").value=lon;
      atlasMessage.textContent="Local streets ready · "+count+" tiles · Online map requests off";
    } catch {if (token===generation) atlasMessage.textContent="Invalid area or no road near the start.";}
  };
  get("streets").onclick=async()=>{
    const lat=get("lat").valueAsNumber,lon=get("lon").valueAsNumber;
    if (!(Math.abs(lat)<=85 && Math.abs(lon)<180)) {atlasMessage.textContent="Enter a valid latitude and longitude.";return;}
    const token=++generation;
    atlasMessage.textContent="Looking up streets…";
    try {
      const scene=await streetScene(lat,lon,publicFile,get('bearing').valueAsNumber);
      if (token!==generation) return;
      use(scene);
      atlasMessage.textContent="Ready · Nearby streets load as you ride.";
    } catch {atlasMessage.textContent="No street coverage for this start. Try another location or offline free roam.";}
  };

  function select(index) {
    generation++;
    if (worlds[index].group !== worlds[selected].group) {
      get("gp-search").value = "";
      get("gp-era").value = "all";
      get("worlds").scrollTop = 0;
    }
    selected = index;
    use(null);
  }
  // Keep the original catalog indices for replays, saved rides and invites.
  for (const group of new Set(worlds.map(world => world.group))) {
    const button = document.createElement("button");
    button.type = "button";
    button.textContent = group;
    button.onclick = () => {
      if (worlds[selected].group !== group) select(worlds.findIndex(world => world.group === group));
    };
    get("route-groups").append(button);
  }
  worlds.forEach((world, index) => {
    const button = document.createElement("button");
    button.type = "button";
    button.dataset.id = world.id;
    if (world.id === "gpnordschleife") button.style.order = -1;
    button.dataset.theme = world.theme;
    button.textContent = world.name;
    const info = document.createElement("span");
    const terrain = world.flat ? (world.straight ? "Straight · 0%" : "Bends · 0%") : world.ascent + " m up";
    info.textContent = world.id === "glenmore"
      ? "400 m · 29° banks · 0% · Flying 200 m" : world.length / 1000 + " km · " + terrain;
    if (world.circuit) {
      const {country,seasons,outline} = world.circuit;
      const svg = document.createElementNS("http://www.w3.org/2000/svg","svg");
      const path = document.createElementNS(svg.namespaceURI,"path");
      svg.setAttribute("viewBox","0 0 360 162");
      svg.setAttribute("aria-hidden","true");
      path.setAttribute("d",outline);
      svg.append(path);
      button.prepend(svg);
      info.textContent = country+" · "+seasons.replaceAll(",",", ")+" · "+(world.length/1000).toFixed(3)+" km · "+world.ascent+" m up";
    }
    button.append(info);
    button.onclick = () => select(index);
    get("worlds").append(button);
  });

  const fit=get("rider-fit");
  for (const [i,[height,kg]] of fits.entries()) fit.add(new Option(height+" cm · "+kg+" kg",String(i)));
  let print=null,printToken=0;
  get("choose-print").onclick=()=>get("print-file").click();
  get("clear-print").onclick=()=>{
    printToken++;
    print=null;
    get("clear-print").hidden=true;
    get("print-message").textContent="";
  };
  get("print-file").onchange=async e=>{
    const file=e.target.files[0],token=++printToken;
    e.target.value="";
    if (!file) return;
    try {
      const header=new DataView(await file.slice(0,24).arrayBuffer());
      if (file.size>4194304 || header.getUint32(0)!==0x89504e47 || header.getUint32(4)!==0x0d0a1a0a ||
          header.getUint32(12)!==0x49484452 || header.getUint32(16)>2048 || header.getUint32(20)>2048) throw Error();
      const image=await createImageBitmap(file);
      if (token!==printToken) {image.close();return;}
      print=image;
      get("clear-print").hidden=false;
      get("print-message").textContent="Print · Visible only on this device";
    } catch {get("print-message").textContent="Select a PNG up to 2048 × 2048 and 4 MiB.";}
  };
  const model = get("model");
  bikes.forEach((bike,i) => model.add(new Option(bike.name,String(i))));
  const selectBike = () => {
    const bike=bikes[model.selectedIndex];
    get("bike-name").textContent=bike.name;
    get("paint").value=bike.paint || "#244587";
  };
  model.onchange = selectBike;
  selectBike();
  const build=garage(catalog,()=>print,selectBike);

  mode.add(new Option("Free ride", "free"));
  mode.add(new Option("Workout library · " + catalog.training.length + " rides", "library"));
  mode.add(new Option("Winter Improvement · 4 × 45 min", "winter"));
  for (const [i, plan] of plans.entries()) {
    mode.add(new Option(plan.name + " · " + clock(duration(plan)), String(i)));
  }
  mode.add(new Option("Build a workout", "custom"));
  mode.add(new Option("One-lap replay", "replay"));

  select(0);
  function refreshPlans() {
    const previous = personal.get(mode.value);
    mode.querySelectorAll('option[value^="local-"],option[value^="saved-"]').forEach(option=>option.remove());
    personal.clear();
    const addPlan = (plan, key, source) => {
      personal.set(key, {id:plan.id, name:plan.name, blocks:plan.blocks, focus:"Custom", source, custom:true});
      mode.add(new Option(source+" · "+plan.name, key));
    };
    const online = new Set(imported.map(p => p.id));
    imported.forEach(plan => addPlan(plan, "saved-"+plan.id, "Companion"));
    local.forEach((plan, i) => {
      if (!online.has(plan.id?.toLowerCase())) addPlan(plan, "local-"+i, "Device");
    });
    if (previous) mode.value = [...personal].find(([, plan]) => plan.id === previous.id)?.[0] ?? "free";
    mode.querySelector('[value="library"]').textContent = "Workout library · " + (training.size + personal.size) + " rides";
    filterLibrary();
    preview();
  }
  const cloud = companionWorkouts((workouts, error) => {
    get("training-status").textContent = error;
    if (JSON.stringify(imported) === JSON.stringify(workouts)) return;
    imported = workouts;
    refreshPlans();
  }, () => dialog.open);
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
        const saved = await post(user,"companion/workouts",plan);
        if (user !== signedIn) return;
        cloud.replace(user, [saved, ...imported.filter(p => p.id !== saved.id.toLowerCase())]);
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
  const focus = get("training-focus"), choice = get("training-choice"), weeks = get("winter-week");
  const minimum = get("training-min"), maximum = get("training-max"), search = get("training-search");
  const intensity = get("training-intensity"), mine = get("training-mine"), saveWorkout = get("training-save");
  const filters = [focus, intensity, minimum, maximum, search];
  const ftpField = get("ftp");
  let saved = new Set(), linked = false, syncBusy = false;
  let mineOnly = false;
  const featured = get("featured-rides");
  const threshold = get("threshold-hr");
  focus.add(new Option("All categories", ""));
  for (const name of new Set(catalog.training.map(p => p.focus))) focus.add(new Option(name, name));
  focus.add(new Option("Custom", "Custom"));
  for (let minutes = 15; minutes <= 180; minutes += minutes < 90 ? 5 : 15) {
    for (const bound of [minimum, maximum]) bound.add(new Option(minutes + " min", String(minutes)));
  }
  function filterLibrary(event) {
    if (maximum.value && +minimum.value > +maximum.value) {
      const other = event?.target === minimum ? maximum : minimum;
      other.value = "";
    }
    const normalize = text => text.toLowerCase().replaceAll("₂","2").replace(/[\s-]/g,"");
    const query = normalize(search.value);
    const from = +minimum.value * 60, to = maximum.value ? +maximum.value * 60 : Infinity;
    const ftp = ftpField.validity.valid ? +ftpField.value : 0;
    const savedCount = personal.size + saved.size;
    mine.setAttribute("aria-pressed", String(mineOnly));
    mine.textContent = "My Workouts · " + savedCount;
    const matches = [...personal, ...training].map(([i, p]) => ({
      p, i, seconds: duration(p), level: workoutIntensity(p, ftp)
    })).filter(({p, seconds, level}) =>
      (!mineOnly || p.custom || saved.has(p.libraryID)) && (!intensity.value || intensity.value === level) &&
      (!focus.value || p.focus === focus.value) && seconds >= from && seconds <= to &&
      normalize(p.focus + " " + p.name + " " + p.source).includes(query));
    matches.sort((a,b) => Number(!!b.p.custom) - Number(!!a.p.custom) || a.seconds - b.seconds);
    const counts = preference("career")?.workoutCompletions || {};
    const picks = featuredWorkouts(matches.filter(({p}) => !p.custom), counts);
    get("training-featured").hidden = !picks.length;
    featured.replaceChildren(...picks.map(({p,i,seconds,level}) => {
      const card = document.createElement("button"), detail = document.createElement("span");
      const count = counts[p.libraryID];
      card.type = "button";
      card.value = String(i);
      const time = p.name.endsWith(" · " + seconds / 60 + " min") ? "" : " · " + clock(seconds);
      const rating = document.createElement("strong");
      rating.dataset.level = rating.textContent = level;
      const label = count ? "Ridden " + count + "×" : saved.has(p.libraryID) ? "Saved" : "Classic pick";
      detail.append(label + " · ", rating, time);
      card.append(detail, p.name);
      card.onclick = () => {
        choice.value = card.value;
        preview();
      };
      return card;
    }));
    const previous = choice.value;
    choice.replaceChildren(...matches.map(({p,i,seconds,level}) =>
      new Option(clock(seconds) + " · " + level + " · " + p.name +
        (p.custom ? " · " + p.source : saved.has(p.libraryID) ? " · Saved" : ""), String(i))));
    if (matches.some(({i}) => String(i) === previous)) choice.value = previous;
    else if (picks.length) choice.value = String(picks[0].i);
    get("training-count").textContent = matches.length ? "Workouts · " + matches.length :
      mineOnly && !savedCount ? "My Workouts is empty · reset filters to browse" : "No matches · change filters";
  }
  for (const field of filters) field.oninput = filterLibrary;
  ftpField.addEventListener("input", filterLibrary);
  mine.onclick = () => {
    mineOnly = !mineOnly;
    if (mineOnly) cloud.refresh();
    filterLibrary();
    preview();
  };
  get("training-reset").onclick = () => {
    for (const field of filters) field.value = "";
    mineOnly = false;
    filterLibrary();
    preview();
  };
  const syncList = get("training-sync"), disconnect = get("training-disconnect"), syncState = get("training-sync-status");
  get("training-cloud").hidden = !connected;
  const bookmarks = workoutBookmarks(catalog.training, state => {
    linked = state.linked;
    syncList.textContent = linked ? "Sync now" : "Sync My Workouts";
    syncList.disabled = syncBusy = state.busy;
    disconnect.hidden = !linked;
    syncState.textContent = state.message;
    if (saved.size === state.saved.size && [...saved].every(id => state.saved.has(id))) return;
    saved = state.saved;
    filterLibrary();
    if (mode.value === "library") preview();
  });
  syncList.onclick = async () => {
    syncList.disabled = true;
    try {
      // Rechecking the session also refreshes an existing link via the account listener.
      const user = await account();
      if (!user || linked) return;
      const profile = get("riders").selectedOptions[0]?.textContent || "this rider";
      const owner = user.username ? "@" + user.username : user.name;
      if (confirm("Merge My Workouts for " + profile + " with " + owner + " on Companion and sync future changes?")) {
        await bookmarks.connect(user);
      }
    } catch { syncState.textContent = "Could not reach Companion. Try again later."; }
    finally { syncList.disabled = syncBusy; }
  };
  disconnect.onclick = () => {
    if (confirm("Stop syncing My Workouts? Your saved workouts stay on this device. Pending changes will no longer be sent.")) bookmarks.disconnect();
  };
  saveWorkout.onclick = async () => {
    const plan = chosen();
    if (mode.value !== "library" || !plan?.libraryID) return;
    saveWorkout.disabled = true;
    const ok = await bookmarks.save(plan.libraryID, !saved.has(plan.libraryID));
    saveWorkout.disabled = false;
    get("training-status").textContent = ok ? "" : "Could not update My Workouts on this device. Try again.";
  };
  filterLibrary();

  const today = new Date();
  const season = today.getFullYear() + Number(today.getMonth() >= 9);
  let winterSlot = (winterWeek(today) ?? 0) * 4;
  catalog.phases.forEach((phase,i) => weeks.add(new Option("Week " + (i + 1) + " · " + phase, String(i))));
  weeks.value = String(winterSlot / 4);
  weeks.oninput = () => { winterSlot = +weeks.value * 4; };
  function winterPreview() {
    const completed = preference("career")?.winter?.[season] || [];
    const start = +weeks.value * 4;
    const count = completed.filter(n => n >= start && n < start + 4).length;
    get("winter-progress").textContent = "Jan 1 – Apr 1, " + season + "  ·  " + count + "/4 this week  ·  " +
      completed.length + "/52 rides  ·  " + winterWeeks(completed) + "/13 weeks  ·  45 min each";
    const rows = catalog.winter.slice(start, start + 4).map(plan => {
      const row = document.createElement("button"), date = document.createElement("span");
      const slot = plan.winterSlot;
      row.type = "button";
      row.setAttribute("aria-pressed", String(winterSlot === slot));
      date.textContent = winterDate(season, slot).toLocaleDateString(undefined, {month:"short",day:"numeric"});
      row.append(date, (completed.includes(slot) ? "✓ " : "") + plan.name.split(" · ")[1]);
      row.onclick = () => {
        winterSlot = slot;
        preview();
        get("winter-rides").children[slot - start].focus();
      };
      return row;
    });
    get("winter-rides").replaceChildren(...rows);
  }
  function chosen() {
    if (mode.value === "library") return personal.get(choice.value) || training.get(choice.value);
    if (mode.value === "winter") return catalog.winter[winterSlot];
    if (personal.has(mode.value)) return personal.get(mode.value);
    if (mode.value === "custom") return { name: get("plan-name").value.trim() || "Custom workout", blocks: readBlocks() };
    return mode.value === "free" || mode.value === "replay" ? null : plans[Number(mode.value)];
  }
  function preview() {
    updatePower();
    const plan = chosen();
    const library = mode.value === "library", winter = mode.value === "winter";
    get("training-library").hidden = choice.disabled = !library;
    if (library) {
      saveWorkout.hidden = !plan?.libraryID;
      saveWorkout.textContent = saved.has(plan?.libraryID) ? "Remove from My Workouts" : "Add to My Workouts";
      for (const card of featured.children) card.setAttribute("aria-pressed", String(card.value === choice.value));
    }
    get("winter-plan").hidden = !winter;
    if (winter) winterPreview();
    get("training-detail").hidden = !(library || winter) || !plan;
    get("training-pulse").hidden = threshold.disabled = !library || !plan?.heartPercent;
    if ((library || winter) && plan) {
      get("training-guide").textContent = plan.focus + " · " + (plan.custom ? plan.source : plan.guidance);
      get("training-source").hidden = !!plan.custom;
      if (!plan.custom) {
        get("training-source").textContent = "Method adapted from " + plan.source + " ↗";
        get("training-source").href = plan.url;
      }
      const goal = heartTarget(plan, +threshold.value);
      get("pulse-goal").textContent = (goal ? "Target " + goal + " bpm" : plan.heartPercent + "% of threshold HR") +
        ". Pair a heart sensor for automatic targets. Trainer control is optional. Missing HR stops increases.";
    }
    get("editor").hidden = mode.value !== "custom";
    for (const el of blocks.querySelectorAll("input,select")) el.disabled = get("editor").hidden;
    get("add").disabled = blocks.children.length >= 100;
    get("repeat").disabled = blocks.children.length < 2 || blocks.children.length > 98;
    chart.toggleAttribute("hidden", !plan);
    chart.replaceChildren();
    const label = get("preview");
    if (!plan) {
      label.textContent = library ? "No workout selected." : mode.value === "free" ? "Change gears or switch to a fixed target during your ride." :
        "Watch a recorded lap. Power controls are off.";
      return;
    }
    const ftp = +get("ftp").value;
    if (!form.checkValidity()) {
      get("training-intervals").replaceChildren();
      label.textContent = threshold.validity.valid ? "Check your interval and rider settings." : "Enter your cycling threshold to continue.";
      return;
    }
    const total = duration(plan);
    const targets = plan.blocks.map(block => targetFor(block, ftp));
    if (library || winter) {
      get("training-intervals").replaceChildren(...plan.blocks.map((block, i) => {
        const row = document.createElement("div"), time = document.createElement("span"), power = document.createElement("strong");
        time.textContent = clock(block.seconds);
        power.textContent = targets[i] + " W";
        row.append(block.name, time, power);
        return row;
      }));
    }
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
  mode.onchange = () => {
    preview();
    if (mode.value === "library") { bookmarks.refresh(); cloud.refresh(); }
    if (mode.value === "library" || mode.value === "winter") {
      mode.parentElement.scrollIntoView({block:"start"});
    }
  };

  const sync = get("companion");
  sync.hidden = !connected;
  sync.onclick = () => loadCompanion();
  async function loadCompanion(session) {
    const token = ++generation;
    sync.disabled = true;
    const status = get("sync");
    status.textContent = "Reading your setup…";
    try {
      const user = session || await account();
      if (!user || token !== generation) { status.textContent = ""; return; }
      const res = await request("/v1/companion",{headers:{"X-Rider-ID":user.id},signal:AbortSignal.timeout(10000)});
      if (!res.ok) throw Error();
      const library = await res.json();
      if (token !== generation || user !== signedIn) return;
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
        get("bike-kg").value=profile.speedSettings?.bikeKg ?? "";
        get("cda").value=profile.speedSettings?.cda ?? "";
        get("crr").value=profile.speedSettings?.crr ?? "";
        const surface=profile.speedSettings?.surface;
        get("surface").value=surface==="hardpack"||surface==="loose"?surface:"rolling";
        get("power-source").value=profile.speedSettings?.meter==="Pedals / crank"?"crank":"hub";
        const posture=profile.speedSettings?.position;
        get("position").value=["Hoods","Aero","Drops","Upright"].includes(posture)?posture:"auto";
        get("fat").value=profile.bodyFat??"";
        weeklyMinutes=profile.weeklyMinutes;
        get("weight").value = profile.weight;
        if (profile.height && profile.weight) {
          get("height").value=profile.height;
          get("custom-body").checked=true;
          const build=(h,w)=>w/(h/100)**2;
          const score=([h,w])=>Math.hypot((profile.height-h)/10,(build(profile.height,profile.weight)-build(h,w))/4);
          fit.selectedIndex=fits.reduce((best,p,i)=>score(p)<score(fits[best]) ? i : best,0);
        }
        ftpField.value = profile.ftp;
        filterLibrary();
        const index = worlds.findIndex(world => world.id === profile.preferredWorld);
        if (index >= 0) select(index);
      }
      build.companion(garage||{});
      cloud.replace(user, workouts);
      status.textContent = (profile ? "Rider settings loaded. " : "") + workouts.length + " saved workouts in Ride mode.";
      preview();
    } catch {
      if (token === generation) status.textContent = "Could not read Companion. Check your sign-in and retry.";
    } finally { sync.disabled = false; }
  }
  get("recover").onclick=()=>{
    const record=recovery();
    if (!record) return;
    const i=worlds.findIndex(w=>w.id===record.world);
    let route=record.world==="roam" ? district() : extra?.world.id===record.world ? extra : routes.get(record.world);
    if (!route) for (const scene of routes.values()) {
      const variant=scene.ids.indexOf(record.world);
      if (variant<0) continue;
      route=routeVariant(scene,!!(variant&1),variant>=2);
      break;
    }
    if (i<0 && !route) {info.textContent="Reimport the matching GPX to resume.";return;}
    // Recovery can pick another route and immediately start. Never derive
    // network permission from a previously recorded course.
    const stream=route===extra && atlasStream.checked;
    if (i>=0) select(i); else use(route);
    atlasStream.checked=stream;
    if (form.reportValidity()) start(i,{...record.config,extra:scenery(route),shifting:profile()},record);
  };
  const shiftControls=new Map();
  function profile() {
    return shiftProfile(Object.fromEntries(Array.from(shiftControls,([id,el])=>[id,el.valueAsNumber])));
  }
  function previewShift() {
    const output=get("shift-preview");
    try {
      const current=profile();
      output.textContent="Flat road · "+[2,6,12,18,24].map(gear=>"G"+gear+" "+gradeTarget(0,gear,current)/100+"%").join(" · ");
    } catch {output.textContent="Check the resistance settings.";}
  }
  for (const [id,title,min,max,initial,step] of shiftFields) {
    const label=document.createElement("label"),control=document.createElement("input");
    Object.assign(control,{type:"number",min,max,step,defaultValue:initial,required:true});
    control.oninput=previewShift;
    label.textContent=title;
    label.append(control);
    get(id.startsWith("gear")?"gear-offsets":"shift-curve").append(label);
    shiftControls.set(id,control);
  }
  get("reset-shifting").onclick=()=>{
    for (const el of shiftControls.values()) el.value=el.defaultValue;
    previewShift();
  };
  let trainerKey;
  const trainers=preference("trainers")||[];
  const refreshTrainers=()=>get("trainer-list").replaceChildren(...trainers.map(t=>new Option(t.name)));
  refreshTrainers();
  get("store-trainer").onclick=async()=>{
    const name=get("trainer-name").value.trim();
    if (!name || !form.reportValidity()) {get("trainer-name").focus();return;}
    const previous=trainers.findIndex(t=>t.name===name);
    if (previous>=0) trainers.splice(previous,1);
    trainers.unshift({name,settings:profile(),key:trainerKey});
    trainers.splice(20);
    refreshTrainers();
    if (await remember("trainers",trainers)) get("trainer-status").textContent="Saved locally · "+name;
  };
  get("use-trainer").onclick=()=>{
    const entry=trainers[get("trainer-list").selectedIndex];
    if (!entry) return;
    try {
      const settings=shiftProfile(entry.settings);
      for (const [id,el] of shiftControls) el.value=settings[id];
      get("trainer-name").value=entry.name;
      get("trainer-status").textContent="Loaded for the next ride · "+entry.name;
      previewShift();
    } catch {get("trainer-status").textContent="Invalid trainer settings.";}
  };
  previewShift();
  form.onsubmit = event => {
    event.preventDefault();
    const custom=mode.value==="custom" || !!chosen()?.custom;
    const thresholdHR = threshold.disabled ? undefined : +threshold.value;
    if (invitation && invitation.rider!==signedIn?.id) {
      clearInvite();
      info.textContent="The signed-in rider changed. Choose your friend again.";
      return;
    }
    start(selected, {extra:scenery(extra),custom,thresholdHR,weeklyMinutes,print,observe:get("observe-shifts").checked,shifting:profile(),weather:!!extra?.coordinates && get('weather').checked,ghost:get("ghost").checked,traffic:get("traffic").checked, ...build(), plan: chosen(), replay: mode.value === "replay",
      weight: +get("weight").value, ftp: +get("ftp").value }, null, mode.value==="replay" ? null : invitation);
  };
  get("cancel").onclick = () => dialog.close();
  dialog.addEventListener("close", () => { generation++; get("sync").textContent = ""; });
  refreshPlans();
  function refreshVisible() {
    if (dialog.open && !document.hidden) cloud.refresh();
  }
  document.addEventListener("visibilitychange", refreshVisible);
  window.addEventListener("online", refreshVisible);
  window.addEventListener("focus", refreshVisible);
  setInterval(refreshVisible, 60000);
  let firstOpen = true;
  const open=()=>{
    filterLibrary();
    preview();
    dialog.showModal();
    // The full setup import immediately before the first open already
    // supplied this list. Later opens refresh just the workout view.
    if (!firstOpen || !owner) cloud.refresh();
    firstOpen = false;
    dialog.scrollTop = 0;
    if (mode.value === "library") bookmarks.refresh();
  };
  open.loadCompanion=loadCompanion;
  // Bluetooth identifiers are scoped to the origin. A launcher may get a
  // new identifier on restart, so always retain manual profile selection.
  open.trainer=async device=>{
    trainerKey=null;
    if (!device?.id) return;
    const digest=await crypto.subtle.digest("SHA-256",new TextEncoder().encode(device.id));
    trainerKey=Array.from(new Uint8Array(digest),n=>n.toString(16).padStart(2,"0")).join("");
    const match=trainers.findIndex(t=>t.key===trainerKey);
    if (match>=0) {
      get("trainer-list").selectedIndex=match;
      get("trainer-status").textContent="Matched "+trainers[match].name+" · Choose Load settings to apply.";
    }
  };
  // Joining opens a draft. Only the normal Start action can replace a
  // recording, and choosing a different course discards the destination.
  open.friend=async(reply,valid)=>{
    const token=++generation;
    if (!valid()) return;
    const scheduled=/^OZE[A-Z2-7]{13}$/.test(reply.room);
    const index=worlds.findIndex(w=>w.id===reply.world);
    let offset=0;
    if (index>=0) {
      select(index);
      offset=reply.distance%worlds[index].length;
    } else {
      if (!/^gpx-[a-f0-9]{32}$/.test(reply.world)) throw Error("Unsupported ride.");
      let scene;
      if (reply.gridX!=null) {
        if (![reply.gridX,reply.gridZ,reply.roamBearing].every(Number.isFinite) ||
            Math.abs(reply.gridX)>1e7 || Math.abs(reply.gridZ)>1e7 || reply.roamBearing<0 || reply.roamBearing>360)
          throw Error("Invalid grid invitation.");
        scene=district();
        scene.start={x:reply.gridX,z:reply.gridZ,angle:reply.roamBearing*Math.PI/180};
      } else {
        const roaming=reply.roamLatitude!=null;
        if (!roaming) {
          if (extra?.world.id===reply.world) scene=extra;
          else for (const route of routes.values()) {
            const variant=route.ids.indexOf(reply.world);
            if (variant<0) continue;
            scene=routeVariant(route,!!(variant&1),variant>=2);
            break;
          }
        }
        if (scene) {
          if (reply.distance>=scene.length) throw Error("This rider has reached the finish.");
          offset=reply.distance;
        } else {
          const lat=roaming ? reply.roamLatitude : reply.routeLatitude;
          const lon=roaming ? reply.roamLongitude : reply.routeLongitude;
          const bearing=roaming ? reply.roamBearing : reply.routeBearing;
          if (![lat,lon,bearing].every(Number.isFinite) || Math.abs(lat)>85 || Math.abs(lon)>180 ||
              bearing<0 || bearing>360 || scheduled)
            throw Error("Load the matching GPX before joining this ride.");
          const message=roaming ? "Load streets near your friend?" : "This GPX isn’t loaded. Start free roam near your friend instead?";
          if (!confirm(message+" The server receives nearby map tile addresses.")) return false;
          scene=await streetScene(lat,lon,publicFile,bearing);
          if (!valid() || token!==generation) return false;
          scene.roomWorld=reply.world;
        }
      }
      use(scene);
    }
    invitation={rider:reply.rider,room:reply.room,band:reply.band,offset};
    const group=scheduled ? "Invite-only" : reply.room || "Public";
    get("invite-start").textContent="Join "+(extra?.world.name || worlds[selected].name)+" · "+group+" · Start when ready";
    open();
    return true;
  };
  return open;
}
