// Mirror ShiftingTuning.swift while retaining the portable transport's
// conservative first-write interval and rise limit for all shifts.
export const shiftFields=[
  ["base", "Gear 12 offset (% grade)", -2, 4, 0.9, 0.05],
  ["spread", "Gear curve scale", 0, 7, 3.65, 0.05],
  ["progression", "Gear curve multiplier per gear", 1, 1.2, 1.12, 0.001],
  ["gain", "Positive gear offset gain", 0.25, 1.5, 1, 0.01],
  ["uphill", "Uphill grade gain", 0, 1, 0.55, 0.01],
  ["uphillProgression", "Uphill multiplier per gear", 1, 1.08, 1.032, 0.001],
  ["downhill", "Downhill grade gain", 0, 0.6, 0.25, 0.01],
  ["taper", "Gears over which low-load taper fades", 1, 12, 8, 1],
  ["relief", "Low-gear relief (% grade)", 0, 4, 2, 0.05],
  ["minimum", "Minimum load (% grade)", -3.9, 0, -3.9, 0.05],
  ["maximum", "Maximum load (% grade)", 0, 14, 14, 0.05],
  ["rampStep", "Subsequent rise limit (% grade)", 0.05, 0.5, 0.5, 0.05],
  ["rampInterval", "Subsequent write interval (s)", 0.4, 1.5, 0.4, 0.05],
  ["rolling", "Rolling resistance (×0.0001)", 0, 40, 40, 1],
  ["windDrag", "Air drag (×0.01 kg/m)", 0, 20, 20, 1],
  ...Array.from({length:23},(_,i)=>["gear"+(i+2),"Gear "+(i+2)+" correction (% grade)",-4,4,0,.05])
];
export function shiftProfile(changes={}) {
  const values={};
  for (const [id,,min,max,initial,step] of shiftFields) {
    const n=changes[id]??initial;
    if (!Number.isFinite(n) || n<min || n>max) throw Error("Invalid trainer setting");
    values[id]=Math.round(1000*(min+Math.round((n-min)/step)*step))/1000;
  }
  return Object.freeze(values);
}
const standard=shiftProfile();
export function gradeTarget(grade,gear,profile=standard) {
  if (gear<=1) return -400;
  const p=profile;
  let load=p.minimum;
  // A downshift must never increase load, even for custom corrections.
  for (let i=2;i<=Math.min(24,gear);i++) {
    const n=i-12,low=Math.min(1,(i-1)/p.taper);
    const road=grade>0 ? p.uphill*grade*p.uphillProgression**n : grade*p.downhill;
    const offset=p.base+p.spread*(p.progression**n-1);
    load=Math.max(load,road*low+(offset>0?offset*p.gain:offset)-(1-low)*p.relief+p["gear"+i]);
  }
  const value=20*Math.min(p.maximum,load);
  return 5*Math.sign(value)*Math.round(Math.abs(value));
}
const easy=[17,0,0,112,254,0,0];
export function loadPacket(target,previous=easy,profile=standard) {
  if (!target || target.grade===-400) return easy;
  if (target.watts!=null) {
    const before=previous[0]===5 ? previous[1]+256*previous[2] : 35;
    const watts=Math.min(before+20,800,Math.max(30,Math.round(target.watts)));
    return [5,watts&255,watts>>8];
  }
  const last=previous[0]===17 ? (previous[3]+256*previous[4])<<16>>16 : -400;
  const grade=Math.min(last+Math.round(profile.rampStep*100),target.grade);
  return [17,0,0,grade&255,(grade>>8)&255,profile.rolling,profile.windDrag];
}

// Inspect fresh measurements only after the ramp has reached its target.
// Match TrainerControl.ERGRecovery. Acknowledgements alone cannot tell
// whether the trainer is still holding the requested wattage.
export class ERGRecovery {
  constructor(target) {
    this.target=target;
    this.last=-Infinity;
    this.status="";
  }
  retry({watts,rpm},fields,now,appliedAt) {
    const time=fields?.watts?.at,cadence=fields?.rpm?.at;
    const fresh=t=>Number.isFinite(t) && t<=now && now-t<=2200;
    if (!fresh(time) || !fresh(cadence) || rpm<45) {
      this.high=this.settled=null;
      return false;
    }
    if (time<=appliedAt || time<=this.last) return false;
    if (time-this.last>2200) this.high=this.settled=null;
    this.last=time;
    const delta=watts-this.target;
    if (this.resent!=null) {
      if (Math.abs(delta)<=Math.max(10,Math.floor(this.target/10))) {
        this.settled??=time;
        if (time-this.settled>=3000) {
          this.resent=this.settled=this.high=null;
          this.status="";
        }
      } else {
        this.settled=null;
        if (time-this.resent>=5000) this.status="ERG off target";
      }
      return false;
    }
    if (delta<Math.max(25,Math.floor(this.target*.15))) {this.high=null;return false;}
    if (this.high==null || Math.abs(rpm-this.rpm)>5) {
      this.high=time;
      this.rpm=rpm;
      return false;
    }
    if (time-this.high<5000) return false;
    this.resent=now;
    this.status="ERG target resent";
    return true;
  }
}

export class Controller {
  constructor(point,status,drop) {
    this.point=point;
    this.status=status;
    this.drop=drop;
    this.indication=event=>{
      const v=event.target.value;
      if (!this.pending || v.byteLength<3 || v.getUint8(0)!==128 ||
          v.getUint8(1)!==this.pending.op || v.getUint8(2)!==1) {
        this.fail(); return;
      }
      this.pending.resolve();
    };
    this.machine=event=>{
      const v=event.target.value;
      if (!v.byteLength) return;
      const code=v.getUint8(0);
      if (code===255 || code===3 || (code===1 && this.pending?.op!==1) || (code===2 && !this.releasing)) this.fail();
    };
    point.addEventListener("characteristicvaluechanged",this.indication);
    status.addEventListener("characteristicvaluechanged",this.machine);
  }
  async command(packet) {
    if (this.closed || this.pending) throw Error("Controller unavailable");
    let timer;
    try {
      const ack=new Promise((resolve,reject)=>{
        this.pending={op:packet[0],resolve,reject};
        timer=setTimeout(()=>this.fail(),2000);
      });
      // Both the GATT write and matching FTMS indication must arrive.
      await Promise.all([ack,this.point.writeValueWithResponse(Uint8Array.from(packet))]);
      if (this.closed) throw Error("Disconnected");
      this.applied=packet;
      this.appliedAt=performance.now();
    } finally { clearTimeout(timer); this.pending=null; }
  }
  async start() {
    this.acquiring=true;
    try {
      await this.point.startNotifications();
      if (this.closed) return;
      await this.status.startNotifications();
      if (this.closed) return;
      await this.command([0]);
      if (!this.releasing) {
        await this.command([7]);
        this.running=true;
        await this.command(easy);
      }
      this.last=performance.now();
    } catch { this.fail(); }
    finally { this.acquiring=false; if (this.releasing) this.release(); }
  }
  async update(sample,ride,now=performance.now(),fields) {
    if (this.closed || this.releasing) return;
    if (!sample || !Number.isFinite(sample.rpm) || !Number.isFinite(sample.watts) || !Number.isFinite(ride.grade)) {
      this.release();return;
    }
    if (this.acquiring || this.pending || !this.running) return;
    const profile=ride.options?.shifting || standard;
    const target=sample.rpm<35 ? null : ride.target ?
      {watts:ride.target} : {grade:gradeTarget(ride.grade,ride.gear,profile)};
    if (this.recovery?.target!==target?.watts) this.recovery=target?.watts ? new ERGRecovery(target.watts) : null;
    if (target && now-this.last<(target.watts ? 400 : profile.rampInterval*1000)) return;
    const packet=loadPacket(target,this.applied,profile);
    if (packet.every((n,i)=>this.applied[i]===n) &&
        !(target?.watts && this.recovery.retry(sample,fields,now,this.appliedAt))) return;
    this.last=now;
    try { await this.command(packet); } catch { this.fail(); }
    if (this.releasing) this.release();
  }
  release() {
    if (this.closed || this.stopping) return this.stopping;
    if (!this.releasing) {
      this.releasing=true;
      this.deadline=setTimeout(()=>this.fail(),3000);
    }
    if (this.acquiring && !this.pending && !this.running) {this.close();return;}
    if (this.pending || this.acquiring) return;
    this.stopping=(async()=>{
      try {
        if (this.running) {
          if (this.applied!==easy) await this.command(easy);
          await this.command([8,1]);
        }
        await this.command([1]);
        this.close();
      } catch { this.fail(); }
    })();
    return this.stopping;
  }
  close() {
    this.closed=true;
    clearTimeout(this.deadline);
    this.pending?.reject(Error("Trainer stopped"));
    this.point.removeEventListener("characteristicvaluechanged",this.indication);
    this.status.removeEventListener("characteristicvaluechanged",this.machine);
  }
  fail() {
    if (!this.closed) { this.close();this.drop(); }
  }
}

// Observe normal, rider-initiated shifts. This sampler never requests control
// or writes a load. Use sensor notification times, not repeated video frames.
export class ShiftTrial {
  constructor() {this.samples=[];}
  observe(ride,sample,controller,at) {
    if (!ride?.control || !sample || sample.rpm<35 || ride.target || !controller?.running ||
        controller.closed || controller.releasing || !Number.isFinite(at)) {
      this.reset();
      return;
    }
    const {gear,grade}=ride;
    const target=gradeTarget(grade,gear,ride.options.shifting);
    const packet=controller.applied;
    const applied=packet?.[0]===17 ? (packet[3]+256*packet[4])<<16>>16 : null;
    if (this.shift && (gear!==this.shift.to || at-this.shift.start>15000 || Math.abs(grade-this.shift.grade)>.25)) this.reset();
    if (controller.pending || applied!==target) {
      this.samples=[];
      this.ready=null;
      return;
    }
    if (this.samples.length && (this.samples.at(-1).gear!==gear || at-this.samples.at(-1).at>2000 ||
        Math.abs(grade-this.samples[0].grade)>.25)) this.samples=[];
    if (at<=this.samples.at(-1)?.at || at<controller.appliedAt) return;
    this.samples.push({at,gear,grade,watts:sample.watts,rpm:sample.rpm});
    while (this.samples.length>64 || at-this.samples[0].at>4500) this.samples.shift();
    this.ready=null;
    if (this.samples.length<3 || at-this.samples[0].at<3000) return;
    const mean=key=>this.samples.reduce((sum,s)=>sum+s[key],0)/this.samples.length;
    const rpm=mean("rpm");
    if (this.samples.some(s=>Math.abs(s.rpm-rpm)>5)) return;
    const window={gear,grade,target,rpm:Math.round(rpm),watts:Math.round(mean("watts"))};
    if (!this.shift) {this.ready=window;return;}
    const {before,start}=this.shift;
    const ack=controller.appliedAt>=start ? Math.round(controller.appliedAt-start) : null;
    this.reset();
    return {before,after:window,ack};
  }
  begin(to,now) {
    const before=this.ready;
    this.reset();
    if (before && Math.abs(to-before.gear)===1) this.shift={before,to,start:now,grade:before.grade};
  }
  reset() {this.shift=this.ready=null;this.samples=[];}
}
