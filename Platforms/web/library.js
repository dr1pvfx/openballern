import { desktop, request } from "./account.js";
import { clock, recordCareer, awardsFor } from "./session.js";

const get = id=>document.getElementById(id);
const key = "openballern.rides.v1";
const fields = ["time","started","distance","ascent","speed","turns","points","joules","peak","index","blockTime","bias",
  "best","gear","lapStart","laps","reports","lastSprint","skipped","id","saved","erg","setpoint","heading"];
let awards=[], data = {}, saving = Promise.resolve();
const warning = () => { get("storage").textContent="Device storage unavailable. Export your ride before leaving."; };

function write() {
  const value = JSON.stringify(data);
  saving = saving.then(async () => {
    if (desktop) {
      const res = await request("/library",{method:"PUT",body:value});
      if (!res.ok) throw Error();
    } else localStorage.setItem(key,value);
    return true;
  }).catch(()=>{ warning(); return false; });
  return saving;
}
function level(distance) {
  const anchors = [[1,0],[2,10],[5,46],[10,150],[15,350],[20,650],[30,1800],[40,3500],[50,6000],
    [60,9000],[70,13000],[80,17600],[90,23300],[100,30000]];
  for (let i=1;i<anchors.length;i++) {
    const [a,x]=anchors[i-1],[b,y]=anchors[i];
    for (let n=a+1;n<=b;n++) if (distance<1000*Math.round(x+(y-x)*(n-a)/(b-a))) return n-1;
  }
  return 100;
}
function display() {
  const list = data.history || [];
  const {distance=0,ascent=0,seconds=0,count=0}=data.career || {};
  get("career").textContent="Level "+level(distance)+" · "+count+" measured rides · "+(distance/1000).toFixed(1)+" km · "+Math.round(ascent)+" m up · "+clock(seconds);
  const c=data.career || {};
  get("achievements").hidden=!count;
  get("career").textContent+=" · "+(c.xp||0)+" XP";
  get("records").textContent="Records · "+Math.round(c.peak||0)+" W · "+((c.longest||0)/1000).toFixed(2)+" km · "+
    Math.round(c.mostClimb||0)+" m up · "+clock(c.duration||0);
  get("awards").replaceChildren(...awardsFor(awards,c).map(a=>{
    const row=document.createElement("div"),name=document.createElement("strong"),detail=document.createElement("small");
    name.textContent=(a.earned?"✓ ":"")+a.name;
    const n=Math.floor(a.value*10)/10;
    detail.textContent=[a.period,n+" / "+a.target+" "+a.unit,a.xp ? a.xp+" XP" : ""].filter(Boolean).join(" · ");
    row.title=a.detail;
    row.append(name,detail);
    return row;
  }));
  get("history").replaceChildren(...list.map(row=>{
    const item=document.createElement("div");
    item.textContent=new Date(row.date).toLocaleDateString()+" · "+row.name+" · "+clock(row.time)+" · "+row.avg+" W";
    return item;
  }));
  get("recover").hidden = !data.resume;
  if (data.resume) get("recover").textContent="Resume "+data.resume.name+" · "+clock(data.resume.state.time);
  get("remember").checked=!!data.enabled;
}
export async function library(catalog) {
  awards=catalog.awards || [];
  try {
    if (desktop) {
      const res=await request("/library");
      if (!res.ok) throw Error();
      data=await res.json();
    } else data=JSON.parse(localStorage.getItem(key)||"{}");
    display();
  } catch { data={}; warning(); }
  get("remember").onchange=async e=>{
    data.enabled=e.target.checked;
    if (!data.enabled) delete data.resume;
    display();
    await write();
  };
  get("clear-library").onclick=async()=>{
    if (!confirm("Clear all measured history, recovery data and custom workouts saved on this device?")) return;
    data={};
    if (await write()) location.reload();
  };
  return data.workouts || [];
}
export function recovery() { return data.resume; }

export async function storePlan(plan) {
  data.workouts=[plan,...(data.workouts||[]).filter(p=>p.name!==plan.name)].slice(0,100);
  if (!await write()) throw Error();
}
export function checkpoint(ride,complete=false) {
  if (!data.enabled || !ride.sensor || !ride.points.length || ride.recorded) return;
  if (complete) {
    ride.recorded=true;
    saveBest(ride);
    if (data.resume?.state.id===ride.id) delete data.resume;
    const c=data.career??={distance:0,ascent:0,seconds:0,count:0};
    ride.rewards=recordCareer(c,ride,awards);
    data.history=[{date:ride.started,name:ride.world.name,time:ride.time,avg:ride.average},...(data.history||[])].slice(0,100);
  } else {
    if (ride.scene.terrain) return;
    const state=Object.fromEntries(fields.map(k=>[k,ride[k]]));
    const {plan,weight,ftp,model,fit,jersey,paint,custom,weeklyMinutes,ghost,traffic,bikeKg,cda,crr,tuned}=ride.options;
    data.resume={world:ride.world.id,name:ride.world.name,state,
      config:{plan,weight,ftp,model,fit,jersey,paint,custom,weeklyMinutes,ghost,traffic,bikeKg,cda,crr,tuned}, pose:ride.world.roam ? [...ride.scene.route.slice(0,7)] : null};
  }
  display();
  write();
}
export function restore(ride,record) {
  for (const k of fields) if (Object.hasOwn(record.state,k)) ride[k]=record.state[k];
  if (record.pose && ride.world.roam) ride.scene.route.set(record.pose);
  ride.assessment.interrupted=true;
  ride.speed=ride.soloSpeed=0;
}

// Keep one compact, distance-indexed best lap for each built-in world.
function saveBest(ride) {
  if (!ride.laps.length || ride.world.track || ride.world.roam) return;
  const time=Math.min(...ride.laps);
  const ghosts=data.ghosts??={};
  if (ghosts[ride.world.id]?.time<=time) return;
  const lap=ride.laps.indexOf(time), length=ride.scene.length;
  const start=ride.laps.slice(0,lap).reduce((a,b)=>a+b,0);
  let i=Math.floor(start);
  const marks=[[0,0]];
  for (let d=40;d<length;d+=40) {
    const position=d+lap*length;
    while (i<ride.points.length && Number(ride.points[i][4])<position) i++;
    if (i>=ride.points.length) return;
    const before=Number(ride.points[i-1]?.[4]||0);
    const at=i+(position-before)/Math.max(.01,Number(ride.points[i][4])-before)-start;
    marks.push([at,ride.points[i][2]]);
  }
  marks.push([time,marks.at(-1)[1]]);
  ghosts[ride.world.id]={marks,time};
}
export function ghostPose(ride) {
  if (ride.replay || !ride.options.ghost || !data.enabled) return null;
  const best=data.ghosts?.[ride.world.id];
  const elapsed=ride.time-ride.lapStart;
  if (!best || elapsed<0 || elapsed>=best.time) return null;
  let a=0,b=best.marks.length-1;
  while (b-a>1) {
    const mid=(a+b)>>1;
    if (best.marks[mid][0]<elapsed) a=mid;
    else b=mid;
  }
  const time=best.marks[a][0];
  const distance=40*(a+(elapsed-time)/Math.max(.001,best.marks[b][0]-time));
  const gap=distance-ride.position;
  if (gap < -10 || gap>120) return null;
  return {gap,distance,lane:-1.1,color:0xbbf6ff,turns:distance/6,ghost:true};
}
