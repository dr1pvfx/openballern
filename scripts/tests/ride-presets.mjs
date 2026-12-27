// node scripts/tests/ride-presets.mjs
import assert from "node:assert/strict";
import {riderDrag} from "../../Platforms/web/fitting.js";
import {roadStep} from "../../Platforms/web/session.js";

// The garage imports the local rider library, which checks the launch origin.
globalThis.location=new URL("https://example.invalid/");
const {applyLoads,measuredBike}=await import("../../Platforms/web/garage.js");
delete globalThis.location;

const stock={mass:10,inertia:1.75,drag:.04,efficiency:.975,rolling:.0055,hardpack:.007,loose:.016};
const catalog={builds:[{stock}]};
const rider={height:183,weight:100};
const kit={clubBike:"terraRace",topTubeName:"@46mm/170mm/9000g"};
const measured=measuredBike(kit);
assert.deepEqual(measured,{width:46,kg:9});
for (const change of [{topTubeName:"Wide 44 mm"},{topTubeName:"@46mm/185mm/9000g"},
    {topTubeName:"@46mm/170mm/09000g"},{clubBike:"kubikes"},{catalogueBike:"ballern67"},{bonusBike:"terraRace"}])
  assert.equal(measuredBike({...kit,...change}),undefined);

function setup(speedPreset,design={},options={},loads=[]) {
  const config={model:0,sensor:true,speedPreset,measured,
    design:{physics:true,surface:"rolling",...design},
    bikeKg:stock.mass,inertia:stock.inertia,efficiency:stock.efficiency,
    crr:stock[design.surface||"rolling"],cda:stock.drag+riderDrag(rider,{},"Hoods",false,speedPreset),...options};
  applyLoads(catalog,config,loads);
  return config;
}
const wheels={...stock,drag:.041596,mass:10.1};
const racing=setup(undefined,{}, {},[wheels]);
assert.equal(racing.bikeKg,9);
assert.equal(racing.crr,.004);
assert.equal(racing.efficiency,1);
let speed=0;
for (let i=0;i<3000;i++)
  [speed]=roadStep(speed,200,0,.1,rider.weight+racing.bikeKg,0,racing.cda,racing.crr,null,racing);
assert.ok(Math.abs(speed*3.6-32.85972)<.00001);
const real=setup("realistic",{}, {},[wheels]);
assert.ok(Math.abs(real.cda-.36443020)<1e-7);
assert.equal(real.crr,.005);
assert.equal(setup("realistic",{}, {measured:undefined}).crr,stock.rolling);
assert.equal(setup("virtualRacing",{surface:"loose"}).crr,.019);
assert.equal(setup("realistic",{surface:"hardpack"}).crr,.008);
assert.equal(setup("virtualRacing",{source:"crank"}).efficiency,.975);
const knobby={...stock,rolling:.0065};
const tyres={styles:{tyres:"Durvek Ridge 45"}};
assert.ok(Math.abs(setup("realistic",tyres,{},[knobby]).crr-.0065)<1e-10);
assert.equal(setup("virtualRacing",tyres,{},[knobby]).crr,.004);
const gravel={styles:{tyres:"Torven Gravel 42"}};
const slick={styles:{tyres:"Veldran Road 28"}};
assert.equal(setup("realistic",gravel,{},[stock]).crr,.0065);
assert.equal(setup("realistic",slick,{},[{...stock,rolling:.004}]).crr,.005);
for (const [width,rough,smooth] of [
  [28,[.0055,.007,.016],[.004,.010,.026]],
  [32,[.0055,.007,.016],[.004,.0085,.022]],
  [42,[.0055,.007,.016],[.005,.008,.019]],
  [43,[.0065,.007,.013],[.005,.008,.019]],
  [48,[.0065,.007,.013],[.005,.008,.019]],
  [49,[.008,.009,.012],[.005,.008,.019]]
]) {
  const bike={measured:{width,kg:9}};
  for (const [i,surface] of ["rolling","hardpack","loose"].entries()) {
    assert.equal(setup("realistic",{...gravel,surface},bike).crr,rough[i]);
    assert.equal(setup("realistic",{...slick,surface},bike).crr,smooth[i]);
    assert.equal(setup("virtualRacing",{...gravel,surface},bike).crr,i===0 ? .004 : rough[i]);
  }
}
export function checkTyreCatalogue(tyres) {
  // The native catalogue separates smooth (up to .005) and knobby
  // (at least .0055) tread on pavement. Compare at one measured width.
  for (const [name,{load}] of Object.entries(tyres)) {
    const actual=setup("realistic",{styles:{tyres:name}}, {},[load]);
    assert.equal(actual.crr,load.rolling>=.0055 ? .0065 : .005,name);
  }
}
const calibration={bikeKg:11,cda:.29,crr:.003};
const manual=setup("virtualRacing",tyres,{calibration},[knobby,wheels]);
for (const key of Object.keys(calibration)) assert.equal(manual[key],calibration[key]);
const novelty=setup("realistic",{novelty:true,reward:"ironingBoard"},{calibration},
  [{...stock,drag:.46,rolling:.06}]);
assert.ok(novelty.cda>.46 && Math.abs(novelty.crr-.06)<1e-10);
console.log("Speed presets, calibration, measured tyres and mandatory load floors passed.");
