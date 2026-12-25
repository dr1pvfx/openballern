import { sample } from "./scene.js";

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
  // Only built-in worlds supply a profile. Omit real-world elevation along
  // with the route, including for steered free roam.
  const profile = ride.scene?.route && ride.world && !ride.world.track && !ride.world.roam;
  const local = d => ((ride.routeOffset ?? 0) + d) % ride.scene.length;
  const height = d => sample(ride.scene.route, 7, local(d), 1);
  // Same Calgary placement as ActivityFIT. Only the simulated oval has
  // a fixed map here. Never use a rider's location or a real route.
  const oval = includeCourseMap && profile && ride.world.id === "glenmore" && ride.distance > 0;
  function position(d, first) {
    if (!oval) return [];
    const {route, length} = ride.scene;
    const relative = axis => sample(route, 7, local(d), axis) -
      (route[axis] + sample(route, 7, length / 2, axis)) / 2;
    const lat = 51.00569 - relative(0) / 111248;
    const lon = -114.10315 - relative(2) / 70190;
    if (!(Math.abs(lat) <= 90 && Math.abs(lon) < 180)) throw Error("Invalid velodrome position");
    return [[first, semicircles, lat * 2**31 / 180], [first+1, semicircles, lon * 2**31 / 180]];
  }
  function record(t, distance, power, rpm, bpm, speed, grade) {
    const fields = [[253,long,start+t],[3,byte,bpm],[4,byte,rpm],[5,long,distance*100],
      [6,word,speed*1000],[7,word,power],[9,signed,grade*100]];
    fields.push(...position(distance, 0));
    if (profile) fields.push([2,word,(height(distance)+500)*5]);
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
  if (profile) metrics.push([word, Math.max(0, ride.ascent + height(0) - height(ride.distance))]);
  const totals = from => metrics.map(([type,n],i) => [from+i,type,n]);
  const startPosition = position(0, 3);
  message(19, [...common,...totals(13),[0,option,9],[24,option,7],[25,option,2],[39,option,58],[41,long,ride.joules],
    ...startPosition,...position(ride.distance, 5)]);
  message(18, [...common,...totals(14),[0,option,8],[5,option,2],[6,option,58],[25,word,0],[26,word,1],[28,option,0],[48,long,ride.joules],
    ...startPosition,...position(ride.distance, 38)]);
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
