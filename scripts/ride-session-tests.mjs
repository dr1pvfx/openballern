// Run from the checkout root after scripts/ride-lab.sh web.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { Ride, roadStep, targetFor } from "../Platforms/web/session.js";
import { Bike, indoorBike } from "../Platforms/web/bike.js";
import { fit } from "../Platforms/web/activity.js";
import { readScene, readBike } from "../Platforms/web/scene.js";

const asset = name => readFileSync("dist/ride-lab/web/" + name);
const { worlds, plans, bikes } = JSON.parse(asset("rides.json"));
assert.equal(worlds.length, 8);
assert.equal(plans.length, 9);
assert.equal(bikes.length,14);
for (const [i,bike] of bikes.entries()) {
  const b = gunzipSync(asset("bike-" + String(i).padStart(2,"0") + ".gz"));
  const model = readBike(b.buffer.slice(b.byteOffset,b.byteOffset+b.byteLength));
  assert.equal(model.phases,96);
  assert.ok(model.poses.every(Number.isFinite),bike.name);
  let kit = false;
  for (let j=0; j<model.vertices.length; j+=20) {
    const bone = model.vertices[j+19];
    if (bone < 4 || bone > 35) assert.fail(bike.name+" has an invalid joint");
    if (model.vertices[j+15] === 1) kit = true;
  }
  assert.ok(kit, bike.name+" has no jersey");
}
let offset = 0;
const scenes = worlds.map((world, i) => {
  assert.equal(world.first, offset);
  offset += world.length / 100;
  const bytes = gunzipSync(asset("world-" + i + ".gz"));
  const scene = readScene(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset+bytes.byteLength),world);
  const replay = new Ride(scene,null,{replay:true});
  replay.time = (scene.samples - 2) / 10;
  replay.advance(.2,0);
  assert.ok(replay.done, world.name);
  return scene;
});
assert.equal(offset,1000);
const scene = scenes[0];
assert.equal(targetFor(plans[0].blocks[2],240),216);
assert.equal(targetFor(plans[6].blocks[0],300),80);
assert.equal(targetFor(plans[7].blocks[1],300),50);
assert.equal(targetFor(plans[8].blocks[4],300),null);
const ride = new Ride(scene, null, {plan:plans[0],ftp:240});
ride.advance(300.05,200);
assert.equal(ride.points.length,300);
assert.equal(ride.points[299][1],132);
assert.equal(ride.target,180);
assert.ok(Math.abs(ride.blockTime - .05)<1e-8);
ride.skip();
for (let i=0; i<10; i++) ride.shift(1);
assert.equal(ride.target,281);
ride.advance(5000,200);
assert.ok(ride.done && ride.skipped);
assert.equal(ride.points.length,1860);
assert.equal(ride.csv().trim().split("\n").length,1861);
const test = new Ride(scene, null, {plan:plans[8]});
test.skip();
assert.equal(test.index,0);
test.advance(1200,0);
assert.equal(test.target,null);
test.advance(1200,275);
assert.equal(test.points.at(-1)[1],275);
assert.equal(test.target,99);
assert.throws(() => fit(test));
const timer = new Ride(scene,null);
timer.distance = 251;
timer.crossings(249,.1);
timer.time = 10;
timer.distance = 451;
timer.crossings(449,.1);
assert.equal(timer.best,10);
timer.distance = 8001;
timer.crossings(7999,.1);
assert.equal(timer.laps[0],10.05);

for (const [watts, grade, kmh] of [[200,0,34.136433],[200,5,15.011634],[0,-5,49.884431]]) {
  let speed = 0;
  for (let n=0; n<3000; n++) [speed] = roadStep(speed,watts,grade,.1,84);
  assert.ok(Math.abs(speed*3.6-kmh) < .0005);
}
assert.ok(roadStep(7,180,6,.1,69)[0] > roadStep(7,180,6,.1,90)[0]);
if (process.env.OPENBALLERN_PHYSICS_WASM) {
  const {instance} = await WebAssembly.instantiate(readFileSync(process.env.OPENBALLERN_PHYSICS_WASM));
  const portable = new Ride(scene,null);
  const native = new Ride(scene,instance.exports);
  for (let i=0; i<3600; i++) {
    const watts = [100,320,0,190][Math.floor(i/60)%4];
    portable.advance(1,watts);
    native.advance(1,watts);
    assert.ok(Math.abs(portable.distance-native.distance) < .001, "distance divergence at "+i);
  }
  assert.equal(native.laps.length,portable.laps.length);
  assert.ok(native.laps.length > 1);
}

const packet = (...bytes) => new DataView(new Uint8Array(bytes).buffer);
assert.deepEqual(indoorBike(packet(0x44,2,0,0,171,0,186,0,142)), {watts:186,rpm:85.5,bpm:142});
assert.deepEqual(indoorBike(packet(0x41,0,255,255)), {watts:0});
assert.deepEqual(indoorBike(packet(0x44,0,0)), {});
const bike = new Bike(() => {});
bike.channel = {value:packet(0x41,0,110,0)};
bike.receive({target:bike.channel});
assert.equal(bike.sample(),null);
bike.channel.value = packet(5,0,180,0);
bike.receive({target:bike.channel});
assert.deepEqual(bike.sample(),{watts:110,rpm:90,bpm:null});
assert.equal(bike.sample(performance.now()+3000),null);
const measured = new Ride(scene,null,{sensor:true});
measured.advance(1,null);
assert.equal(measured.time,0);
measured.advance(3,bike.sample());
assert.deepEqual(measured.points[0].slice(0,4),[1,110,90,null]);
const file = fit(measured);
assert.equal(String.fromCharCode(...file.slice(8,12)), ".FIT");
assert.equal(new DataView(file.buffer).getUint32(4,true)+16,file.length);
let crc = 0;
for (let i=0; i<file.length; i++) {
  crc ^= file[i];
  for (let j=0; j<8; j++) crc = crc & 1 ? (crc >>> 1) ^ 0xa001 : crc >>> 1;
  if (i === 13) assert.equal(crc,0);
}
assert.equal(crc,0);
console.log("Eight world replays, interval boundaries, controls, timing, physics, telemetry, CSV and FIT passed.");
