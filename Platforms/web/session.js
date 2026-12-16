// The same simulation clock drives the workout, sprint timer and recorded samples.
export const clamp = (x, min, max) => Math.max(min, Math.min(max, x));

export function clock(seconds) {
  const total = Math.floor(seconds);
  const two = n => String(n).padStart(2, "0");
  return (total >= 3600 ? Math.floor(total / 3600) + ":" : "") +
    two(Math.floor(total / 60) % 60) + ":" + two(total % 60);
}

import { sample } from "./scene.js";

export function targetFor(block, ftp, bias = 0) {
  if (!block?.percent) return null;
  const watts = block.absolute ? block.percent : ftp * block.percent / 100;
  return clamp(Math.round(watts * (100 + bias) / 100), 30, 800);
}

// Standard air, no wind. Mirror RoadLoad.step for builds without the Swift
// module and for rider masses outside its fixed 84 kg reference setup.
export function roadStep(v, watts, grade, dt, mass, draft = 0, cda = .32, crr = .004) {
  const slope = grade / 100;
  const normal = mass * 9.80665 / Math.hypot(1, slope);
  const base = normal * (slope + crr) + .091;
  if (!dt || (!v && !watts && base >= 0)) return [v, 0];
  const inertia = mass + 1.8;
  const k = dt / (2 * inertia);
  const load = u => base + u * (.0087 + .6125*cda*(1-draft)*u);
  function advance(u, scale) {
    const b = v - scale * load(u);
    if (!watts) return b;
    const root = Math.sqrt(b*b + 4*scale*watts);
    const powered = b < 0 ? 2*scale*watts/(root-b) : (b+root)*.5;
    return Math.min(powered, b + scale * normal * .5);
  }
  let u = v;
  for (let i = 0; i < 5; i++) u = Math.max(0, advance(u, k));
  if (watts > 0 && u*u < k*watts && u*normal*.5 > watts) {
    let end = u;
    for (let i = 0; i < 3; i++) end = Math.max(0, advance(end, 2*k));
    return [end, .5*(v+end)*dt];
  }
  if (2*u <= v) {
    const net = load(v*.5) - (watts ? normal*.5 : 0);
    return [0, .5*v*(net > 0 ? Math.min(dt, inertia*v/net) : dt)];
  }
  return [2*u-v, u*dt];
}

export class Ride {
  constructor(scene, physics, options = {}) {
    const {plan=null, ftp=220, weight=75, replay=false, sensor=false} = options;
    this.options = options;
    this.draft = this.heading = this.steer = this.brake = 0;
    this.assessment = new Assessment();
    if (scene.world.roam) {
      const {x,z,angle}=scene.start || {x:0,z:0,angle:0};
      this.heading=angle;
      scene.route.set([x,scene.elevation?.(x,z)??0,z,Math.sin(angle),0,-Math.cos(angle),0]);
    }
    this.scene = scene;
    this.physics = physics;
    this.world = scene.world;
    this.plan = plan;
    this.ftp = ftp;
    this.weight = weight;
    this.replay = replay;
    this.sensor = sensor;
    if (sensor) this.id = crypto.randomUUID();
    this.speed = this.soloSpeed = 8;
    this.gear = 12;
    this.erg = false;
    this.setpoint = clamp(Math.round(.6 * ftp / 5) * 5, 30, 800);
    this.bias = this.index = this.blockTime = 0;
    this.time = this.distance = this.turns = this.lapStart = 0;
    this.ascent = this.peak = this.joules = 0;
    this.points = [];
    this.laps = [];
    this.sprint = null;
    this.best = null;
    this.skipped = false;
  }
  get block() { return this.plan?.blocks[this.index]; }
  get target() { return this.erg ? this.setpoint : targetFor(this.block, this.ftp, this.bias); }
  get done() { return this.ended || (!!this.world.track && this.distance >= this.scene.length) || (this.replay ? this.distance >= this.scene.length : !!this.plan && !this.block); }
  get position() { return (this.replay || this.world.track) && this.distance >= this.scene.length ? this.scene.length : this.distance % this.scene.length; }
  get grade() { return this.world.roam ? this.scene.route[6] : sample(this.scene.route, 7, this.position, 6); }
  get average() { return this.time ? Math.round(this.joules / this.time) : 0; }
  shift(direction) {
    if (this.replay || this.done || (this.sensor && !this.plan && !this.control)) return;
    if (this.erg) this.setpoint = clamp(this.setpoint + direction*5, 30, 800);
    else if (!this.target) this.gear = clamp(this.gear + direction, 1, 24);
    else if (!this.plan.test) this.bias = clamp(this.bias + direction*5, -30, 30);
  }
  skip() {
    if (!this.block || this.plan.test) return;
    this.skipped = true;
    this.index++;
    this.blockTime = 0;
  }
  power(effort) {
    if (this.sensor) return [effort?.watts ?? 0, effort?.rpm ?? 0];
    if (this.replay) {
      const t = Math.min(this.time * 10, this.scene.samples - 1);
      return [sample(this.scene.trace, 4, t, 2), sample(this.scene.trace, 4, t, 3)];
    }
    const watts = this.target ?? clamp(effort + 10 * (this.gear - 12), 0, 1200);
    return [watts, watts ? Math.floor(88 + 3 * Math.sin(this.time / 6)) : 0];
  }
  get testing() {
    return this.sensor && this.plan?.test && this.block && (this.block.percent === 0 || (this.ramp && this.index > 0));
  }
  get ramp() { return this.plan?.test && this.plan.blocks[0].absolute; }
  interrupt() {
    if (this.testing) this.assessment.interrupted = true;
    this.sprint = null;
  }
  traffic(others) {
    this.draft = 0;
    if (this.replay || this.world.roam) return [];
    if (this.options.traffic) {
      // Stagger traffic on a repeating road and move out to pass.
      for (const [speed, spacing, start, car] of [[13,290,-28,true],[7,175,16,false],[9,210,47,false]]) {
        const gap = ((start+speed*this.time-this.distance+12)%spacing+spacing)%spacing-12;
        if (gap>115) continue;
        const lane = -(car ? 2.8 : 1.15)*clamp((8-Math.abs(gap))/5,0,1);
        others.push({gap, lane, car, color:speed===7?0xfcc149:0xef4384, distance:speed*this.time, turns:1.35*this.time});
      }
    }
    for (const {gap,lane=0,car,ghost} of others) {
      if (ghost || (this.world.track && this.distance+gap>this.scene.length)) continue;
      this.draft = Math.max(this.draft, wake(gap,lane,car));
    }
    return others;
  }
  roam(dt,meters) {
    const p = this.scene.route;
    this.heading += this.steer * Math.min(meters*.32,dt*1.6);
    p[3]=Math.sin(this.heading); p[5]=-Math.cos(this.heading);
    const x = p[0]+p[3]*meters, z=p[2]+p[5]*meters;
    const street = v=>Math.abs(v-Math.round(v/80)*80)<4.8;
    this.obstructed = this.scene.passable ? !this.scene.passable(x,z) : !street(x) && !street(z);
    if (this.obstructed) {
      // Allow a low-speed turn back toward the road edge.
      this.heading += this.steer * dt;
      this.speed = 0;
      return 0;
    }
    if (this.scene.elevation) {
      const h=this.scene.elevation;
      const y=h(x,z);
      this.ascent+=Math.max(0,y-p[1]);
      p[1]=y;
      p[6]=clamp((h(x+4*p[3],z+4*p[5])-y)*25,-30,30);
      p[4]=p[6]/100;
    }
    p[0]=x; p[2]=z;
    return meters;
  }
  // Split at whole seconds and interval boundaries even on a slow frame.
  advance(seconds, effort) {
    if (this.sensor && !effort) return;
    if (seconds > 0) this.started ??= Date.now();
    while (seconds > 1e-8 && !this.done) {
      const block = this.block;
      const dt = Math.min(.1, seconds, Math.floor(this.time) + 1 - this.time,
        block ? block.seconds - this.blockTime : Infinity);
      const old = this.distance;
      const y = () => sample(this.scene.route, 7, this.position, 1);
      const height = y();
      const [watts, rpm] = this.power(effort);
      if (this.testing) this.assessment.add(watts,dt,this.ramp);
      const neutral=!this.world.track && this.position>=200 && this.position<=450;
      const eligible=!this.world.roam && !this.plan?.test && !neutral && watts>0 && rpm>0;
      const band=eligible && this.pace>0;
      if (!eligible || band) this.draft=0;
      if (neutral) this.speed=this.soloSpeed;
      const {bikeKg=9,cda=.32,crr=.004}=this.options;
      const assisted=band || this.draft>0;
      if (assisted) this.soloSpeed=roadStep(this.soloSpeed,watts,this.grade,dt,this.weight+bikeKg,0,cda,crr)[0];
      if (this.replay) {
        const t = Math.min((this.time + dt) * 10, this.scene.samples - 1);
        this.distance = Math.min(this.scene.length, sample(this.scene.trace, 4, t, 0));
        this.speed = sample(this.scene.trace, 4, t, 1);
      } else if (band) {
        const v=this.speed+clamp(1.6*(Math.min(30,this.pace)-this.speed),-4,4)*dt;
        this.distance+=(this.speed+v)*.5*dt;
        this.speed=v;
      } else if (this.physics && this.weight === 75 && !this.world.roam && !this.draft && !this.options.tuned) {
        this.speed = this.physics.speed(this.speed, watts, this.grade, dt);
        this.distance += this.physics.meters();
      } else {
        const [speed, meters] = roadStep(this.speed, watts, this.grade, dt, this.weight + bikeKg,this.draft,cda,crr);
        this.speed = this.brake ? Math.max(0,this.speed-dt*6) : speed;
        this.distance += this.world.roam ? this.roam(dt,this.brake ? this.speed*dt : meters) : meters;
      }
      if (!assisted) this.soloSpeed=this.speed;
      if (this.world.track) this.distance = Math.min(this.scene.length,this.distance);
      this.turns += dt * rpm / 60;
      this.peak = Math.max(this.peak, watts);
      this.joules += watts * dt;
      if (!this.world.roam) this.ascent += Math.max(0, y() - height);
      if (!this.world.track && !this.world.roam) this.crossings(old, dt);
      this.time += dt;
      if (Math.abs(this.time - Math.round(this.time)) < 1e-8) {
        this.time = Math.round(this.time);
        this.points.push([this.time, Math.round(watts), Math.round(rpm), this.sensor ? effort.bpm : null, this.distance.toFixed(2),
          (this.speed * 3.6).toFixed(2), this.grade.toFixed(2), this.target || this.replay || this.sensor ? null : this.gear, this.target]);
      }
      this.blockTime += dt;
      if (block && this.blockTime + 1e-8 >= block.seconds) {
        this.index++;
        this.blockTime = 0;
      }
      seconds -= dt;
    }
  }
  crossings(old, dt) {
    const { length, sprintStart, sprintEnd } = this.world;
    const base = Math.floor(old / length) * length;
    const crossed = gate => old < base + gate && this.distance >= base + gate;
    const at = gate => this.time + dt * (base + gate - old) / (this.distance - old);
    if (crossed(sprintStart)) this.sprint = at(sprintStart);
    if (crossed(sprintEnd) && this.sprint !== null) {
      this.lastSprint = at(sprintEnd) - this.sprint;
      this.best = Math.min(this.best ?? Infinity, this.lastSprint);
      this.sprint = null;
    }
    if (crossed(length)) {
      this.laps.push(at(length) - this.lapStart);
      this.lapStart = at(length);
    }
  }
  csv() {
    return "time_s,power_W,cadence_rpm,heart_rate_bpm,distance_m,speed_kph,grade_percent,gear,target_W\n" +
      this.points.map(point => point.join(",") + "\n").join("");
  }
}

// Drafting.swift, clear air. Combine only the strongest aligned wake.
export function wake(gap,lane,car=false) {
  if (car) {
    const d = gap - 3;
    return d>0 && d<50 && Math.abs(lane)<.6 ? .6/(1+d/5)*Math.min(1,(50-d)/10) : 0;
  }
  if (gap<=1.8 || gap>=18) return 0;
  const clear=gap-1.8;
  return .38*Math.exp(-((lane/(.55+.04*clear))**2))/(1+clear/3)*Math.min(1,clear/.2,(18-gap)/4);
}

// Weight samples by actual elapsed time. The ramp peak can occur between
// second boundaries on either an incoming or outgoing change in power.
export class Assessment {
  constructor() {
    this.window = [];
    this.seconds = this.joules = this.best = 0;
  }
  add(power,dt,ramp) {
    if (this.interrupted || !(power>=0 && power<=4000)) { this.interrupted=true; return; }
    if (!ramp) { this.seconds+=dt; this.joules+=dt*power; return; }
    const last=this.window.at(-1);
    if (last?.power===power) last.dt+=dt;
    else this.window.push({power,dt});
    const fill=Math.min(dt,60-this.seconds);
    this.seconds+=fill; this.joules+=fill*power;
    if (this.seconds<60-1e-8) return;
    this.best=Math.max(this.best,this.joules);
    dt-=fill;
    while (dt>1e-10) {
      const first=this.window[0], drop=Math.min(dt,first.dt);
      this.joules+=drop*(power-first.power);
      first.dt-=drop; dt-=drop;
      if (first.dt<1e-10) this.window.shift();
      this.best=Math.max(this.best,this.joules);
    }
  }
  estimate(ramp) {
    if (this.interrupted || this.seconds < (ramp?60:1200)-1e-7) return null;
    const ftp=Math.round((ramp ? this.best/60*.75 : this.joules/1200*.95)+1e-8);
    return ftp>=40 && ftp<=600 ? ftp : null;
  }
}
