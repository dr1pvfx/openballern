// Exercise the portable room with synthetic public state and no live service.
import assert from "node:assert/strict";
import { Ride } from "../Platforms/web/session.js";

class Element {
  children = [];
  dataset = {};
  style = {};
  before(item) { elements.set(item.id,item); }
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
let now = 1000;
globalThis.performance = {now:()=>now};
globalThis.location = new URL("https://example.invalid/ride/");
globalThis.fetch = async path=>{
  assert.equal(path,"/v1/session");
  return Response.json({id:"self",name:"Rae"});
};
let tick;
globalThis.setInterval = (fn,ms)=>{ if (ms===250) tick=fn; };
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
const context = {ride,input:{watts:165,rpm:85},paused:false};
const group = room(()=>context);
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

const button = get("pacer");
function offer(pacer,pace=10,rider=bot) {
  socket.onmessage({data:JSON.stringify({type:"state",count:1,riders:[{...rider,pacer:true}],pacer,pace})});
  return group.pace(now);
}
function sentPacer() {
  tick();
  return socket.sent.at(-1).pacerID;
}
const leader = {id:bot.id,name:bot.name,joined:false,gap:20,speed:9,size:5};
const following = {...leader,joined:true};
group.start();
socket.onopen();
assert.ok(button.hidden);
assert.equal(offer(following),0,"Server state alone cannot engage pacing");
assert.equal(sentPacer(),undefined);
assert.equal(button.hidden,false);
assert.equal(button.firstChild.textContent,"Join pacer");
assert.deepEqual(button.children[1].children.map(c=>c.textContent),["Ana Silva","32 km/h · 5 bots"]);
button.onclick();
assert.equal(offer(leader),0,"Wait for the server to accept the selection");
assert.equal(button.firstChild.textContent,"Leave pacer");
assert.equal(sentPacer(),bot.id);
assert.equal(sentPacer(),bot.id);
assert.equal(get("band").checked,false);
assert.equal(offer(following),10);
assert.equal(offer(following,0),0,"Neutral sprint section");
assert.equal(sentPacer(),bot.id);
assert.equal(offer(following),10);
context.paused=true;
assert.equal(group.pace(now),0);
assert.equal(sentPacer(),undefined);
context.paused=false;
button.onclick();
assert.equal(group.pace(now),0);
assert.equal(offer(following),0,"Late acknowledgement after leaving");
assert.equal(sentPacer(),undefined);

for (const invalid of [undefined, {...following,id:second.id}, {...following,id:"bot-"+"a".repeat(29)}]) {
  offer(leader);
  button.onclick();
  assert.equal(offer(following),10);
  assert.equal(offer(invalid,10,invalid ? {...bot,id:invalid.id} : bot),0);
  assert.equal(sentPacer(),undefined,"Never follow a replacement pacer automatically");
}
assert.ok(button.hidden);
ride.plan={test:true,blocks:[{}]};
assert.equal(offer(following),0);
assert.ok(button.hidden);
ride.plan=null;
offer(leader);
button.onclick();
assert.equal(offer(following),10);
now+=1500;
assert.equal(group.pace(now),0);
assert.ok(button.hidden);
assert.equal(offer(following),0,"A stale selection cannot resume");
button.onclick();
assert.equal(offer(following),10);
get("peers").firstChild.children[1].onclick();
assert.equal(group.pace(now),0,"Hiding the leader stops pacing immediately");
assert.equal(offer(following),0);
assert.ok(button.hidden);
get("hidden-list").firstChild.onclick();
offer(leader);
button.onclick();
assert.equal(offer(following),10);
group.leave();
assert.ok(button.hidden);
assert.equal(group.pace(now),0);
group.start();
socket.onopen();
assert.equal(offer(following),0,"Reconnect requires a fresh click");
group.leave();
group.start({rider:"self",room:"TEAM",band:true});
socket.onopen();
assert.equal(offer(undefined),10,"Human banding still follows the room target");
assert.ok(button.hidden);
assert.equal(sentPacer(),undefined);
group.leave();
console.log("Pacer selection, acknowledgement, suspension, exit and ordinary banding passed.");
