import { sample } from "./scene.js";

function hasCourseMap(ride) {
  return ride.distance > 0 && !!ride.scene?.route && !!ride.world?.id;
}

// A measured sample is a distance along a route, or a recorded position
// for free roam. Coordinates describe the simulation, never the device.
function coursePoint(ride, second, distance) {
  const {world, scene} = ride;
  const {route, length} = scene;
  const station = (ride.routeOffset ?? 0) + distance;
  let x, z, elevation;
  if (world.roam) {
    const point = second === ride.points.length ? route : ride.roamTrace?.[second];
    if (!point) throw Error("Missing free-roam position");
    [x, elevation, z] = point;
  } else {
    // Open roads advance by the same lap translation as the renderer.
    // GPX endpoints do not wrap back to the start.
    const lap = world.track ? 0 : Math.floor(station / length);
    const local = station - lap * length;
    if (!(local >= 0 && local <= length)) throw Error("Invalid route distance");
    const at = axis => sample(route, 7, local, axis) + lap * (route[7*length+axis] - route[axis]);
    x = at(0);
    z = at(2);
    elevation = sample(route, 7, local, 1) + (scene.anchor?.ele ?? 0);
  }
  if (world.track || (world.roam && scene.coordinates)) {
    return {...scene.coordinates(x,z), elevation};
  }
  if (world.id === "glenmore") {
    const centre = axis => (route[axis] + sample(route, 7, length / 2, axis)) / 2;
    return {latitude:51.00569 - (x-centre(0))/111248, longitude:-114.10315 - (z-centre(2))/70190, elevation};
  }
  // Match ActivityFIT's circuit projections and stable fictional locations.
  const hash = Array.from(world.id).reduce((n,c) => (n*31+c.charCodeAt(0))%10000, 0);
  const lat = world.circuit?.lat ?? -30, lon = world.circuit?.lon ?? -140 + hash/1000;
  const ring = world.id === "gpnordschleife";
  const north = ring ? 111235.58 : Math.PI*6371008.8/180;
  const east = ring ? 71192.1 : north*Math.cos(lat*Math.PI/180);
  return {latitude:lat-z/north, longitude:lon+x/east, elevation};
}

// Virtual cycling, matching ActivityFIT.swift. A local
// message definition describes the sizes even when a sensor value is absent.
export function fit(ride, {includeCourseMap = true} = {}) {
  if (!ride.sensor || !ride.points.length) throw Error("No measured samples");
  const seconds = ride.points.length;
  const duration = ride.time ?? seconds;
  const ms = Math.round(duration * 1000);
  const start = Math.floor(ride.started / 1000) - 631065600;
  const end = start + seconds;
  if (Math.floor(duration) !== seconds || ms >= 0xffffffff || !Number.isFinite(start) || start < 0 || end >= 0xffffffff ||
      !Number.isFinite(ride.distance) || ride.distance < 0 || Math.round(ride.distance * 100) >= 0xffffffff) {
    throw Error("Invalid ride time or distance");
  }
  const body = [];
  const locals = new Map();
  const option = 0, byte = 2, text = 7, word = 0x84, signed = 0x83, semicircles = 0x85, long = 0x86, serial = 0x8c;
  const width = type => type === word || type === signed ? 2 : type < 3 ? 1 : 4;
  function put(output, value, n) {
    for (let i=0; i<n; i++) output.push((value >>> (8*i)) & 255);
  }
  function message(number, fields) {
    if (!locals.has(number)) {
      const index = locals.size;
      locals.set(number, index);
      body.push(0x40 | index, 0, 0, number, 0, fields.length);
      for (const [id,type,value] of fields) body.push(id, type === text ? value.length + 1 : width(type), type);
    }
    body.push(locals.get(number));
    for (const [,type,value] of fields) {
      if (type === text) {
        body.push(...value, 0);
        continue;
      }
      const n = width(type);
      const isSigned = type === signed || type === semicircles;
      const limit = 2 ** (8*n - (isSigned ? 1 : 0));
      const invalid = type === serial ? 0 : limit - 1;
      const valid = Number.isFinite(value) && value < (type === serial ? limit : invalid) && value >= (isSigned ? -limit : 0);
      put(body, valid ? Math.round(value) : invalid, n);
    }
  }
  function timer(t, action) {
    message(21, [[253,long,t],[0,option,0],[1,option,action],[3,long,0],[4,byte,0]]);
  }
  message(0, [[0,option,4],[1,word,255],[2,word,1],[3,serial,parseInt(ride.id.slice(0,8),16) || 1],
    [4,long,start],[8,text,new TextEncoder().encode("openballern")]]);
  timer(start,0);
  const profile = ride.scene?.route && ride.world && !ride.world.track && !ride.world.roam;
  const mapped = includeCourseMap && hasCourseMap(ride);
  const height = d => sample(ride.scene.route, 7, ((ride.routeOffset ?? 0) + d) % ride.scene.length, 1);
  function fix(t, d) {
    if (!mapped) return null;
    const point = coursePoint(ride, t, d);
    if (!(Math.abs(point.latitude) <= 90 && Math.abs(point.longitude) <= 180 && Number.isFinite(point.elevation))) {
      throw Error("Invalid virtual route position");
    }
    return point;
  }
  function position(point, first) {
    if (!point) return [];
    const lon = Math.round(point.longitude * 2**31 / 180);
    return [[first, semicircles, point.latitude * 2**31 / 180],
            [first+1, semicircles, lon >= 0x7fffffff ? -2147483648 : lon]];
  }
  const firstFix = fix(0, 0), lastFix = fix(seconds, ride.distance);
  function record(t, distance, power, rpm, bpm, speed, grade) {
    const fields = [[253,long,start+t],[3,byte,bpm],[4,byte,rpm],[5,long,distance*100],
      [6,word,speed*1000],[7,word,power],[9,signed,grade*100]];
    const point = t === 0 ? firstFix : t === seconds ? lastFix : fix(t, distance);
    fields.push(...position(point, 0));
    if (point || profile) fields.push([2,word,((point?.elevation ?? height(distance))+500)*5]);
    message(20, fields);
  }
  record(0, 0);
  const averageSpeed = ride.distance / duration;
  let speed = Math.max(averageSpeed, ride.peakSpeed ?? 0), previous = 0;
  for (const [index, point] of ride.points.entries()) {
    const [t,power,rpm,bpm,distance,kph,grade] = point;
    const d = Number(distance);
    if (t !== index + 1 || !Number.isFinite(d) || d < previous || d > ride.distance + .0050001) {
      throw Error("Invalid ride sample");
    }
    previous = d;
    speed = Math.max(speed, kph/3.6);
    record(t, t === seconds ? ride.distance : Math.min(d, ride.distance), power, rpm, bpm, kph/3.6, grade);
  }
  timer(end,4);
  function stats(field) {
    let count = 0, sum = 0, peak = 0;
    for (const point of ride.points) {
      const value = point[field];
      if (!Number.isFinite(value) || value < 0 || value >= 255) continue;
      sum += value;
      peak = Math.max(peak,value);
      count++;
    }
    return [[byte,count ? sum/count : null],[byte,count ? peak : null]];
  }
  const common = [[254,word,0],[253,long,end],[1,option,1],[2,long,start],[7,long,ms],[8,long,ms],
    [9,long,ride.distance*100],[11,word,ride.estimatedCalories]];
  const metrics = [[word,averageSpeed*1000],[word,speed*1000],...stats(3),...stats(2),
    [word,ride.average],[word,ride.peak],[word,ride.ascent]];
  if (profile || (mapped && ride.world.track)) {
    const drop = mapped ? firstFix.elevation - lastFix.elevation : height(0) - height(ride.distance);
    metrics.push([word, Math.max(0, ride.ascent + drop)]);
  }
  const totals = from => metrics.map(([type,n],i) => [from+i,type,n]);
  const startPosition = position(firstFix, 3);
  message(19, [...common,...totals(13),[0,option,9],[24,option,7],[25,option,2],[39,option,58],[41,long,ride.joules],
    ...startPosition,...position(lastFix, 5)]);
  message(18, [...common,...totals(14),[0,option,8],[5,option,2],[6,option,58],[25,word,0],[26,word,1],[28,option,0],[48,long,ride.joules],
    ...startPosition,...position(lastFix, 38)]);
  message(34, [[253,long,end],[0,long,ms],[1,word,1],[2,option,0],[3,option,26],[4,option,1],
    [5,long,end - new Date((end + 631065600)*1000).getTimezoneOffset()*60]]);
  function crc(data) {
    let remainder = 0;
    for (const n of data) {
      remainder ^= n;
      for (let i=0; i<8; i++) remainder = (remainder >>> 1) ^ (remainder & 1 ? 0xa001 : 0);
    }
    return remainder;
  }
  const header = [14,0x20];
  put(header,21223,2);
  put(header,body.length,4);
  header.push(46,70,73,84);
  put(header,crc(header),2);
  put(body,crc(body),2);
  return new Uint8Array(header.concat(body));
}

export const stravaDescription = "Recorded with openballern · https://ballern.finn.wtf\nVirtual Ride. Speed and distance are simulated from recorded power.";

// Pin both rider and linked athlete when the ride starts. The server checks
// the rider, athlete and current consent again before forwarding the FIT.
export function beginStravaUpload(ride, rider, request, wait = () => new Promise(resolve => setTimeout(resolve,2000))) {
  const id = rider();
  if (!id || !ride.sensor || ride.replay) return null;
  const headers = {"X-Rider-ID":id};
  const uploads = "/v1/connections/strava/uploads";
  async function send(path, options = {}) {
    const response = await request(path, {headers, signal:AbortSignal.timeout(45000), ...options});
    if (!response.ok) throw Error("Strava request failed");
    return response.json();
  }
  const linked = send("/v1/connections").then(({providers}) => providers.find(p =>
    p.id === "strava" && p.connected && p.available && !p.importOnly && p.autoUpload === true && p.account
  )?.account).catch(() => null);

  async function finish() {
    const account = await linked;
    if (account === null) return {message:"Couldn’t check Strava settings. No ride was sent."};
    if (!account || !ride.points.length || rider() !== id) return {};
    if (!hasCourseMap(ride)) {
      return {message:"No route map available. Automatic Strava upload skipped."};
    }
    let bytes;
    try { bytes = fit(ride); }
    catch { return {message:"Couldn’t prepare a mapped FIT. Automatic Strava upload skipped."}; }
    if (bytes.length > 8 * 1024 * 1024) return {message:"The FIT exceeds the 8 MB automatic upload limit."};
    const data = new FormData();
    data.append("account",account);
    data.append("name","openballern · Virtual ride");
    data.append("file",new Blob([bytes],{type:"application/octet-stream"}),"ride.fit");
    let result = await send(uploads,{method:"POST", body:data, headers:{...headers,"X-Openballern-Auto-Upload":"1"}});
    const job = result.uploadID;
    for (let i=0; result.status === "processing" && i<6; i++) {
      if (typeof job !== "string" || !/^[1-9][0-9]{0,19}$/.test(job) || result.uploadID !== job) throw Error("Invalid upload ID");
      await wait();
      if (rider() !== id) throw Error("Rider changed");
      result = await send(uploads+"/"+job);
    }
    if (result.status === "duplicate") return {sent:true, message:"Already on Strava."};
    if (result.status === "complete") return {sent:true, message:"Virtual Ride uploaded to Strava."};
    if (result.status === "processing") return {sent:true, message:"Strava is processing your ride. Check your activities on Strava."};
    throw Error("Unexpected upload status");
  }

  // Closing and reopening the summary must never submit a second POST,
  // including when the server accepted the first but its response was lost.
  let receipt;
  return () => receipt ??= finish().catch(() => ({
    message:"Couldn’t confirm the upload. Check Strava before uploading manually."
  }));
}

export async function saveRide(ride) {
  if (!ride.sensor || !ride.points.length) throw Error("No measured samples");
  const {account,post} = await import("./account.js");
  const user = await account();
  if (!user) return false;
  if (!confirm("Save this ride to " + user.name + "’s Companion history? The FIT and CSV include power, cadence and any recorded heart rate.")) return false;
  const bytes = fit(ride, {includeCourseMap: false}); // Companion backups stay map-free.
  let binary = "";
  for (let i=0; i<bytes.length; i+=8192) binary += String.fromCharCode(...bytes.subarray(i,i+8192));
  const body = {
    id:ride.id, date:Math.floor(ride.started/1000), title:ride.plan?.name ?? "Free ride",
    duration:ride.points.length, distance:ride.distance, ascent:ride.ascent, average:ride.average,
    peak:ride.peak, kilojoules:Math.round(ride.joules/1000), input:"Bluetooth",
    mode:ride.plan ? (ride.plan.test ? ride.plan.name : "ERG workout") : "Free ride",
    courseName:ride.world.name, csv:ride.csv(), fit:btoa(binary)
  };
  await post(user,"companion/rides",body);
  return true;
}
