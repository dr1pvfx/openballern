// Exercise the portable room with synthetic public state and no live service.
import assert from "node:assert/strict";
import { Ride } from "../Platforms/web/session.js";

class Element {
  children = [];
  dataset = {};
  append(...items) { this.children.push(...items); }
  replaceChildren(...items) { this.children = items; }
  get firstChild() { return this.children[0]; }
  hasAttribute() { return false; }
  setAttribute() {}
  showModal() { this.open = true; }
}
const elements = new Map();
function get(id) {
  if (!elements.has(id)) elements.set(id,new Element());
  return elements.get(id);
}
globalThis.document = {getElementById:get, createElement:()=>new Element(), addEventListener() {}};
globalThis.window = new EventTarget();
globalThis.performance = {now:()=>1000};
globalThis.location = new URL("https://example.invalid/ride/");
globalThis.fetch = async path=>{
  assert.equal(path,"/v1/session");
  return Response.json({id:"self",name:"Rae"});
};
globalThis.setInterval = ()=>{};
let socket;
globalThis.WebSocket = class {
  static OPEN = 1;
  readyState = 1;
  sent = [];
  constructor() { socket=this; }
  send(data) { this.sent.push(JSON.parse(data)); }
  close() {}
};
const {account} = await import("../Platforms/web/account.js");
const {room} = await import("../Platforms/web/room.js");
await account();
const scene = {world:{id:"azure"},length:8000,route:new Float32Array(8001*7)};
const ride = new Ride(scene,null,{sensor:true},7998);
const group = room(()=>({ride}));
group.start();
get("online").onclick();
const human = {id:"human",name:"Kai",distance:30,speed:8,rpm:85,watts:165};
const bot = {...human,id:"bot-1",name:"Bot · Ana Silva",bot:true,demo:true,distance:2};
const second = {...bot,id:"bot-2",name:"Bot · Nia Park"};
function state(...riders) {
  const count = 1+riders.filter(r=>!r.bot).length;
  socket.onmessage({data:JSON.stringify({type:"state",count,riders,voiceAvailable:true})});
  return ride.traffic(group.nearby(ride,performance.now()));
}

const [first] = state(bot);
assert.equal(get("online").textContent,"1 in ride");
assert.equal(first.gap,4,"Bots cross the lap seam with the rider");
assert.equal(group.nearby(ride,1250)[0].gap,6,"Interpolate between state updates");
assert.equal(ride.draft,0);
assert.deepEqual(scene.markers,[]);
const row = get("peers").firstChild;
assert.deepEqual(row.children.map(c=>c.textContent),["Bot · Ana Silva · 165 W · 4 m","Hide"]);
get("listen").onclick();
row.children[1].onclick();
assert.equal(get("listen").textContent,"Leave media","Hiding a bot keeps human media connected");
assert.deepEqual(state(bot),[]);
assert.equal(get("peers").children.length,0);
get("hidden-list").firstChild.onclick();

const together = state(human,bot,second);
assert.equal(together.length,3);
assert.ok(Math.abs(together[1].lane-together[2].lane)>=1,"Bots separate to pass");
assert.equal(get("online").textContent,"2 in ride");
assert.equal(scene.markers.length,1,"Only human riders appear on the live map");
assert.deepEqual(state(human,second,bot),together,"A reordered state keeps passing lanes stable");
const cheer = get("peers").firstChild.children[1];
assert.equal(cheer.textContent,"Cheer");
cheer.onclick();
assert.deepEqual(socket.sent,[{type:"cheer",id:"human"}]);
state({...human,distance:2});
assert.ok(ride.draft>0,"A real rider at the same gap provides a draft");
group.leave();
assert.deepEqual(group.nearby(ride,performance.now()),[]);
console.log("Public bot labels, controls, counting, maps, passing and drafting passed.");
