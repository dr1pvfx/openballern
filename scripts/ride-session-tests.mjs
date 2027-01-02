// Run from the checkout root after scripts/ride-lab.sh web.
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { Ride, rideTrends, gamepadInput, roadStep, targetFor, workoutCallout } from "../Platforms/web/session.js";
import { Bike, indoorBike } from "../Platforms/web/bike.js";
import { fit } from "../Platforms/web/activity.js";
import "./tests/activity-fit.mjs";
import "./tests/ride-display.mjs";
import "./tests/ride-graphics.mjs";
import {checkTyreCatalogue} from "./tests/ride-presets.mjs";
import { readScene, readBike, trackBank, circuitLift } from "../Platforms/web/scene.js";
import { virtualCourses } from "../Website/assets/worlds.js";

const padFixture={buttons:[],axes:[.1]};
assert.deepEqual(gamepadInput(padFixture),{steer:0,brake:0});
padFixture.buttons[6]={value:.65};
padFixture.axes[0]=-1;
assert.deepEqual(gamepadInput(padFixture),{steer:-1,brake:.65});
padFixture.buttons[15]={value:1};
assert.deepEqual(gamepadInput(padFixture),{steer:1,brake:.65});

const asset = name => readFileSync("dist/ride-lab/web/" + name);
const { worlds, plans, bikes, training, winter, phases } = JSON.parse(asset("rides.json"));
assert.equal(worlds.length, 186);
// Companion keeps its gallery order. Match by ID so an index change cannot
// silently select a different course for a saved profile or a scheduled ride.
assert.equal(virtualCourses.length,worlds.length);
for (const {id,name,length,ascent,theme} of worlds) {
  const course = virtualCourses.find(course=>course[0]===id);
  if (theme === "grandPrix") {
    assert.deepEqual(course.slice(0,5),[id,name,length/1000,null,theme]);
    assert.match(course[5],/^M[0-9 ,]+Z$/);
  } else assert.deepEqual(course,[id,name,length/1000,ascent,theme]);
}
assert.equal(worlds.filter(w=>!w.circuit && w.flat).length,9);
assert.equal(worlds.some(w=>w.straight),false);
assert.equal(plans.length, 9);
assert.equal(bikes.length,14);
import { solvePose, proportions, fitRider } from "../Platforms/web/fitting.js";
import { assemble, decodePack } from "../Platforms/web/studio.js";
const {fits,rigs,rewardBikes,unlocks,riderChoices,bikeChoices}=JSON.parse(asset("rides.json"));
assert.equal(unlocks.length,100);
assert.equal(rewardBikes.length,26);
for (const bike of rewardBikes) assert.ok(unlocks[bike.level-1].includes(bike.name));
const styleFile=path=>{
  const b=gunzipSync(asset(path));
  return decodePack(b.buffer.slice(b.byteOffset,b.byteOffset+b.byteLength));
};
const apparel=styleFile("rider.gz");
for (const f of riderChoices) for (const value of f.options) assert.ok(apparel.index[f.key][value]);
let worst=0;
function compare(body,index,f) {
  const shape=proportions({height:fits[f][0],weight:fits[f][1]});
  for (let phase=0;phase<body.phases;phase++) {
    const bones=solvePose(rigs[index],shape,phase*2*Math.PI/body.phases);
    bones.forEach((matrix,j)=>matrix.forEach((v,k)=>{
      const diff=Math.abs(v-body.poses[phase*512+j*16+k]);
      worst=Math.max(worst,diff);
    }));
  }
}
assert.equal(fits.length,5);
for(let f=1;f<fits.length;f++) for(let i=0;i<14;i++) {
  const b=gunzipSync(asset("fit-"+f+"-"+String(i).padStart(2,"0")+".gz"));
  const body=readBike(b.buffer.slice(b.byteOffset,b.byteOffset+b.byteLength));
  compare(body,i,f);
  assert.equal(body.phases,96);
  assert.ok(body.poses.every(Number.isFinite));
}
for (const [i,bike] of bikes.entries()) {
  const b = gunzipSync(asset("bike-" + String(i).padStart(2,"0") + ".gz"));
  const model = readBike(b.buffer.slice(b.byteOffset,b.byteOffset+b.byteLength));
  compare(model,i,0);
  const pack=styleFile("style-"+String(i).padStart(2,"0")+".gz");
  checkTyreCatalogue(pack.index.tyres);
  for (const f of bikeChoices) for (const value of f.options) {
    const patch=pack.index[f.key]?.[value];
    assert.ok(patch && patch.offset+20*patch.count<=pack.triangles.length,f.key+" · "+value);
    for(let n=0;n<patch.remove.length;n+=2) assert.ok(patch.remove[n]+patch.remove[n+1]<=rigs[i].bikeVertices);
  }
  for(const reward of rewardBikes.filter(b=>b.model===i)) {
    const mesh=assemble(model.vertices,rigs[i],[],[{pack,key:"catalogueBike",value:reward.id},
      {pack:apparel,key:"hair",value:"Braid",rider:true}]);
    assert.ok(mesh.length>0 && mesh.length%60===0);
  }
  for(const measurements of [{height:120,weight:38,fat:16},{height:225,weight:130,fat:39}]) {
    const fitted=fitRider({...model,vertices:model.vertices.slice(),poses:model.poses.slice()},rigs[i],measurements);
    assert.ok(fitted.poses.every(Number.isFinite));
  }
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
  if (!world.circuit) offset += world.length / 100;
  const bytes = gunzipSync(asset("world-" + i + ".gz"));
  const scene = readScene(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset+bytes.byteLength),world);
  if (world.id === "gpnordschleife") {
    assert.equal(i,185);
    assert.equal(world.length,20832);
    assert.equal(world.circuit.banks.length,2);
    for(const d of [12120,17045]) {
      assert.equal(circuitLift(world.circuit,d,0,world.length),0);
      assert.ok(circuitLift(world.circuit,d,-4,world.length)<-.82);
      assert.ok(circuitLift(world.circuit,d,4,world.length)>.49);
    }
    assert.equal(world.circuit.sections[0].start,0);
    assert.ok(world.circuit.sections.some(s=>s.name==="Döttinger Höhe"));
    assert.ok(world.ascent>400 && world.ascent<650);
  }
  if (world.flat) {
    assert.equal(world.ascent,0);
    const steady = new Ride(scene,null,{sensor:true},world.length - 5);
    steady.advance(120,{watts:185,rpm:85});
    assert.ok(steady.position < steady.distance && steady.speed > 0);
    assert.equal(steady.ascent,0);
    let left=false, right=false;
    for (let d=0; d<=world.length; d++) {
      const row = 7*d;
      assert.equal(scene.route[row+1],scene.route[1],world.name);
      assert.equal(scene.route[row+6],0,world.name);
      const headingX = scene.route[row+3];
      left ||= headingX < -0.1;
      right ||= headingX > 0.1;
    }
    if (world.group === "Flat · 0%") {
      assert.ok(left && right,world.name);
      assert.deepEqual(scene.route.slice(0,7),scene.route.slice(-7),world.name);
    }
  }
  const replay = new Ride(scene,null,{replay:true});
  replay.time = (scene.samples - 2) / 10;
  replay.advance(.2,0);
  assert.ok(replay.done, world.name);
  if (world.circuit) {
    assert.deepEqual(scene.route.slice(0,7),scene.route.slice(-7),world.name);
    const ride = new Ride(scene,null,{sensor:true,traffic:true},world.length - 2);
    ride.advance(15,{watts:240,rpm:85});
    assert.ok(ride.position < ride.distance && ride.lapStart > 0,world.name);
    assert.equal(ride.laps.length,0); // Joined just before the line.
    assert.ok(!ride.car);
    return null; // Release the resident circuit geometry before the next download.
  }
  return scene;
});
assert.equal(offset,3004);
{
  const oval = scenes[24], {world,route} = oval;
  assert.equal(world.id,"glenmore");
  assert.equal(world.group,"Track");
  assert.deepEqual([world.length,world.sprintStart,world.sprintEnd],[400,200,400]);
  assert.deepEqual(route.slice(0,7),route.slice(-7));
  assert.ok(route[200*7] < route[0]-60);
  for (let meter=1; meter<=400; meter++) {
    const i=meter*7;
    const chord=Math.hypot(route[i]-route[i-7],route[i+2]-route[i-5]);
    assert.ok(Math.abs(chord-1)<.00002);
  }
  for (const meter of [0,100,200,300,400]) {
    assert.ok(Math.abs(trackBank(meter)*180/Math.PI-(meter%200 ? 29 : 3))<1e-6);
  }
  const timed=new Ride(oval,null,{sensor:true,traffic:true});
  const effort={watts:185,rpm:85};
  for (let second=0;second<180;second++) {
    timed.advance(1,effort);
    assert.deepEqual(timed.traffic([]),[]);
    assert.equal(timed.laps.length,Math.floor(timed.distance/400));
    assert.equal(timed.sprint !== null,timed.position >= 200);
  }
  assert.ok(timed.laps.length>=3 && timed.best>0 && timed.best<Math.min(...timed.laps));
  assert.equal(timed.ascent,0);
  assert.equal(timed.done,false);
  const partial=new Ride(oval,null,{sensor:true},151);
  partial.pace=20;
  partial.advance(3,effort);
  assert.equal(partial.banded,false);
  partial.advance(38,effort);
  assert.equal(partial.laps.length,0);
  assert.ok(partial.courseDistance>=400);
  const replay=new Ride(oval,null,{replay:true});
  replay.advance(100,0);
  assert.ok(replay.done && replay.best>0 && replay.laps.length===1);
}
const scene = scenes[0];
const calories = new Ride(scene, null, {sensor:true});
assert.equal(calories.estimatedCalories, 0);
calories.advance(30, {watts:190, rpm:83});
assert.equal(calories.estimatedCalories, 6);
calories.advance(60, {watts:0, rpm:0});
assert.equal(calories.estimatedCalories, 6);
calories.advance(600, {watts:200, rpm:85});
assert.equal(calories.estimatedCalories, 137);

const joiner = new Ride(scene,null,{},scene.length-2);
assert.equal(joiner.distance,0);
assert.equal(joiner.position,scene.length-2);
joiner.advance(1,180);
assert.ok(joiner.position<10 && joiner.distance>joiner.position);
assert.deepEqual(joiner.laps,[],"Crossing the line after a partial lap earns no lap");
const finish = new Ride({...scene,world:{...scene.world,track:true}},null,{},scene.length-2);
finish.advance(1,180);
assert.equal(finish.position,scene.length);
assert.equal(finish.distance,2);
assert.ok(finish.done);

assert.equal(workoutCallout(new Ride(scene,null)),null);
const repeated = new Ride(scene,null,{plan:plans[2],ftp:200});
repeated.skip();
assert.equal(workoutCallout(repeated).title,"Hard effort · 1 of 5");
repeated.skip();
repeated.skip();
assert.equal(workoutCallout(repeated).title,"Hard effort · 2 of 5");
repeated.assessment.interrupted = true; // Restored rides cannot earn a test result.
assert.ok(workoutCallout(repeated));
for (const plan of [...plans,...training,...winter]) {
  const guided = new Ride(scene,null,{plan,ftp:200,thresholdHR:170});
  assert.ok(workoutCallout(guided),plan.name);
  for (const [index,block] of plan.blocks.entries()) {
    guided.index = index;
    if (block.seconds < 20) continue;
    const cue = workoutCallout(guided);
    if (guided.heartGoal) assert.ok(cue.title.includes(guided.heartGoal+" bpm"));
    else if (guided.target) assert.ok(cue.message.includes(guided.target+" W"),plan.name);
    else assert.equal(cue.title,"Self-paced");
  }
}
const coached = new Ride(scene,null,{sensor:true,ftp:200,plan:{blocks:[
  {seconds:750,percent:92},{seconds:90,percent:100,absolute:true},
  {seconds:12,percent:150},{seconds:10,percent:45},{seconds:60,percent:50}
]}});
const measuredPower = {watts:184,rpm:86,bpm:145};
coached.advance(40,measuredPower);
assert.equal(workoutCallout(coached).kind,"praise");
coached.advance(6,{watts:0,rpm:0});
assert.equal(workoutCallout(coached).kind,"praise");
coached.advance(84,{watts:145,rpm:85});
assert.equal(workoutCallout(coached).title,"Below target");
coached.advance(90,{watts:184,rpm:45});
assert.equal(workoutCallout(coached).title,"Reset");
coached.advance(90,{watts:210,rpm:90});
assert.equal(workoutCallout(coached).title,"Above target");
coached.advance(410,measuredPower);
assert.equal(workoutCallout(coached),null);
assert.equal(coached.lastDrinkBreak,0);
coached.advance(22,measuredPower);
assert.equal(workoutCallout(coached).countdown,8);
coached.shift(1);
assert.equal(workoutCallout(coached).message,"Ease to 105 W for 1 min 30 s.");
coached.advance(24,measuredPower);
assert.equal(workoutCallout(coached).kind,"drink");
coached.skip();
assert.equal(workoutCallout(coached).title,"Quick effort");
coached.advance(5,measuredPower);
assert.equal(workoutCallout(coached),null);
coached.skip();
assert.equal(workoutCallout(coached),null);
coached.skip();
assert.equal(workoutCallout(coached).title,"Cool down");
coached.skip();
assert.equal(workoutCallout(coached),null);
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
assert.equal(workoutCallout(test).title,"Self-paced");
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
console.log("All 186 course replays, interval boundaries, controls, timing, physics, telemetry, CSV and FIT passed.");

import { buildTrack, routeVariant, district, districtTile } from "../Platforms/web/routes.js";
import { Assessment, wake } from "../Platforms/web/session.js";
import { ERGRecovery, Controller, gradeTarget, loadPacket } from "../Platforms/web/trainer.js";

assert.equal(wake(1,0),0);
assert.ok(wake(3,0)>wake(10,0));
assert.ok(wake(3,0)>wake(3,1));
assert.ok(wake(8,0,true)>0);
assert.ok(roadStep(12,200,0,.1,84,.2)[0]>roadStep(12,200,0,.1,84)[0]);
const ramp=new Assessment();
ramp.add(300,59.9,true);
assert.equal(ramp.estimate(true),null);
ramp.add(300,.1,true);
ramp.add(400,30,true);
ramp.add(200,40,true);
assert.equal(ramp.estimate(true),263);
const twenty=new Ride(scene,null,{sensor:true,plan:plans[8]});
twenty.advance(2400,{watts:240,rpm:95});
assert.equal(twenty.assessment.estimate(false),228);
const interrupted=new Ride(scene,null,{sensor:true,plan:plans[7]});
interrupted.advance(360,{watts:240,rpm:80});
assert.equal(interrupted.assessment.estimate(true),180);
interrupted.interrupt();
assert.equal(interrupted.assessment.estimate(true),null);
const route=buildTrack([{lat:52,lon:9,ele:20,d:0},{lat:52.001,lon:9,ele:25,d:111}],111,"gpx-test","Climb");
route.ids=["gpx-test","gpx-reverse","gpx-return","gpx-reverse-return"];
const downhill=routeVariant(route,true,false);
assert.equal(downhill.world.id,"gpx-reverse");
assert.equal(downhill.world.ascent,0);
assert.ok(downhill.route[6]<0 && downhill.route[5]>0);
assert.equal(downhill.anchor,route.anchor);
assert.ok(Math.abs(downhill.startGPS.lat-52.001)<.000001);
const bothWays=routeVariant(route,false,true);
assert.equal(bothWays.world.id,"gpx-return");
assert.equal(bothWays.length,227);
assert.equal(bothWays.world.ascent,5);
assert.ok(Math.abs(bothWays.route[7*227]+2.96)<.001);
assert.equal(bothWays.route[7*227+1],0);
for (let d=110;d<117;d++) {
  const change=k=>bothWays.route[7*d+k]-bothWays.route[7*d+7+k];
  assert.ok(Math.hypot(change(0),change(2))<1.1);
  assert.ok(Math.abs(Math.hypot(bothWays.route[7*d+3],bothWays.route[7*d+5])-1)<.001);
}
const turning=new Ride(bothWays,null);
turning.distance=111;
turning.speed=18;
turning.advance(.5,250);
assert.ok(turning.speed<=3 && turning.distance<=112.51);
const closed=buildTrack([{lat:52,lon:9,ele:20,d:0},{lat:52.001,lon:9,ele:25,d:111},
  {lat:52,lon:9,ele:20,d:222}],222,"loop","Closed");
assert.equal(routeVariant(closed,false,true),closed);
assert.ok(route.block(0).length%60===0 && route.block(1).length>0);
const onTrack=new Ride(route,null);
onTrack.advance(100,300);
assert.ok(onTrack.done);
assert.equal(onTrack.position,111);
assert.ok(Math.abs(onTrack.ascent-5)<.001);
const roam=new Ride(district(),null);
roam.advance(1,200);
assert.ok(roam.scene.route[2]<-5);
roam.steer=1;
roam.advance(.6,200);
assert.ok(roam.heading>0);
roam.brake=true;
roam.advance(3,200);
assert.equal(roam.speed,0);
assert.ok(districtTile(0,0).length%60===0);

assert.equal(gradeTarget(3,1),-400);
assert.equal(gradeTarget(0,12),90);
assert.deepEqual(loadPacket({watts:280}),[5,55,0]);
const writes=[];
const control=new EventTarget();
control.startNotifications=async()=>{};
const machine=new EventTarget();
machine.startNotifications=async()=>{};
const respond=(op,code=1)=>{
  control.value=packet(128,op,code);
  control.dispatchEvent(new Event("characteristicvaluechanged"));
};
let dropped=false;
control.writeValueWithResponse=async bytes=>{
  writes.push([...bytes]);
  respond(bytes[0]);
};
const trainer=new Controller(control,machine,()=>{dropped=true;});
await trainer.start();
assert.deepEqual(writes,[[0],[7],[17,0,0,112,254,0,0]]);
await trainer.update(bike.sample(),{target:250,grade:4},performance.now()+500);
assert.deepEqual(writes.at(-1),[5,55,0]);
await trainer.update({watts:10,rpm:20},{target:250,grade:4});
assert.deepEqual(writes.at(-1),writes[2]);
await trainer.release();
assert.deepEqual(writes.slice(-2),[[8,1],[1]]);
assert.ok(trainer.closed && !dropped);
const denied=new Controller(control,machine,()=>{dropped=true;});
control.writeValueWithResponse=async bytes=>respond(bytes[0],5);
await denied.start();
assert.ok(denied.closed && dropped);
dropped=false;
const lost=new Controller(control,machine,()=>{dropped=true;});
control.writeValueWithResponse=async()=>{throw Error("transport");};
await lost.start();
assert.ok(lost.closed && dropped);
console.log("Drafting, ramp and 20 minute estimates, GPX, roaming, FTMS release and failures passed.");

import { atlasJSON, streetScene, mappedTrack } from "../Platforms/web/routes.js";
import { deflateRawSync } from "node:zlib";
import { createHash } from "node:crypto";
const encoded=Uint8Array.of(65,84,71,50,5,0,0,0,91,1,44,2,93,100,2,4);
assert.deepEqual(atlasJSON(encoded),[.5,[1e-7,2e-7]]);
assert.throws(()=>atlasJSON(encoded.slice(0,-1)));
const tile={version:1,x:8192,y:8192,style:"game",credit:"Fixture",heights:Array(4225).fill(10),objects:[
  {kind:"road",points:[[.01,.5],[.99,.5]]},{kind:"building",height:10,points:[[.1,.1],[.1,.2],[.2,.15]]}
]};
const packed=deflateRawSync(JSON.stringify({version:1,tile}));
const checksum=createHash("sha256").update(packed).digest("hex");
const response=hash=>new Response(packed,{headers:{"X-Atlas-SHA256":hash}});
const streets=await streetScene(-.01,.01,async path=>{
  assert.equal(path,"atlas-tiles/8192/8192");
  return response(checksum);
});
assert.equal(streets.world.credit,"Fixture");
assert.ok(streets.terrain.length>0 && streets.terrain.length%60===0);
assert.ok(streets.passable(streets.start.x,streets.start.z));
assert.equal(streets.passable(-10,50),false);
await assert.rejects(streetScene(-.01,.01,async()=>response("bad")));
// A GPX and workout keep exactly the same physics regardless of the scenery.
const gpsRoute=buildTrack([{lat:-.010986328,lon:.01,ele:95,d:0},
  {lat:-.010986328,lon:.015,ele:130,d:556}],556,"gpx-hill","Hill");
gpsRoute.ids=["forward","reverse","return","backwards"];
gpsRoute.world.credit="Original";
assert.equal(mappedTrack(gpsRoute),gpsRoute);
const surveyPaths=[];
const surveyed=mappedTrack(gpsRoute,null,async path=>{surveyPaths.push(path);return response(checksum);});
assert.deepEqual(surveyPaths,[]);
surveyed.scenery.update(0);
assert.deepEqual(surveyed.block(0),gpsRoute.block(0),"Unresolved maps never block the GPX");
const waitForMap=async(scene,d=0,credit="Fixture")=>{
  for (let i=0;i<100;i++) {
    scene.scenery.update(d);
    if (scene.world.credit.includes(credit)) return;
    await new Promise(resolve=>setTimeout(resolve,5));
  }
  assert.fail("Generated scenery never appeared");
};
await waitForMap(surveyed);
assert.equal(surveyed.world.credit,"Original · Fixture");
assert.equal(gpsRoute.world.credit,"Original");
assert.deepEqual(surveyPaths,["atlas-tiles/8192/8192"]);
const mappedMesh=surveyed.block(0);
assert.ok(mappedMesh.byteLength>gpsRoute.block(0).byteLength && mappedMesh.byteLength%60===0);
const floats=new Float32Array(mappedMesh.buffer,0,mappedMesh.byteLength/4);
for(let i=0;i<floats.length;i+=5) assert.ok(floats.subarray(i,i+3).every(Number.isFinite));
const plainRide=new Ride(gpsRoute,null,{plan:plans[2]}),mappedRide=new Ride(surveyed,null,{plan:plans[2]});
for(let i=0;i<20;i++) {
  for(const ride of [plainRide,mappedRide]) ride.advance(1,210);
  for(const key of ["distance","grade","ascent","target","time"]) assert.equal(mappedRide[key],plainRide[key]);
}
let generated=false;
const reviewed=mappedTrack(routeVariant(gpsRoute,true,true),null,async path=>{
  if (!path.startsWith("atlas-tiles/")) return Response.json({...tile,credit:"Reviewed"});
  return generated ? response(checksum) : new Response(null,{status:404});
});
await waitForMap(reviewed,702,"Reviewed");
assert.ok(reviewed.block(7).length>0 && reviewed.turnAt===556 && reviewed.world.id==="backwards");
generated=true;
reviewed.scenery.update(702,Date.now()+31_000);
await waitForMap(reviewed,702);
assert.equal(reviewed.world.credit,"Original · Fixture","Generated Atlas upgrades an existing reviewed tile");
const badMap=mappedTrack(gpsRoute,null,async()=>response("bad"));
badMap.scenery.update(0);
await new Promise(resolve=>setTimeout(resolve,12));
badMap.scenery.update(0);
assert.deepEqual(badMap.block(0),gpsRoute.block(0));
console.log("Atlas GPX mesh, attribution, direction, training load and local road fallback passed.");
const streetRide=new Ride(streets,null);
streetRide.advance(3,230);
assert.ok(streetRide.distance>15 && streetRide.grade===0);
const paced=new Ride(scene,null);
paced.pace=14;
paced.advance(1,200);
assert.ok(paced.speed>paced.soloSpeed);
paced.distance=206;
paced.advance(1,200);
assert.equal(paced.speed,paced.soloSpeed);
console.log("Atlas decoding, checksum, tile boundaries and solo sprint pacing passed.");
import { heartReading } from "../Platforms/web/bike.js";
assert.equal(heartReading(packet(0,142)),142);
assert.equal(heartReading(packet(1,151,0)),151);
assert.equal(heartReading(packet(4,110)),null);
assert.equal(heartReading(packet(1,100)),null);

import { cycling } from "../Platforms/web/bike.js";
const crank={};
assert.deepEqual(cycling(packet(32,0,180,0,255,255,0,254),crank),{watts:180});
assert.deepEqual(cycling(packet(32,0,185,0,0,0,0,2),crank),{watts:185,rpm:60});
assert.deepEqual(cycling(packet(2,1,0,0,4),crank,false),{rpm:120});
assert.deepEqual(cycling(packet(2,1,0,0,4),crank,false),{});
assert.deepEqual(cycling(packet(53,0,0,0,1,2),crank),{watts:0});
assert.deepEqual(cycling(packet(3,0,0,0,0,0,0,2,0,0,5),crank,false),{rpm:240});

import { conditions, refreshWeather } from "../Platforms/web/session.js";
const current={time:Date.now()/1000,temperature_2m:4,surface_pressure:1005,precipitation:1,
  wind_speed_10m:7,wind_direction_10m:0,weather_code:61,is_day:1,cloud_cover:90};
const rain=conditions(current,current.time);
assert.ok(rain.air(0).wet>0);
assert.ok(roadStep(8,200,0,.1,84,0,.32,.004,rain.air(0))[0] < roadStep(8,200,0,.1,84,0,.32,.004,rain.air(Math.PI))[0]);
assert.throws(()=>conditions(current,current.time+3601));
assert.throws(()=>conditions({...current,temperature_2m:Infinity},current.time));
const originalFetch=globalThis.fetch;
let lookups=0;
try {
  globalThis.fetch=async (url,options)=>{
    lookups++;
    const params=new URL(url).searchParams;
    assert.equal(params.get("latitude"),"-0.01");
    assert.equal(params.get("longitude"),"0.01");
    assert.equal(options.credentials,"omit");
    assert.equal(options.referrerPolicy,"no-referrer");
    return Response.json({current});
  };
  await refreshWeather(streetRide);
  assert.equal(lookups,0);
  streetRide.options.weather=true;
  await refreshWeather(streetRide);
  await refreshWeather(streetRide);
  assert.ok(streetRide.weather);
  assert.equal(lookups,1);
} finally {globalThis.fetch=originalFetch;}

const pause=()=>new Promise(resolve=>setTimeout(resolve,10));
let requests=0,miss=false;
const rolling=await streetScene(-.010986328,179.99998,async path=>{
  const [x,y]=path.split("/").slice(-2).map(Number);
  if (path.startsWith("atlas-tiles/")) {
    requests++;
    return new Response("",{status:miss?503:404});
  }
  return Response.json({...tile,x,y,credit:"Cell "+x,heights:Array(4225).fill(x===16383?10:12),
    objects:[{kind:"road",points:[[0,.5],[1,.5]]}]});
},90);
const traveller=new Ride(rolling,null);
const width=rolling.width;
rolling.stream(...[rolling.start.x,rolling.start.z]);
await pause();
assert.equal(rolling.cells.size,2);
assert.match(rolling.world.credit,/Cell 0$/);
assert.ok(Math.abs(rolling.elevation(width-.001,width/2)-rolling.elevation(width+.001,width/2))<.001);
traveller.advance(3,250);
assert.ok(traveller.distance>10 && rolling.route[0]>width && !traveller.obstructed);
const fix=rolling.coordinates(rolling.route[0],rolling.route[2]);
assert.ok(fix.longitude< -179.9);
assert.ok(Math.abs(rolling.project(fix.latitude,fix.longitude).x-rolling.route[0])<.001);
for (let i=1;i<=12;i++) {
  rolling.stream(width*(i+.98),width/2);
  await pause();
  assert.ok(rolling.cells.size<=3 && rolling.passable(width*(i+1.01),width/2));
}
miss=true;
rolling.stream(width*13.99,width/2,1000);
await pause();
assert.ok(!rolling.passable(width*14.01,width/2));
assert.match(rolling.warning,/No coverage/);
const calls=requests;
rolling.stream(width*13.99,width/2,25000);
assert.equal(calls,requests);
miss=false;
rolling.stream(width*13.99,width/2,32000);
await pause();
assert.ok(rolling.passable(width*14.01,width/2));
console.log("Crank rollover, weather consent, date line, terrain seams, eviction and outage retry passed.");

import {shiftProfile} from "../Platforms/web/trainer.js";
assert.throws(()=>shiftProfile({maximum:15}));
assert.throws(()=>shiftProfile({rampStep:NaN}));
const custom=shiftProfile({gear12:3,gear13:-3,maximum:5,rampStep:.25});
assert.equal(gradeTarget(0,1,custom),-400);
assert.equal(gradeTarget(0,12,custom),390);
assert.equal(gradeTarget(0,13,custom),390);
assert.equal(gradeTarget(18,24,custom),500);
assert.deepEqual(loadPacket({grade:200},undefined,custom),[17,0,0,137,254,40,20]);

import {recordCareer,awardsFor,featuredWorkouts} from "../Platforms/web/session.js";
const awards=JSON.parse(asset("rides.json")).awards;
assert.equal(awards.length,31);
assert.ok(training.length >= 500);
const categories = new Set(training.map(p => p.focus));
assert.equal(categories.size, 15);
for (const category of categories) {
  assert.ok(training.some(p => p.focus === category && p.blocks.reduce((s,b)=>s+b.seconds,0) <= 2700), category);
}
assert.ok(training.every(p => p.url.startsWith("https://") && p.blocks.length <= 100));
assert.equal(new Set(training.map(p => p.libraryID)).size, training.length);
assert.ok(training.every(p => p.libraryID && Number.isInteger(p.featuredOrder)));
assert.equal(new Set(training.map(p => p.featuredOrder)).size, training.length);
assert.ok(winter.every(p => !p.libraryID));
const allMatches = training.map((p,i) => ({p,i}));
assert.deepEqual(featuredWorkouts(allMatches).map(({p}) => p.name),
  ["Base miles · 45 min", "Sweet pairs · 45 min", "VO₂ max · 4 × 4 min"]);
assert.deepEqual(featuredWorkouts([]), []);
assert.deepEqual(featuredWorkouts(allMatches.slice(0,1)), [allMatches[0]]);
assert.equal(winter.length, 52);
assert.equal(phases.length, 13);
import {winterWeek, winterDate} from "../Platforms/web/session.js";
for (const [slot, plan] of winter.entries()) {
  assert.equal(plan.winterSlot, slot);
  assert.equal(plan.blocks.reduce((s,b)=>s+b.seconds,0),2700);
  for (const year of [2027,2028]) assert.equal(winterWeek(winterDate(year,slot)),Math.floor(slot/4));
}
assert.equal(winterDate(2028,51).getTime(),new Date(2028,3,1).getTime());
assert.equal(winterWeek(new Date(2027,3,2)),null);
const hrPlan = training.find(p => p.heartPercent === 79);
const guidedHeart = new Ride(scene,null,{sensor:true,plan:hrPlan,thresholdHR:170,ftp:200});
guidedHeart.skip();
guidedHeart.skip();
assert.match(workoutCallout(guidedHeart).title,/134 bpm/);
guidedHeart.advance(40,{watts:136,rpm:85,bpm:134});
assert.equal(workoutCallout(guidedHeart).kind,"praise");
guidedHeart.advance(90,{watts:136,rpm:85,bpm:null});
assert.equal(workoutCallout(guidedHeart).title,"Check heart rate");
guidedHeart.advance(90,{watts:123,rpm:85,bpm:155});
assert.equal(workoutCallout(guidedHeart).kind,"pulse");
const adaptive = new Ride(scene,null,{sensor:true,plan:hrPlan,thresholdHR:170,ftp:200});
const sensor = {watts:135,rpm:85,bpm:120};
adaptive.advance(539,sensor);
assert.equal(adaptive.heartGoal, 134);
assert.equal(adaptive.target, 136);
adaptive.advance(2,sensor);
assert.equal(adaptive.target, 140);
assert.equal(adaptive.points.at(-1)[8], 140);
adaptive.advance(.1,{...sensor,bpm:null});
assert.equal(adaptive.target, 136);
adaptive.advance(120,{...sensor,bpm:165});
assert.equal(adaptive.target, 124);
adaptive.interrupt();
assert.equal(adaptive.target, 124);
adaptive.skip();
assert.equal(adaptive.target, 90);
const season = {};
const win = (slot,year=2027,changes={}) => recordCareer(season, {
  sensor:true, time:2700, options:{}, distance:10000, ascent:20, peak:230,
  started:winterDate(year,slot).getTime(), plan:winter[slot], ...changes
}, awards);
win(0); win(0); win(1); win(2); win(3,2028);
win(3,2027,{skipped:true});
win(3,2027,{started:winterDate(2027,4).getTime()});
win(3,2027,{options:{custom:true}});
const madness = () => awardsFor(awards,season).find(a=>a.id==="winter.madness");
assert.equal(madness().value,0);
assert.ok(!win(3).awards.some(a=>a.id==="winter.madness"));
assert.equal(madness().value,1);
for (let slot = 4; slot < 51; slot++) win(slot);
win(51,2028);
assert.equal(madness().value,12);
assert.ok(!madness().earned);
assert.ok(win(51).awards.some(a=>a.id==="winter.madness"));
assert.ok(!win(51).awards.some(a=>a.id==="winter.madness"));
assert.equal(madness().value,13);
console.log(training.length, "workouts, pulse feedback, winter dates and badge passed.");
const career={},example={sensor:true,time:90,distance:700,ascent:23,options:{},peak:220,started:new Date(2026,2,23).getTime()};
const riderStats = {workouts: 10};
const recordWorkout = (plan, changes = {}) => recordCareer(riderStats, {...example, plan,
  time:plan.blocks.reduce((s,b)=>s+b.seconds,0), ...changes}, awards);
for (const index of [0,1,1,2,2,2,3,3,3,3]) recordWorkout(training[index]);
for (const changes of [{sensor:false},{skipped:true},{block:{}},{options:{custom:true}}]) recordWorkout(training[0],changes);
assert.equal(riderStats.workoutCompletions[training[0].libraryID],1);
assert.deepEqual(featuredWorkouts(allMatches,riderStats.workoutCompletions).map(m => m.i),[3,2,1]);
assert.deepEqual(featuredWorkouts(allMatches.slice(0,3),riderStats.workoutCompletions).map(m => m.i),[2,1,0]);
assert.deepEqual(allMatches.slice(0,4).map(m => m.i),[0,1,2,3]);
assert.equal(recordCareer(career,{...example,sensor:false},awards),null);
assert.equal(recordCareer(career,example,awards).xp,25);
assert.equal(recordCareer(career,example,awards).xp,5);
const later={...example,started:new Date(2026,2,24).getTime(),distance:19000};
const weekly=recordCareer(career,later,awards);
assert.deepEqual(weekly.awards.map(a=>a.id),["week.coast","week.days"]);
const next={...example,started:new Date(2026,2,30).getTime()};
assert.ok(recordCareer(career,next,awards).awards.some(a=>a.id==="weeks.2"));
assert.equal(awardsFor(awards,career,next.started).find(a=>a.id==="week.days").value,1);
console.log("All 70 bike and fit combinations, gear limits, rewards and ISO weeks passed.");

const passing=new Ride(scene,null,{traffic:true});
passing.advance(11.5,220);
assert.ok(passing.canReport && passing.car.gap>3.6 && passing.car.lane===0);
passing.report();
passing.report();
assert.equal(passing.reports,1);
assert.ok(!passing.canReport);
const xpRide={...example,time:130,reports:1};
assert.equal(recordCareer({},xpRide,awards).xp-recordCareer({},{...xpRide,reports:0},awards).xp,5);

// A trial only counts distinct notifications and the matching settled load.
import { ShiftTrial } from "../Platforms/web/trainer.js";
const trial=new ShiftTrial();
const controlled={control:true,gear:12,grade:0,options:{shifting:shiftProfile()}};
const deviceState={running:true,appliedAt:10,applied:[17,0,0,90,0,40,20]};
const observe=(at,watts=175)=>trial.observe(controlled,{rpm:85,watts},deviceState,at);
for (let i=0;i<60;i++) observe(100);
assert.ok(!trial.ready);
for (const at of [1100,2100,3100]) observe(at);
assert.equal(trial.ready.watts,175);
trial.begin(13,3200);
controlled.gear=13;
deviceState.pending=true;
observe(3350);
deviceState.pending=false;
deviceState.appliedAt=3450;
deviceState.applied=[17,0,0,gradeTarget(0,13),0,40,20];
for (const at of [3500,4500,5500]) observe(at,201);
const result=observe(6500,201);
assert.equal(result.ack,250);
assert.equal(result.after.watts,201);
assert.equal(result.before.gear,12);
trial.observe(null,null,null,7000);
assert.ok(!trial.ready && !trial.shift);

const parkedRide=new Ride(scene,null,{traffic:true});
parkedRide.speed=10;
parkedRide.advanceCar(.1,1);
assert.ok(parkedRide.parked.scooter && !parkedRide.canAct);
parkedRide.advanceCar(6,60);
assert.ok(parkedRide.canAct);
parkedRide.arm();
parkedRide.advanceCar(1,10);
assert.equal(parkedRide.parked.impact,0);
parkedRide.advanceCar(2,20);
assert.equal(parkedRide.parked,null);
parkedRide.advanceCar(.1,1);
assert.equal(parkedRide.parked.scooter,false);
assert.ok(roadStep(8,200,0,.1,84,0,.32,.004,null,{efficiency:.975,inertia:2})[0]<roadStep(8,200,0,.1,84)[0]);

const {builds,colors}=JSON.parse(asset("rides.json"));
assert.equal(builds.length,14);
for (const [i,build] of builds.entries()) {
  const part=gunzipSync(asset("parts-"+String(i).padStart(2,"0")+".gz"));
  assert.equal(build.ranges.length,5);
  assert.deepEqual(build.wheels.map(w=>w.level),[1,12,54,76]);
  for (const piece of [...build.wheels,...build.equipment]) {
    assert.equal(piece.count%3,0);
    assert.ok(piece.offset+piece.count*20<=part.length);
    assert.ok(piece.load.mass>0 && piece.load.efficiency>0);
  }
  assert.ok(colors.includes("rimColor"));
}

import {saveArea,openArea} from "../Platforms/web/routes.js";
const pack=await openArea(await saveArea(-.010986328,.01,async path=>
  path==="atlas-tiles/8192/8192" ? response(checksum) : new Response(null,{status:404})));
let streamed=0;
const offlineTrack=mappedTrack(gpsRoute,pack.fetchMap,()=>{streamed++;throw Error();});
await waitForMap(offlineTrack);
assert.deepEqual(offlineTrack.block(0),mappedMesh);
assert.equal(streamed,0,"Loaded local Atlas must win without a network request");
const areaFile=await saveArea(0,0,async path=>path.startsWith("atlas-") ? new Response(null,{status:404}) : new Response("reviewed"));
const area=await openArea(areaFile);
assert.equal(area.count,9);
assert.equal(await (await area.fetchMap("maps/game/8192/8192")).text(),"reviewed");
assert.equal((await area.fetchMap("maps/game/8194/8192")).status,404);
await assert.rejects(openArea(new Blob([areaFile.slice(0,-1),"X"])));
await assert.rejects(openArea(new Blob([areaFile,"X"])));
console.log("Shift trials, parked vehicles, equipment and bounded offline street packs passed.");
import { riderTurn } from "../Platforms/web/scene.js";
const seamStart=riderTurn(scene,0),seamEnd=riderTurn(scene,scene.length);
assert.ok(Math.abs(seamStart.bend-seamEnd.bend)<.001);
const curve={world:{track:true},length:40,route:new Float32Array(41*7)};
for (let i=0;i<=40;i++) {
  const theta=(i-20)/25;
  curve.route.set([Math.sin(theta),.1,-Math.cos(theta)],i*7+3);
}
const apex=riderTurn(curve,20);
assert.ok(apex.bend>.039 && apex.bend<.041);
assert.ok(Math.abs(apex.forward[1]-.1/Math.hypot(1,.1))<1e-6);
for (const d of [0,.5,39.9,40]) assert.ok(riderTurn(curve,d).forward.every(Number.isFinite));
console.log("Centered cornering, retained grade and lap seam passed.");
const grouped=new Ride(district(),null);
grouped.pace=12;
grouped.advance(1,180);
assert.ok(grouped.banded && grouped.scene.route[2]<-8 && grouped.distance>8);
grouped.brake=true;
grouped.advance(3,180);
assert.equal(grouped.speed,0);
assert.ok(!grouped.banded);
grouped.brake=false;
grouped.pace=0;
grouped.traffic([{gap:3,lane:0,speed:8,heading:Math.PI}]);
assert.equal(grouped.draft,0);
grouped.traffic([{gap:3,lane:0,speed:8,heading:0}]);
assert.ok(grouped.draft>0);
console.log("Steerable group pacing, braking and direction-aware drafting passed.");
console.log("Worst native pose matrix difference",worst);
assert.ok(worst<.0001);

import {clickInput,decodeClick} from "../Platforms/web/click.js";
const v1=(a,b)=>[0x37,8,a,16,b], v2=mask=>[0x23,8,128|(mask&127),128|((mask>>7)&127),mask>>14];
assert.equal(decodeClick([0x37,16,1]).plus,true);
assert.equal(decodeClick([0x37,8,0]).talk,false);
assert.equal(decodeClick(v2(0xffdf),"right").minus,true);
assert.equal(decodeClick(v2(0xffdf),"left").minus,false);
assert.equal(decodeClick(v2(0xffef)).talk,true);
assert.equal(decodeClick(v2(0)).talk,false);
assert.equal(decodeClick(v1(1,1),"left"),undefined);
for (const frame of [[0x37],[0x37,8,0,8,1],[0x37,8,0,18,0],[0x23,8,0,18,2,4],
  [0x23,8,255,255,255,255,16],[0x23,8,128],v1(2,1)]) assert.equal(decodeClick(frame),undefined);
const actions=[];
let enabled=true,ptt=false;
const keys=clickInput("auto",{shift:d=>actions.push(d),talk:t=>actions.push(t),active:()=>enabled,talkEnabled:()=>ptt});
for (const packet of [v1(0,1),v1(0,1),v1(1,1),v1(1,0),v1(1,1)]) keys.receive(packet);
assert.deepEqual(actions,[1,-1]);
ptt=true;
for (const packet of [v1(0,1),v1(0,0),[0x19,12],v1(1,1),v1(1,0),v1(1,1)]) keys.receive(packet);
assert.deepEqual(actions,[1,-1,true,false,-1]);
keys.receive(v2(0xfffe));
assert.equal(keys.steer,-1);
keys.receive(v2(0xffeb));
assert.equal(keys.steer,1);
keys.receive([0x23,8]);
assert.equal(keys.steer,0);
keys.receive(v2(0xffeb));
enabled=false;
keys.receive(v2(0xefff));
enabled=true;
keys.receive(v2(0xefff));
assert.deepEqual(actions,[1,-1,true,false,-1,true,false]);
keys.release();
assert.ok(apparel.index.eyewear["None/Narrow/Thick"].count>0);
assert.ok(apparel.index.aeroSocks.Equipped.load);
console.log("Click v1, paired v2, steering, chord, stale keys and malformed notifications passed.");

import {riderDrag} from "../Platforms/web/fitting.js";
const reference={height:178,weight:75};
const drag=(styles,position="auto")=>riderDrag(reference,styles,position,false);
assert.equal(drag({}),.28);
assert.ok(drag({physique:"Strong"})>drag({build:"lean"}));
assert.ok(drag({bars:"TT extensions"})===drag({},"Aero"));
assert.ok(drag({bars:"Flat"})>drag({},"Drops"));
assert.ok(riderDrag({...reference,weight:100},{},"Hoods")>drag({}));

const windbreak={design:{physics:true,styles:{windbreakDiameter:"45"}}};
const coast=(air,build)=>roadStep(12,0,0,.1,84,.4,.32,.004,air,build)[0];
assert.ok(coast(null,windbreak)<coast(null,{}));
const tailwind={density:1.225,head:-20,cross:0};
assert.equal(coast(tailwind,windbreak),coast(tailwind,{}));
for(const {load} of rewardBikes) {
  assert.ok(load.loose>=load.hardpack && load.hardpack>=load.rolling);
  assert.equal(load.novelty,load.rolling===.060);
}
console.log("Riding position, drag, windbreak and road surfaces passed.");

const recoveryTest=new ERGRecovery(200);
function excess(t,watts=240,rpm=90,delay=0) {
  return recoveryTest.retry({watts,rpm},{watts:{at:t},rpm:{at:t}},t+delay,-1);
}
for (let t=0;t<10000;t+=1000) assert.equal(excess(t,120),false);
assert.equal(excess(10000,300,30),false);
assert.equal(excess(11000,300,90,2500),false);
for (let t=12000;t<17000;t+=1000) assert.equal(excess(t),false);
assert.equal(excess(17000),true);
assert.equal(excess(17000),false);
for (let t=18000;t<=23000;t+=1000) assert.equal(excess(t),false);
assert.equal(recoveryTest.status,"ERG off target");
for (let t=24000;t<=27000;t+=1000) assert.equal(excess(t,200),false);
assert.equal(recoveryTest.status,"");

const historyPoints=Array.from({length:181},(_,i)=>[i+1,i===0?800:180,90,i%2?140:null]);
assert.equal(rideTrends(historyPoints.slice(0,30),200).span,30);
assert.equal(rideTrends(historyPoints.slice(0,60),200).span,60);
const trend=rideTrends(historyPoints,200);
assert.equal(trend.watts,180);
assert.equal(trend.bpm,140);
assert.equal(trend.bars.length,180);
assert.equal(trend.bars[0].zone,3);
assert.equal(trend.bars[1].pulse,null);
console.log("Recent power, pulse gaps, zone boundaries and ERG retry limits passed.");
