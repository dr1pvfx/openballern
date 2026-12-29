// scripts/heavy -- node scripts/workout-sync-tests.mjs
import assert from "node:assert/strict";
import { setImmediate as tick } from "node:timers/promises";

const a = "AA111111-AAAA-8111-8111-111111111111";
const b = "BB222222-BBBB-8222-8222-222222222222";
const c = "CC333333-CCCC-8333-8333-333333333333";
const unknown = "DD444444-DDDD-8444-8444-444444444444";
const training = [a,b,c].map(libraryID => ({libraryID}));
const lower = id => id.toLowerCase();
const builder = [{name:"Personal intervals"}];
let disk = JSON.stringify({savedWorkoutIDs:[a,unknown], workouts:builder});
let writeError = false;
globalThis.localStorage = {
  getItem:() => disk,
  setItem:(_, value) => {
    if (writeError) throw Error("No space");
    disk = value;
  }
};
const controls = new Map();
globalThis.document = {getElementById(id) {
  if (!controls.has(id)) controls.set(id, {add(){}, replaceChildren(){}});
  return controls.get(id);
}};
globalThis.Option = class {};
globalThis.location = new URL("https://companion.example/ride/");
location.reload = () => {};
globalThis.window = new EventTarget();

let id = "alice", intercept;
const requests = [], remote = new Set([lower(b)]);
globalThis.fetch = async (path, {headers, body, method = "GET"}) => {
  if (path === "/v1/session") return Response.json({id});
  assert.equal(path, "/v1/companion/bookmarks");
  assert.equal(headers["X-Rider-ID"], id);
  const patch = body && JSON.parse(body);
  requests.push(patch || method);
  if (intercept) return intercept();
  if (method === "POST") {
    assert.equal(patch.accountID, id);
    for (const uuid of patch.add) remote.add(uuid);
    for (const uuid of patch.remove) remote.delete(uuid);
  }
  return Response.json({accountID:id, ids:[...remote]});
};
const {account} = await import("../Platforms/web/account.js");
const {library, workoutBookmarks, companionWorkouts} = await import("../Platforms/web/library.js");
let view;
const local = () => JSON.parse(disk).riders[0].data;
const load = async () => {
  await library({}, () => true);
  return workoutBookmarks(training, state => {view = state;});
};
let list = await load();
assert.deepEqual(view.saved, new Set([a]));
const user = await account();
await tick();
assert.deepEqual(requests, [], "Signing in alone must never export this rider’s bookmarks");
assert.ok(await list.connect(user));
assert.deepEqual(requests, [{accountID:id, add:[lower(a)], remove:[]}]);
assert.deepEqual(view.saved, new Set([a,b]));
assert.deepEqual(local().workouts, builder);

// An older server must leave local edits intact until the next session.
intercept = () => new Response(null, {status:404});
await list.save(a, false);
await tick();
await list.save(c, true);
await tick();
assert.deepEqual(local().workoutSync.pending, {[a]:false,[c]:true});
assert.match(view.message, /Could not sync/);
remote.delete(lower(b)); // Another device removed an untouched bookmark.
intercept = null;
id = "";
await account(false);
const sent = requests.length;
list = await load();
await list.refresh();
id = "bob";
await account();
await tick();
assert.equal(requests.length, sent);
assert.match(view.message, /paused/);
id = "alice";
await account();
await tick();
assert.deepEqual(requests.at(-1), {accountID:id, add:[lower(c)], remove:[lower(a)]});
assert.deepEqual(view.saved, new Set([c]));
assert.deepEqual(local().workoutSync.pending, {});
remote.add(lower(b));
await list.refresh();
assert.equal(requests.at(-1), "GET");
assert.deepEqual(view.saved, new Set([b,c]));

// Reverse a change while the initial POST is in flight.
let finish;
intercept = () => new Promise(resolve => {finish = resolve;});
await list.save(b, false);
await tick();
await list.save(b, true);
assert.deepEqual(local().workoutSync.pending, {[b]:true});
intercept = null;
remote.delete(lower(b));
finish(Response.json({accountID:id, ids:[...remote]}));
await tick();
assert.deepEqual(requests.at(-1), {accountID:id, add:[lower(b)], remove:[]});
assert.deepEqual(view.saved, new Set([b,c]));
assert.deepEqual(local().workoutSync.pending, {});

// Local failures and untrusted or stale responses never erase a bookmark.
writeError = true;
assert.equal(await list.save(b, false), false);
writeError = false;
assert.deepEqual(view.saved, new Set([b,c]));
intercept = () => Response.json({accountID:"bob", ids:[]});
await list.refresh();
assert.deepEqual(view.saved, new Set([b,c]));
intercept = () => new Promise(resolve => {finish = resolve;});
const stale = list.refresh();
await tick();
await list.disconnect();
finish(Response.json({accountID:id, ids:[]}));
await stale;
assert.equal(view.linked, false);
assert.deepEqual(view.saved, new Set([b,c]));
assert.equal(local().workoutSync, undefined);
assert.deepEqual(local().workouts, builder);

// A response for one rider cannot update a newly selected local profile.
intercept = null;
assert.ok(await list.connect(await account()));
intercept = () => new Promise(resolve => {finish = resolve;});
const inFlight = list.refresh();
await tick();
document.getElementById("new-rider").value = "Another rider";
await controls.get("create-rider").onclick();
controls.get("riders").selectedIndex = 1;
await controls.get("riders").onchange();
finish(Response.json({accountID:id, ids:[lower(a)]}));
await inFlight;
assert.deepEqual(JSON.parse(disk).riders[1].data, {});
assert.deepEqual(new Set(local().savedWorkoutIDs), new Set([b,c]));
console.log("Portable My Workouts sync passed");

// No bookmark link or settings import is needed for account workouts.
const custom = {id:a, name:"Mixer", blocks:[{name:"Cruise", seconds:2100, percent:68, absolute:false}]};
let online = [custom], nonMember = false, fail = false, stall = false;
globalThis.fetch = async (path, {headers, method = "GET"}) => {
  if (path === "/v1/session") return Response.json(nonMember ? {guest:true} : {id});
  assert.equal(path, "/v1/companion");
  assert.equal(method, "GET");
  assert.equal(headers["X-Rider-ID"], id);
  if (stall) return new Promise(resolve => {finish = resolve;});
  return fail ? new Response(null, {status:503}) : Response.json({workouts:online});
};
let personal, error;
const cloud = companionWorkouts((list, message) => {personal = list; error = message;}, () => true);
await cloud.refresh();
assert.deepEqual(personal,[{...custom,id:lower(a)}]);
assert.deepEqual(JSON.parse(disk).riders[1].data, {});
online = [{...custom, name:"Revised"}, {...custom, id:b}];
await cloud.refresh();
assert.deepEqual(personal.map(p=>p.name), ["Revised","Mixer"]);
fail = true;
await cloud.refresh();
assert.ok(error);
assert.equal(personal.length, 2);
fail = false;
online = [custom, {...custom,id:lower(a)}];
await cloud.refresh();
assert.ok(error);
assert.equal(personal[0].name,"Revised");
online = [];
await cloud.refresh();
assert.deepEqual(personal,[]);
assert.equal(error, "");
stall = true;
const oldRequest = cloud.refresh();
cloud.replace(user, [custom]); // The earlier sign-in is stale.
assert.deepEqual(personal,[]);
nonMember = true;
await account(false);
finish(Response.json({workouts:[custom]}));
await oldRequest;
assert.deepEqual(personal,[]);
stall = false;
nonMember = false;
id = "bob";
online = [{...custom, name:"Bob"}];
await account();
await tick();
assert.equal(personal[0].name,"Bob");
nonMember = true;
await account(false);
assert.deepEqual(personal,[]);
console.log("Portable automatic custom workouts passed");
