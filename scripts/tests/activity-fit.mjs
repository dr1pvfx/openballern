// Run with node scripts/tests/activity-fit.mjs. No ride assets or hardware required.
import assert from "node:assert/strict";
import { fit, beginStravaUpload, stravaDescription } from "../../Platforms/web/activity.js";
import { Ride } from "../../Platforms/web/session.js";
import { buildTrack, routeVariant, district } from "../../Platforms/web/routes.js";

// Read the definitions from the file so the assertions use FIT field numbers,
// independent of field order and the writer's local message assignments.
function decode(file) {
  const data = Buffer.from(file);
  assert.equal(data.toString("ascii", 8, 12), ".FIT");
  assert.equal(data.readUInt32LE(4) + 16, data.length);
  let crc = 0;
  for (const byte of data) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ (crc & 1 ? 0xa001 : 0);
  }
  assert.equal(crc, 0);
  const layouts = [], messages = {};
  let i = data[0];
  while (i < data.length - 2) {
    const header = data[i++], local = header & 15;
    if (header & 64) {
      const number = data.readUInt16LE(i + 2), count = data[i + 4];
      i += 5;
      const fields = [];
      for (let n = 0; n < count; n++, i += 3) fields.push([data[i], data[i + 1], data[i + 2]]);
      layouts[local] = {number, fields};
    } else {
      const {number, fields} = layouts[local];
      const values = {};
      for (const [field, size, type] of fields) {
        values[field] = type === 7 ? data.toString("utf8", i, i + size) :
          type === 0x85 ? data.readInt32LE(i) : data.readUIntLE(i, size);
        i += size;
      }
      (messages[number] ??= []).push(values);
    }
  }
  assert.equal(i, data.length - 2);
  return messages;
}

const route = new Float32Array(32 * 7);
for (let i = 0; i < 32; i++) route[i * 7 + 1] = 50 - i / 5;
const ride = {
  id: "ffffffff-0000-4000-8000-000000000000", sensor: true, started: 1700000000000,
  world: {}, scene: {route, length: 31}, routeOffset: 3, time: 2.5, distance: 25,
  joules: 603.25, average: 241, peak: 270, peakSpeed: 10.317, estimatedCalories: 1, ascent: 0,
  points: [[1, 220, 90, null, "9.90", "36.00", "-1.50"], [2, 270, 80, 140, "20.00", "36.00", "1.00"]]
};
const file = decode(fit(ride));
assert.equal(file[0][0][8], "openballern\0");
assert.equal(file[0][0][3], 0xffffffff);
const records = file[20], [lap] = file[19], [session] = file[18], [activity] = file[34];
assert.deepEqual(records.map(r => r[253]), [1068934400, 1068934401, 1068934402]);
assert.deepEqual(records.map(r => r[5]), [0, 990, 2500]);
assert.deepEqual(records.map(r => r[7]), [65535, 220, 270]);
assert.deepEqual(records.map(r => r[3]), [255, 255, 140]);
assert.deepEqual(records.map(r => r[2]), [2747, 2737, 2722]);
assert.ok(records.every(r => r[0] == null && r[1] == null));
assert.equal(records[0][9], 32767);
assert.equal(records[1][9], 65536 - 150);
assert.deepEqual([lap[25], lap[39], session[5], session[6]], [2, 58, 2, 58]);
assert.deepEqual([session[16], session[18]], [140, 85]);
assert.deepEqual([lap[13], session[14]], [10000, 10000]);
assert.deepEqual([lap[14], session[15]], [10317, 10317]);
assert.deepEqual([lap[22], session[23]], [5, 5]);
assert.deepEqual([lap[41], session[48]], [603, 603]);
assert.equal(activity[0], 2500);
for (const summary of [lap, session]) {
  assert.deepEqual([summary[7], summary[8], summary[9], summary[11]], [2500, 2500, 2500, 1]);
}
for (const world of [{track: true}, {roam: true}]) {
  const privateFile = decode(fit({...ride, world}));
  assert.ok(privateFile[20].every(r => r[0] == null && r[1] == null && r[2] == null));
  assert.equal(privateFile[18][0][6], 58);
  assert.equal(privateFile[18][0][23], undefined);
}
assert.throws(() => fit({...ride, distance: 18}), /Invalid ride sample/);
assert.throws(() => fit({...ride, time: 3}), /Invalid ride time/);

// A start on the west bend, one lap, then the home straight.
const track = new Float32Array(401 * 7);
track[200 * 7] = -66;
track[300 * 7 + 2] = 81;
const oval = {...ride, world:{id:"glenmore"}, scene:{route:track, length:400}, routeOffset:300,
  distance:500, points:[[1,220,90,120,400,36,0],[2,230,92,125,500,36,0]]};
const mapped = decode(fit(oval));
const [a,b,c] = mapped[20], [ovalLap] = mapped[19], [ovalSession] = mapped[18];
assert.deepEqual([ovalLap[25],ovalLap[39],ovalSession[5],ovalSession[6]], [2,58,2,58]);
assert.deepEqual([a[0],a[1]], [b[0],b[1]]);
assert.ok(Math.abs(a[0]*180/2**31 - 51.005393) < 0.000001);
assert.ok(Math.abs(a[1]*180/2**31 + 114.104304) < 0.000001);
assert.ok(c[1] > a[1]);
for (const [summary, end] of [[ovalLap,5],[ovalSession,38]]) {
  assert.deepEqual([summary[3],summary[4],summary[end],summary[end+1]], [a[0],a[1],c[0],c[1]]);
}
assert.ok(decode(fit(oval, {includeCourseMap:false}))[20].every(r => r[0] == null && r[1] == null));

// Exercise the hosted client with an in-memory Strava connection and no network.
assert.equal(stravaDescription, "Recorded with openballern · https://ballern.finn.wtf\nVirtual Ride. Speed and distance are simulated from recorded power.");
const athlete = {id:"strava", connected:true, available:true, autoUpload:true, account:"345"};
const uploads = "/v1/connections/strava/uploads";
function startUpload(recording = oval, provider = athlete, receipt = {status:"processing",uploadID:"123"}) {
  const calls = [];
  let user = "rider";
  const finish = beginStravaUpload(recording, () => user, async (path, options) => {
    calls.push({path, ...options});
    if (path === "/v1/connections") return Response.json({providers:[provider]});
    if (path === uploads) {
      if (!receipt) throw Error("Response lost");
      return Response.json(receipt);
    }
    return Response.json({status:"complete",uploadID:"123"});
  }, async () => {});
  return {calls, finish, signIn:id => { user = id; }};
}
const upload = startUpload();
assert.equal(upload.calls.length,1);
const sent = upload.finish();
assert.equal(upload.finish(),sent);
assert.equal((await sent).sent,true);
assert.equal(upload.finish(),sent);
assert.deepEqual(upload.calls.map(call => call.path),["/v1/connections",uploads,uploads+"/123"]);
assert.ok(upload.calls.every(call => call.headers["X-Rider-ID"] === "rider"));
const [,submission,poll] = upload.calls;
assert.equal(submission.method,"POST");
assert.equal(submission.headers["X-Openballern-Auto-Upload"],"1");
assert.equal(submission.headers["Content-Type"],undefined);
assert.equal(poll.method,undefined);
assert.equal(poll.headers["X-Openballern-Auto-Upload"],undefined);
assert.equal(submission.body.get("account"),"345");
assert.equal(submission.body.get("file").name,"ride.fit");
assert.deepEqual(decode(await submission.body.get("file").arrayBuffer()),mapped);
let offlineCalls = 0;
const offline = () => {offlineCalls++;};
assert.equal(beginStravaUpload(oval,()=>null,offline),null);
assert.equal(beginStravaUpload({...oval, replay:true},()=>"rider",offline),null);
assert.equal(beginStravaUpload({...oval, sensor:false},()=>"rider",offline),null);
assert.equal(offlineCalls,0);
for (const setting of [{autoUpload:false},{autoUpload:undefined},{importOnly:true},{connected:false},{available:false},{account:""}]) {
  const disabled = startUpload(oval,{...athlete,...setting});
  assert.deepEqual(await disabled.finish(),{});
  assert.equal(disabled.calls.length,1);
}
for (const next of [null,"another rider"]) {
  const changed = startUpload();
  changed.signIn(next);
  assert.deepEqual(await changed.finish(),{});
  assert.equal(changed.calls.length,1);
}
const unmapped = startUpload(ride);
assert.match((await unmapped.finish()).message,/map/);
assert.equal(unmapped.calls.length,1);
for (const receipt of [null,{status:"processing",uploadID:"../invalid"}]) {
  const uncertain = startUpload(oval,athlete,receipt);
  assert.match((await uncertain.finish()).message,/Check Strava/);
  await uncertain.finish();
  assert.equal(uncertain.calls.length,2);
}
const duplicate = startUpload(oval,athlete,{status:"duplicate"});
assert.equal((await duplicate.finish()).sent,true);
assert.equal(duplicate.calls.length,2);
console.log("Automatic Strava upload, consent, mapped FIT, account changes and receipt handling passed.");

// A translating road must not jump to its start when crossing the seam.
const road = new Float32Array(32 * 7);
for (let i=0; i<=31; i++) road[7*i+2] = -i;
const straight = {...ride, world:{id:"neonstraight"}, scene:{route:road,length:31}, routeOffset:28};
const degrees = n => n*180/2**31;
const street = decode(fit(straight));
assert.ok(Math.abs((degrees(street[20][2][0])-degrees(street[20][0][0]))*111195-25) < 0.02);
assert.equal(street[18][0][6], 58);
const circuit = {...ride, world:{id:"gptest",circuit:{lat:52,lon:9}}, routeOffset:0};
const grid = decode(fit(circuit))[20][0];
assert.ok(Math.abs(degrees(grid[0])-52)<1e-7 && Math.abs(degrees(grid[1])-9)<1e-7);

// Reverse GPX with a non-zero start, ending precisely at the finish.
const gpx = buildTrack([{lat:50,lon:9,ele:200,d:0},{lat:50,lon:9.001,ele:210,d:72}],72,"gpx-test","Test");
gpx.ids = ["gps","reverse","return","both"];
const reverse = routeVariant(gpx,true,false);
const imported = {...ride, scene:reverse, world:reverse.world, routeOffset:47};
const gps = decode(fit(imported));
assert.ok(gps[20][0][1] > gps[20][2][1]);
assert.ok(Math.abs(degrees(gps[20][2][1])-9) < 1e-7);
assert.equal(gps[20][2][2], 3500);
assert.ok(decode(fit(imported,{includeCourseMap:false}))[20].every(r => r[0] == null && r[2] == null));

for (const atlas of [false,true]) {
  const scene = district();
  if (atlas) scene.coordinates = (x,z) => ({latitude:52-z/111195, longitude:9+x/68460});
  const roaming = new Ride(scene,null,{sensor:true});
  roaming.advance(3.4,{watts:240,rpm:85});
  assert.equal(roaming.roamTrace.length,4);
  const journey = decode(fit(roaming));
  assert.equal(journey[18][0][6],58);
  assert.equal(journey[20].length,4);
  assert.equal(journey[18][0][38],journey[20].at(-1)[0]);
  assert.ok(journey[20][0][0] < journey[20][1][0] && journey[20][1][0] < journey[20].at(-1)[0]);
  if (atlas) assert.ok(Math.abs(degrees(journey[20][0][0])-52)<1e-7);
  assert.ok(decode(fit(roaming,{includeCourseMap:false}))[20].every(r => r[0] == null && r[2] == null));
  roaming.roamTrace = null;
  assert.throws(() => fit(roaming), /Missing free-roam/);
}
console.log("Mapped straight, circuit, GPX, district and Atlas FIT exports passed.");

const sessionRide = new Ride({...ride.scene, world: {length: 31}}, null, {sensor: true});
sessionRide.advance(2.5, {watts: 350, rpm: 90});
const measured = decode(fit(sessionRide));
assert.ok(sessionRide.peakSpeed > Number(sessionRide.points.at(-1)[5]) / 3.6);
assert.equal(measured[18][0][15], Math.round(sessionRide.peakSpeed * 1000));
assert.equal(measured[18][0][48], 875);
assert.equal(measured[20].at(-1)[5], Math.round(sessionRide.distance * 100));
console.log("Virtual cycling FIT timing, distance, energy, elevation, privacy and CRC passed.");

const plan = {name:"Spin", blocks:[{name:"Steady", seconds:5, percent:70}]};
const spin = new Ride({...ride.scene, world:{length:31}}, null, {sensor:true, plan});
spin.advance(5.25, {watts:180, rpm:85});
assert.equal(spin.done, false);
assert.equal(spin.freeRide, true);
assert.equal(spin.gear, 1);
assert.equal(spin.target, null);
assert.equal(spin.points[4][8], 154);
assert.equal(spin.workoutStats.time, 5);
assert.equal(spin.workoutStats.average, 180);
spin.shift(1);
assert.equal(spin.gear, 1, "Read-only sensor rides cannot shift");
spin.control = true;
spin.shift(1);
assert.equal(spin.gear, 2);
spin.advance(3, {watts:240, rpm:95});
assert.equal(spin.workoutStats.peak, 180);
assert.ok(spin.distance > spin.workoutStats.distance);
assert.equal(spin.points[5][8], null);
const combined = decode(fit(spin));
assert.equal(combined[18].length, 1);
assert.equal(combined[18][0][8], 8250);
assert.deepEqual(combined[21].map(event => event[1]), [0, 4]);
assert.deepEqual(combined[20].slice(1).map(record => record[7]), [180,180,180,180,180,240,240,240]);
assert.equal(combined[20].at(-1)[5], Math.round(spin.distance * 100));
console.log("Workout and subsequent free riding share one FIT recording.");
