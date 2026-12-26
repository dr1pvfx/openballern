// The same simulation clock drives the workout, sprint timer and recorded samples.
export const clamp = (x, min, max) => Math.max(min, Math.min(max, x));

// One screen lock per visible ride. A pause can arrive while the browser
// is still deciding whether to grant the request.
export function rideDisplay(wakeLock) {
  let current;
  return async function keepAwake(active) {
    if (!wakeLock) return;
    if (!active) {
      const previous = current;
      current = undefined;
      if (previous) await previous.then(lock => lock.release()).catch(() => {});
      return;
    }
    if (current) return;
    let request;
    const clear = () => { if (current === request) current = undefined; };
    try {
      request = current = wakeLock.request("screen");
      const lock = await request;
      if (lock.released) clear();
      else lock.addEventListener("release", clear, {once:true});
    } catch {
      // Low power mode or browser policy can deny a lock. Keep riding.
      clear();
    }
  };
}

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

// Keep these visual cues aligned with WorkoutCallout.swift. They read the
// ride clock and recorded samples and never send commands to the bike.
function span(seconds) {
  if (seconds < 60) return seconds+" s";
  return Math.floor(seconds/60)+" min"+(seconds%60 ? " "+seconds%60+" s" : "");
}

function cue(kind, title, message, countdown = null) {
  return {kind, title, message, countdown};
}

function startCue(ride) {
  const {block, heartGoal, target, ftp, plan, index, bias} = ride;
  const length = span(block.seconds);
  if (heartGoal) return cue("pulse", "Heart rate · "+heartGoal+" bpm", "Keep a steady spin as the target settles.");
  if (!target) return cue("effort", "Self-paced", "Find a sustainable rhythm for "+length+".");
  const watts = target+" W", prev = targetFor(plan.blocks[index-1], ftp, bias);
  if (index && block.seconds < 20 && target <= prev) return null;
  if (!index && target <= ftp*.75) return cue("easy", "Get moving", "Start smoothly at "+watts+" for "+length+".");
  if (index && index === plan.blocks.length-1 && target*3 <= ftp*2) {
    return cue("easy", "Cool down", "Spin lightly at "+watts+". Relax your grip.");
  }
  if (ride.ramp) return cue("effort", "Ramp step", "Keep your cadence steady at "+watts+".");
  if (block.seconds <= 20 && target > ftp) return cue("effort", "Quick effort", "Accelerate smoothly to "+watts+".");
  if (prev && target < prev) {
    if (target <= ftp*.75) return cue("easy", "Recover", "Ease back to "+watts+". Let your breathing settle.");
    return cue("effort", "Settle in", "Ease to "+watts+" and keep the pressure on.");
  }
  if (target > ftp && prev >= Math.floor(ftp*.9) && prev <= ftp) {
    return cue("effort", "Surge", "Lift to "+watts+" for "+length+" without bouncing.");
  }
  if (target > ftp) return cue("effort", "Hard effort", "Aim for "+watts+" for "+length+". Stay smooth.");
  if (target >= Math.floor(ftp*.9)) {
    return cue("effort", "Steady pressure", "Hold "+watts+" for "+length+". Pace it evenly.");
  }
  return cue("effort", "Find your rhythm", "Settle at "+watts+" for "+length+".");
}

function checkIn(ride, samples, round) {
  if (samples.some(p => !p[1] || (p[2] ?? 90) < 55)) {
    return cue("form", "Reset", "Ease the load if you need to find your rhythm.");
  }
  const goal = ride.heartGoal;
  if (goal) {
    if (!samples.every(p => p[3] >= 40 && p[3] <= 240)) {
      return cue("pulse", "Check heart rate", "Check your sensor when it’s convenient.");
    }
    if (samples.every(p => Math.abs(p[3]-goal) <= 3)) {
      return cue("praise", "On target", "Right around "+goal+" bpm. Nice pacing!");
    }
    return cue("pulse", "Heart rate · "+goal+" bpm", "Pedal evenly. Give your heart rate time to settle.");
  }
  if (ride.plan.test && (!ride.block.percent || (ride.ramp && ride.index))) {
    return cue("form", "Check your form", "Relax your shoulders and keep a steady rhythm.");
  }
  const variation = ride.index+Math.floor(round/2);
  if (samples.every(p => p[8])) {
    const errors = samples.map(p => (p[1]-p[8])/p[8]);
    const mean = errors.reduce((a,b) => a+b,0)/errors.length;
    if (mean > .08) return cue("form", "Above target", "Ease the pressure on the pedals a little.");
    if (mean < -.08) return cue("form", "Below target", "Find a smooth spin. Lower the target if needed.");
    if (!(round%2) && errors.every(e => Math.abs(e) <= .08)) {
      const praise = ["Great pacing. Keep that rhythm!", "Nice work keeping the power steady!",
        "You’re right on it. Smooth and steady!"];
      return cue("praise", "On target", praise[variation%praise.length]);
    }
  }
  const tips = ["Soften your elbows and relax your grip.", "Drop your shoulders and look ahead.",
    "Keep your hips still and pedal in smooth circles.", "Take a moment to settle your breathing."];
  return cue("form", "Check your form", tips[variation%tips.length]);
}

export function workoutCallout(ride) {
  const {block, plan, index, target, blockTime} = ride;
  if (!block || ride.replay || ride.done || (plan.test && ride.assessment.interrupted)) return null;
  const time = Math.floor(blockTime+1e-7), left = block.seconds-time;
  if (block.seconds >= 25 && left <= 8) {
    const next = plan.blocks[index+1];
    if (!next) return cue("easy", "Almost there", "Finish smoothly at your own rhythm.", left);
    const length = span(next.seconds), watts = targetFor(next, ride.ftp, ride.bias);
    if (!watts) return cue("next", "Up next", "Choose a pace you can hold for "+length+".", left);
    const verb = !target ? "Settle at" : watts > target ? "Build to" : watts < target ? "Ease to" : "Hold";
    return cue("next", "Up next", verb+" "+watts+" W for "+length+".", left);
  }
  if (time < Math.min(7, Math.max(3, Math.floor(block.seconds/4)))) {
    const start = startCue(ride);
    if (!plan.test && start?.kind === "effort" && target > ride.ftp*.75) {
      const repeats = plan.blocks.map((_,i) => i).filter(i => {
        const other = plan.blocks[i];
        return other.seconds === block.seconds && !!other.absolute === !!block.absolute && other.percent === block.percent;
      });
      if (repeats.length > 1) start.title += " · "+(repeats.indexOf(index)+1)+" of "+repeats.length;
    }
    return start;
  }
  if (time >= 15 && ride.lastDrinkBreak && ride.time-ride.lastDrinkBreak < 7) {
    return cue("drink", "Drink break", "Take a sip if you’re thirsty.");
  }
  if (time < 40) return null;
  const age = (time-40)%90, end = ride.points.length-age;
  if (age >= 7 || left+age < 22 || end < 10) return null;
  return checkIn(ride, ride.points.slice(end-10,end), Math.floor((time-40)/90));
}

// Keep the calm reference curve in sync with RoadLoad.step. Weather affects
// virtual speed. The trainer control loop keeps its own limits.
export function roadStep(v, watts, grade, dt, mass, draft = 0, cda = .32, crr = .004, air = null, build = {}) {
  const slope = grade / 100;
  const normal = mass * 9.80665 / Math.hypot(1, slope);
  const base = normal * (slope + crr + (air?.wet || 0)) + .091;
  if (!dt || (!v && !watts && base >= 0)) return [v, 0];
  const inertia = mass + (build.inertia ?? 1.8);
  watts *= build.efficiency ?? 1;
  const k = dt / (2 * inertia);
  // Canopies and novelty bodywork resist forward motion even in a draft.
  // They collapse in a tailwind instead of acting as sails.
  const diameter=build.design?.physics ? Number(build.design.styles?.windbreakDiameter)||0 : 0;
  const novelty=build.design?.physics && build.design.novelty ? Math.max(0,cda-.25) : 0;
  const rearward=novelty+1.15*Math.PI*(diameter/200)**2;
  const area=(cda-novelty)*(1-draft);
  const load = u => {
    if (!air) return base + u * (.0087 + .6125*(area+rearward)*u);
    const axial=u+air.head;
    return base+.0087*u+.5*air.density*(area+(axial>0?rearward:0))*axial*Math.hypot(axial,air.cross);
  };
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

// Standard browser gamepad mapping. Ignore axes near centre and trigger noise.
export function gamepadInput(pad) {
  const button=i=>clamp(Number(pad?.buttons[i]?.value)||0,0,1);
  const x=clamp(Number(pad?.axes[0])||0,-1,1);
  const stick=Math.sign(x)*Math.max(0,(Math.abs(x)-.15)/.85);
  const brake=Math.max(button(6),button(7));
  return {steer:button(15)-button(14)||stick,brake:brake>.05 ? brake : 0};
}

// Match the native ride clock. After loss of signal retain reductions only.
class HeartRateControl {
  offset = 0;
  interrupt() {
    this.offset = Math.min(0, this.offset);
    this.sum = this.count = 0;
    this.settled = false;
  }
  constructor() { this.interrupt(); }
  sample(bpm, goal, ftp, pedalling) {
    if (!(bpm >= 40 && bpm <= 240 && pedalling)) return this.interrupt();
    this.sum += bpm;
    if (++this.count < (this.settled ? 30 : 60)) return;
    const mean = Math.round(this.sum / this.count);
    const step = clamp(Math.floor(ftp / 50), 1, 5), max = Math.floor(ftp / 10);
    if (mean < goal - 3 && bpm < goal - 3) this.offset = Math.min(max, this.offset + step);
    if (mean > goal + 3 && bpm > goal + 3) this.offset = Math.max(-max, this.offset - step);
    this.sum = this.count = 0;
    this.settled = true;
  }
}

export function heartTarget(plan, threshold) {
  return plan?.heartPercent && threshold >= 80 && threshold <= 220 ?
    Math.round(threshold * plan.heartPercent / 100) : null;
}

export class Ride {
  constructor(scene, physics, options = {}, offset = 0) {
    // A friend's position advances the road, never the rider's odometer,
    // uploaded activity or climbing credit.
    this.routeOffset = offset;
    const {plan=null, ftp=220, weight=75, replay=false, sensor=false} = options;
    this.options = options;
    this.draft = this.heading = this.steer = this.brake = 0;
    this.assessment = new Assessment();
    if (scene.world.roam) {
      const {x,z,angle}=scene.start || {x:0,z:0,angle:0};
      this.heading=angle;
      this.px=x;this.pz=z;
      this.turn=this.assist=this.assistIn=0;
      this.filteredHeight=this.climbBase=scene.elevation?.(x,z)??0;
      scene.route.set([x,scene.elevation?.(x,z)??0,z,Math.sin(angle),0,-Math.cos(angle),0]);
      // The mutable road frame only holds the current position. Keep a
      // separate trace for local FIT export, outside CSV and shared telemetry.
      if (sensor) this.roamTrace = [scene.route.slice(0,3)];
    }
    this.scene = scene;
    this.physics = physics;
    this.world = scene.world;
    this.plan = plan;
    this.pulse = new HeartRateControl();
    this.goal = options.custom ? null : heartTarget(plan, options.thresholdHR);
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
    this.ascent = this.peak = this.peakSpeed = this.joules = 0;
    this.points = [];
    this.lastDrinkBreak = 0;
    this.laps = [];
    this.sprint = null;
    this.best = null;
    this.skipped = false;
    this.reports=0;
    this.parkedCount=0;
    this.nextCar=sensor ? 120+Math.random()*120 : 8;
  }
  get block() { return this.plan?.blocks[this.index]; }
  get freeRide() { return !this.plan || !!this.workoutStats; }
  get heartGoal() { return this.block && this.index === 2 ? this.goal : null; }
  get target() {
    if (this.erg) return this.setpoint;
    const watts = targetFor(this.block, this.ftp, this.bias);
    return this.heartGoal && watts ? clamp(watts + this.pulse.offset, 30, 800) : watts;
  }
  get courseDistance() { return this.distance + this.routeOffset; }
  get done() { return this.ended || (!!this.world.track && this.courseDistance >= this.scene.length) || (this.replay ? this.distance >= this.scene.length : !this.freeRide && !this.block); }
  get position() { return (this.replay || this.world.track) && this.courseDistance >= this.scene.length ? this.scene.length : this.courseDistance % this.scene.length; }
  get grade() { return this.world.roam ? this.scene.route[6] : sample(this.scene.route, 7, this.position, 6); }
  get average() { return this.time ? Math.round(this.joules / this.time) : 0; }
  // Match the native ride's estimate at 22% cycling efficiency.
  get estimatedCalories() { return Math.round(this.joules / (4184 * .22)); }
  shift(direction) {
    if (this.replay || this.done || (this.sensor && this.freeRide && !this.control)) return;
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
    this.pulse.interrupt();
    if (this.testing) this.assessment.interrupted = true;
    this.sprint = null;
  }
  get canReport() {
    return this.car && !this.car.reported && this.car.age>=3.2 && this.car.age<15.2;
  }
  report() {
    if (!this.canReport) return;
    this.reports++;
    this.car.reported=true;
  }
  get canAct() {
    const p=this.parked;
    return !!p && !p.armed && p.gap>=-1 && p.gap<=clamp(this.speed*1.8,9,35);
  }
  arm() {
    if (this.canAct) this.parked.armed=true;
  }
  advanceCar(dt,meters) {
    if (!this.options.traffic || this.world.roam || this.world.id === "glenmore" || this.world.circuit || this.replay) return;
    const p=this.parked;
    if (p) {
      p.gap-=meters;
      if (p.impact!=null) p.impact+=dt;
      else if (p.armed && p.gap<=(p.scooter ? .36 : 1.15)) p.impact=0;
      if (p.gap < -18) this.parked=null;
    } else if (meters>0) {
      const gap=this.parkedCount ? 95+70*Math.random() : 70;
      if (!this.world.track || this.courseDistance+gap+3<this.scene.length) {
        this.parked={gap,scooter:++this.parkedCount%2===1};
      }
    }
    if (meters>0) this.nextCar-=dt;
    if (!this.car && this.nextCar<=0 && (!this.world.track || this.courseDistance+30<this.scene.length)) {
      this.car={age:0,gap:-12,lane:-2.8,lead:0};
      this.nextCar=120+Math.random()*120;
    }
    const car=this.car;
    if (!car) return;
    car.age+=dt;
    if (car.age<3.2) {
      const t=clamp((car.age-2.6)/.6,0,1);
      car.gap=car.age<2.6 ? 6*(car.age-2) : 3.6+.05*t;
      car.lane=-2.8*(1-t*t*(3-2*t));
      return;
    }
    car.speed??=Math.max(3,1.3*this.speed);
    car.lead+=meters;
    if (car.lead>=500 || car.gap>=55) car.leaving=true;
    if (car.leaving) car.speed=Math.max(this.speed+5,car.speed+3*dt);
    car.gap=Math.max(3.65,car.gap+car.speed*dt-meters);
    car.lane=0;
    if (car.gap<=3.65) car.speed=Math.max(this.speed,car.speed);
    if (car.gap>100 && car.age>=15.2) this.car=null;
  }
  traffic(others) {
    this.draft = 0;
    if (this.world.roam) {
      for (const rider of others) {
        if (rider.speed>.1 && Math.cos(rider.heading-this.heading)>.92)
          this.draft=Math.max(this.draft,wake(rider.gap,rider.lane));
      }
      return others;
    }
    if (this.replay) return [];
    if (this.options.traffic && !this.world.circuit && this.world.id !== "glenmore") {
      if (this.parked) {
        const {gap,scooter,impact}=this.parked;
        others.push({gap,car:true,parked:true,lane:scooter ? .85 : 1.74,scooter,impact});
      }
      // Stagger traffic on a repeating road and move out to pass.
      if (this.car) others.push({gap:this.car.gap,lane:this.car.lane,car:true});
      for (const [speed, spacing, start] of [[7,175,16],[9,210,47]]) {
        const gap = ((start+speed*this.time-this.distance+12)%spacing+spacing)%spacing-12;
        if (gap>115) continue;
        const lane = -1.15*clamp((8-Math.abs(gap))/5,0,1);
        others.push({gap, lane, speed, color:speed===7?0xfcc149:0xef4384, distance:speed*this.time, turns:1.35*this.time});
      }
    }
    for (const {gap,lane=0,car,ghost,parked} of others) {
      if (ghost || parked || (this.world.track && this.courseDistance+gap>this.scene.length)) continue;
      this.draft = Math.max(this.draft, wake(gap,lane,car));
    }
    return others;
  }
  roam(dt,meters) {
    const p = this.scene.route;
    let x,z;
    if (this.scene.cells) {
      this.scene.stream(this.px,this.pz);
      this.turn+=(this.steer-this.turn)*(1-Math.exp(-dt*10));
      this.assistIn-=dt;
      if (this.steer || Math.abs(this.turn)>.04) {
        this.assistIn=.25;
        this.assist=0;
      } else if (this.assistIn<=0) {
        this.assistIn=.08;
        this.assist=this.scene.align(this.px,this.pz,p[3],p[5]);
      }
      const v=Math.max(.1,meters/dt);
      const limit=Math.min(.4,1.3/v,(this.weather?.intensity?3.4:5.3)/(v*v));
      const yaw=this.obstructed || (this.brake>.4 && v<.5) ? this.turn*dt*1.6 :
        clamp(this.turn*limit+this.assist,-limit,limit)*meters;
      const mid=this.heading+yaw*.5,run=meters/Math.hypot(1,p[4]);
      this.heading+=yaw;
      x=this.px+Math.sin(mid)*run;
      z=this.pz-Math.cos(mid)*run;
    } else {
      this.heading+=this.steer*(this.brake>.4 && this.speed<.5 ? dt*1.6 : Math.min(meters*.32,dt*1.6));
      x=p[0]+Math.sin(this.heading)*meters;
      z=p[2]-Math.cos(this.heading)*meters;
    }
    p[3]=Math.sin(this.heading); p[5]=-Math.cos(this.heading);
    const street = v=>Math.abs(v-Math.round(v/80)*80)<4.8;
    this.obstructed = this.scene.passable ? !this.scene.passable(x,z) || !this.scene.passable(x+.84*p[3],z+.84*p[5]) : !street(x) && !street(z);
    if (this.obstructed) {
      // Allow a low-speed turn back toward the road edge.
      if (!this.scene.cells) this.heading += this.steer * dt;
      this.speed = 0;
      return 0;
    }
    if (this.scene.elevation) {
      const h=this.scene.elevation;
      const y=h(x,z);
      this.px=x;this.pz=z;
      this.filteredHeight+=(y-this.filteredHeight)*(1-Math.exp(-meters/2));
      if (Math.abs(this.filteredHeight-this.climbBase)>=.4) {
        this.ascent+=Math.max(0,this.filteredHeight-this.climbBase);
        this.climbBase=this.filteredHeight;
      }
      p[1]=y;
      const slope=(h(x+6*p[3],z+6*p[5])-h(x-6*p[3],z-6*p[5]))*100/12;
      p[6]+=(clamp(slope,-18,18)-p[6])*(1-Math.exp(-dt*2.5));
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
      if (this.heartGoal && !(effort?.bpm >= 40 && effort.bpm <= 240)) this.pulse.interrupt();
      if (this.testing) this.assessment.add(watts,dt,this.ramp);
      const neutral=!this.world.roam && !this.world.track &&
        this.position >= this.world.sprintStart - 50 && this.position <= this.world.sprintEnd;
      const eligible=!this.brake && !this.obstructed && !this.plan?.test && !neutral && watts>0 && rpm>0;
      const band=this.banded=eligible && this.pace>0;
      if (!eligible || band) this.draft=0;
      if (neutral) this.speed=this.soloSpeed;
      const {bikeKg=9,cda=.32,crr=.004}=this.options;
      const assisted=band || this.draft>0;
      const air=this.weather?.air(this.world.roam ? this.heading :
        Math.atan2(sample(this.scene.route,7,this.position,3),-sample(this.scene.route,7,this.position,5)));
      if (assisted) this.soloSpeed=roadStep(this.soloSpeed,watts,this.grade,dt,this.weight+bikeKg,0,cda,crr,air,this.options)[0];
      if (this.replay) {
        const t = Math.min((this.time + dt) * 10, this.scene.samples - 1);
        this.distance = Math.min(this.scene.length, sample(this.scene.trace, 4, t, 0));
        this.speed = sample(this.scene.trace, 4, t, 1);
      } else if (band) {
        const v=this.speed+clamp(1.6*(Math.min(30,this.pace)-this.speed),-4,4)*dt;
        const meters=(this.speed+v)*.5*dt;
        this.speed=v;
        this.distance+=this.world.roam ? this.roam(dt,meters) : meters;
      } else if (this.physics && this.weight === 75 && !this.world.roam && !this.draft && !this.options.tuned && !air) {
        this.speed = this.physics.speed(this.speed, watts, this.grade, dt);
        this.distance += this.physics.meters();
      } else {
        const initial=this.speed, brake=this.world.roam ? Number(this.brake) : 0;
        const [speed, meters] = roadStep(initial, watts*(1-brake), this.grade, dt, this.weight + bikeKg,this.draft,cda,crr,air,this.options);
        this.speed = Math.max(0,speed-brake*dt*(air?.wet?3.8:5.5));
        this.distance += this.world.roam ? this.roam(dt,brake ? .5*(initial+this.speed)*dt : meters) : meters;
      }
      const gate=this.scene.turnAt-this.routeOffset;
      if (this.scene.turnAt && old<gate+5) {
        // Brake on approach to the hairpin, including when riding with group pace.
        const limit=Math.sqrt(9+6*Math.max(0,gate-old));
        this.speed=Math.min(this.speed,limit);
        this.distance=Math.min(this.distance,old+limit*dt);
      }
      this.advanceCar(dt,this.distance-old);
      if (!assisted || this.obstructed) this.soloSpeed=this.speed;
      if (this.world.track) this.distance = Math.min(this.scene.length-this.routeOffset,this.distance);
      this.turns += dt * rpm / 60;
      this.peak = Math.max(this.peak, watts);
      this.peakSpeed = Math.max(this.peakSpeed, this.speed);
      this.joules += watts * dt;
      if (!this.world.roam) this.ascent += Math.max(0, y() - height);
      if (!this.world.track && !this.world.roam) this.crossings(old, dt);
      this.time += dt;
      this.blockTime += dt;
      if (Math.abs(this.time - Math.round(this.time)) < 1e-8) {
        this.time = Math.round(this.time);
        this.roamTrace?.push(this.scene.route.slice(0,3));
        this.points.push([this.time, Math.round(watts), Math.round(rpm), this.sensor ? effort.bpm : null, this.distance.toFixed(2),
          (this.speed * 3.6).toFixed(2), this.grade.toFixed(2), this.target || this.replay || this.sensor ? null : this.gear, this.target]);
        if (this.heartGoal) this.pulse.sample(effort?.bpm, this.heartGoal, this.ftp, watts > 0 && rpm >= 55);
        if (block && !this.plan.test && this.time-this.lastDrinkBreak >= 720 &&
            this.target && this.target <= this.ftp*.75 && this.blockTime >= 15 && block.seconds-this.blockTime >= 30) {
          // Keep the reminder clear of both interval transitions and pacing check-ins.
          const offset = (Math.round(this.blockTime)+90-40)%90;
          if (offset >= 14 && offset <= 76) this.lastDrinkBreak = this.time;
        }
      }
      if (block && this.blockTime + 1e-8 >= block.seconds) {
        this.index++;
        this.blockTime = 0;
        // Keep the plan for history and the same recording for the entire ride.
        if (!this.block && !this.plan.test && !this.skipped) {
          this.workoutStats = {time:this.time, distance:this.distance, average:this.average, peak:this.peak};
          if (this.sensor) this.gear = 1;
        }
      }
      seconds -= dt;
    }
  }
  crossings(old, dt) {
    const { length, sprintStart, sprintEnd } = this.world;
    const base = Math.floor((old+this.routeOffset) / length) * length - this.routeOffset;
    const crossed = gate => old < base + gate && this.distance >= base + gate;
    const at = gate => this.time + dt * (base + gate - old) / (this.distance - old);
    if (crossed(sprintStart)) {
      this.sprint = at(sprintStart);
      if (this.world.id === "glenmore") this.lastSprint = null;
    }
    if (crossed(sprintEnd) && this.sprint !== null) {
      this.lastSprint = at(sprintEnd) - this.sprint;
      this.best = Math.min(this.best ?? Infinity, this.lastSprint);
      this.sprint = null;
    }
    if (crossed(length)) {
      if (!this.routeOffset || this.lapStart>0) this.laps.push(at(length) - this.lapStart);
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

// Same units, freshness window and precipitation curve as RideWeather.swift.
export function conditions(sample,now) {
  const {time,temperature_2m:temp,surface_pressure:pressure,precipitation,wind_speed_10m:wind,
    wind_direction_10m:from,weather_code:code,is_day:day,cloud_cover:clouds,interval=900}=sample;
  for (const [value,min,max] of [[now-time,-900,3600],[interval,1,3600],[temp,-95,65],[pressure,250,1100],
    [precipitation,0,500],[wind,0,80],[from,0,360],[code,0,99],[day,0,1],[clouds,0,100]]) {
    if (!Number.isFinite(value) || value<min || value>max) throw Error();
  }
  const snow=(code>=71 && code<=77) || code===85 || code===86;
  const rain=[51,53,55,56,57,61,63,65,66,67,80,81,82].includes(code);
  const intensity=Math.max(precipitation || snow || rain ? .08 : 0,Math.min(1,Math.sqrt(precipitation*300/interval)));
  const wet=snow ? .003 : intensity ? .00055+.00155*intensity : 0;
  const density=clamp(pressure*100/(287.05*(temp+273.15)),.55,1.55);
  const compass=["N","NE","E","SE","S","SW","W","NW"][Math.round(from/45)%8];
  return {time,snow,intensity,east:-wind*Math.sin(from*Math.PI/180),south:wind*Math.cos(from*Math.PI/180),sky:!day?"night":intensity || clouds>70?"cloudy":"clear",
    text:Math.round(temp)+" °C · "+compass+" "+Math.round(wind*3.6)+" km/h"+(snow?" · Snow":intensity?" · Rain":"")+" · Open-Meteo",
    air(heading) {
      const angle=from*Math.PI/180-heading;
      return {head:wind*Math.cos(angle),cross:wind*Math.sin(angle),density,wet};
    }
  };
}

export async function refreshWeather(ride) {
  if (!ride.options.weather || !ride.scene.coordinates || ride.pendingWeather) return;
  const now=Date.now()/1000,age=now-(ride.weatherAt || 0),moved=Math.abs(ride.distance-(ride.weatherDistance || 0));
  if (ride.weather && (now-ride.weather.time>3600 || moved>15000)) {
    ride.weather=null;
    ride.conditions="Weather unavailable · Calm";
  }
  if (age<(ride.weatherFailed?120:moved>=5000?60:900)) return;
  ride.weatherAt=now;
  ride.pendingWeather=true;
  const {route,coordinates}=ride.scene;
  const i=ride.world.roam ? 0 : 7*Math.floor(ride.position);
  const {latitude,longitude}=coordinates(route[i],route[i+2]);
  const params=new URLSearchParams({latitude:latitude.toFixed(2),longitude:longitude.toFixed(2),
    current:"temperature_2m,precipitation,weather_code,cloud_cover,surface_pressure,wind_speed_10m,wind_direction_10m,is_day",
    wind_speed_unit:"ms",timeformat:"unixtime"});
  ride.conditions="Updating weather…";
  try {
    const res=await fetch("https://api.open-meteo.com/v1/forecast?"+params,
      {credentials:"omit",referrerPolicy:"no-referrer",redirect:"error",cache:"no-store",signal:AbortSignal.timeout(12000)});
    if (!res.ok) throw Error();
    const text=await res.text();
    if (text.length>65536) throw Error();
    ride.weather=conditions(JSON.parse(text).current,now);
    ride.weatherDistance=ride.distance;
    ride.conditions=ride.weather.text;
    ride.weatherFailed=false;
  } catch {
    ride.weatherFailed=true;
    ride.conditions=ride.weather ? ride.weather.text+" · Last update" : "Weather unavailable · Calm";
  } finally {ride.pendingWeather=false;}
}

// Use local ISO weeks. A local calendar day expressed as a UTC day number
// keeps the difference between adjacent Mondays at seven across DST.
function periodKeys(date) {
  const d=new Date(date);
  const day=Date.UTC(d.getFullYear(),d.getMonth(),d.getDate())/86400000;
  return {day,week:day-(d.getDay()+6)%7,month:12*d.getFullYear()+d.getMonth()};
}
// Use local day numbers so changes of utc offset do not shift session dates.
export function winterWeek(date) {
  const d = new Date(date), year = d.getFullYear();
  if (d.getMonth() > 3 || (d.getMonth() === 3 && d.getDate() > 1)) return null;
  const offset = periodKeys(d).day - Date.UTC(year, 0, 1) / 86400000;
  return Math.min(12, Math.floor(offset / 7));
}
export function winterDate(year, slot) {
  return slot === 51 ? new Date(year, 3, 1) :
    new Date(year, 0, 1 + 7 * Math.floor(slot / 4) + 2 * (slot % 4));
}

export function winterWeeks(completed) {
  const slots = new Set(completed);
  let weeks = 0;
  for (let first = 0; first < 52; first += 4) {
    if ([0,1,2,3].every(n => slots.has(first + n))) weeks++;
  }
  return weeks;
}

export function awardsFor(catalog,c,now=Date.now()) {
  const {week,month}=periodKeys(now);
  const w=c.week?.key===week ? c.week : {},m=c.month?.key===month ? c.month : {};
  const scores={
    "winter.madness":Math.max(0, ...Object.values(c.winter || {}).map(winterWeeks)),
    rides:c.count,km:c.distance/1000,climb:c.ascent,hours:c.seconds/3600,weeks:c.streak,
    "workout.custom":c.custom,"workout.10":c.workouts,test:c.tests,variety:[c.free,c.tests,c.workouts].filter(Boolean).length,
    "week.time":w.seconds/60,"week.coast":w.distance/1000,"week.days":w.days?.length,
    "month.time":m.seconds/3600,"month.climb":m.ascent,"month.custom":m.custom
  };
  return catalog.map(item=>{
    const value=scores[item.id] || scores[item.id.split(".")[0]] || 0;
    const target=item.id==="week.time" && c.weeklyMinutes || item.target;
    return {...item,value,target,earned:value>=target};
  });
}
export function featuredWorkouts(matches, counts = {}) {
  const rides = p => counts[p.libraryID] || 0;
  return [...matches].sort(({p:a}, {p:b}) =>
    rides(b) - rides(a) || a.featuredOrder - b.featuredOrder).slice(0, 3);
}

export function recordCareer(c,ride,catalog) {
  if (!ride.sensor || !(ride.time>=1) || !(ride.distance>0 || ride.average>0 || ride.joules>0)) return null;
  const {day,week,month}=periodKeys(ride.started);
  const previous=awardsFor(catalog,c,ride.started);
  const seconds=Math.floor(ride.time),{distance,ascent}=ride;
  const workout=!!ride.plan && !ride.plan.test && !ride.block && !ride.skipped;
  const custom=workout && ride.options.custom;
  if (c.week?.key!==week) {
    const streak=c.week?.key===week-7 ? c.week.streak+1 : 1;
    c.streak=Math.max(streak,c.streak||0);
    c.week={key:week,streak,days:[]};
  }
  if (c.month?.key!==month) c.month={key:month};
  if (!c.week.days.includes(day)) c.week.days.push(day);
  if (ride.options.weeklyMinutes) c.weeklyMinutes=ride.options.weeklyMinutes;
  for (const volume of [c,c.week,c.month]) {
    for (const [key,n] of Object.entries({seconds,distance,ascent,count:1,custom:Number(!!custom)})) {
      volume[key]=(volume[key]||0)+n;
    }
  }
  if (workout) c.workouts=(c.workouts||0)+1;
  if (workout && !custom && ride.plan.libraryID) {
    const counts = c.workoutCompletions ??= {};
    const id = ride.plan.libraryID;
    counts[id] = (counts[id] || 0) + 1;
  }
  const slot = ride.plan?.winterSlot;
  if (workout && !custom && (ride.workoutStats?.time ?? seconds) === 2700 && Number.isInteger(slot) && slot >= 0 && slot < 52 &&
      winterWeek(ride.started) === Math.floor(slot / 4)) {
    const year = new Date(ride.started).getFullYear();
    const winter = c.winter ??= {};
    const completed = winter[year] ??= [];
    if (!completed.includes(slot)) completed.push(slot);
  }
  if (!ride.plan) c.free=true;
  if (ride.plan?.test && ride.assessment.estimate(ride.ramp)) c.tests=(c.tests||0)+1;
  c.longest=Math.max(distance,c.longest||0);
  c.mostClimb=Math.max(ascent,c.mostClimb||0);
  c.peak=Math.max(ride.peak,c.peak||0);
  c.duration=Math.max(seconds,c.duration||0);
  const awards=awardsFor(catalog,c,ride.started).filter((a,i)=>a.earned && !previous[i].earned);
  const traffic=5*Math.min(Math.floor(seconds/120),ride.reports || 0);
  const xp=traffic+Math.floor(seconds/30)+Math.floor(distance/500)+Math.floor(ascent/20)+awards.reduce((sum,a)=>sum+a.xp,0);
  c.xp=(c.xp||0)+xp;
  return {xp,awards};
}

// Use ride time so pauses do not create gaps or discard recovered points.
export function rideTrends(points,ftp) {
  const end=points.at(-1)?.[0]||0,span=end<=30?30:end<=60?60:180;
  const samples=points.slice(-span).filter(p=>p[0]>end-span);
  const mean=a=>a.length ? Math.round(a.reduce((s,n)=>s+n,0)/a.length) : null;
  const power=samples.map(p=>p[1]),heart=samples.map(p=>p[3]).filter(n=>n>0);
  const ceiling=50*Math.ceil(Math.max(Math.floor(1.5*ftp),...power)/50);
  const maxHeart=Math.max(200,...heart);
  return {end,span,watts:mean(power),bpm:mean(heart),threshold:ftp/ceiling,
    bars:samples.map(([time,w,,hr])=>({
      right:1-(end-time)/span,height:w/ceiling,pulse:hr>0?hr/maxHeart:null,
      zone:[.55,.75,.9,1.05,1.2,1.5,Infinity].findIndex(x=>w/ftp<x)
    }))};
}
