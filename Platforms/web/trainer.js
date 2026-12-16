// Standard ShiftingTuning and FTMS Control Point procedures from the
// native trainer. No connection or read alone can initiate control.
export function gradeTarget(grade,gear) {
  if (gear<=1) return -400;
  const n=gear-12, low=Math.min(1,(gear-1)/8);
  const road=grade>0 ? .55*grade*1.032**n : grade*.25;
  const load=road*low+.9+3.65*(1.12**n-1)-(1-low)*2;
  return 5*Math.round(20*Math.max(-3.9,Math.min(14,load)));
}
const easy=[17,0,0,112,254,0,0];
export function loadPacket(target,previous=easy) {
  if (!target || target.grade===-400) return easy;
  if (target.watts!=null) {
    const before=previous[0]===5 ? previous[1]+256*previous[2] : 35;
    const watts=Math.min(before+20,800,Math.max(30,Math.round(target.watts)));
    return [5,watts&255,watts>>8];
  }
  const last=previous[0]===17 ? (previous[3]+256*previous[4])<<16>>16 : -400;
  const grade=Math.min(last+50,target.grade);
  return [17,0,0,grade&255,(grade>>8)&255,40,20];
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
  async update(sample,ride,now=performance.now()) {
    if (this.closed || this.releasing) return;
    if (!sample || !Number.isFinite(sample.rpm) || !Number.isFinite(sample.watts) || !Number.isFinite(ride.grade)) {
      this.release();return;
    }
    if (this.acquiring || this.pending || !this.running) return;
    const target=sample.rpm<35 ? null : ride.target ?
      {watts:ride.target} : {grade:gradeTarget(ride.grade,ride.gear)};
    if (target && now-this.last<400) return;
    const packet=loadPacket(target,this.applied);
    if (packet.every((n,i)=>this.applied[i]===n)) return;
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
