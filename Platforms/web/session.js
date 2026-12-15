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
export function roadStep(v, watts, grade, dt, mass) {
  const slope = grade / 100;
  const normal = mass * 9.80665 / Math.hypot(1, slope);
  const base = normal * (slope + .004) + .091;
  if (!dt || (!v && !watts && base >= 0)) return [v, 0];
  const inertia = mass + 1.8;
  const k = dt / (2 * inertia);
  const load = u => base + u * (.0087 + .196 * u);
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
  constructor(scene, physics, { plan = null, ftp = 220, weight = 75, replay = false, sensor = false } = {}) {
    this.scene = scene;
    this.physics = physics;
    this.world = scene.world;
    this.plan = plan;
    this.ftp = ftp;
    this.weight = weight;
    this.replay = replay;
    this.sensor = sensor;
    if (sensor) this.id = crypto.randomUUID();
    this.speed = 8;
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
  get done() { return this.ended || (this.replay ? this.distance >= this.scene.length : !!this.plan && !this.block); }
  get position() { return this.replay && this.done ? this.scene.length : this.distance % this.scene.length; }
  get grade() { return sample(this.scene.route, 7, this.position, 6); }
  get average() { return this.time ? Math.round(this.joules / this.time) : 0; }
  shift(direction) {
    if (this.replay || this.done || (this.sensor && !this.plan)) return;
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
      if (this.replay) {
        const t = Math.min((this.time + dt) * 10, this.scene.samples - 1);
        this.distance = Math.min(this.scene.length, sample(this.scene.trace, 4, t, 0));
        this.speed = sample(this.scene.trace, 4, t, 1);
      } else if (this.physics && this.weight === 75) {
        this.speed = this.physics.speed(this.speed, watts, this.grade, dt);
        this.distance += this.physics.meters();
      } else {
        const [speed, meters] = roadStep(this.speed, watts, this.grade, dt, this.weight + 9);
        this.speed = speed;
        this.distance += meters;
      }
      this.turns += dt * rpm / 60;
      this.peak = Math.max(this.peak, watts);
      this.joules += watts * dt;
      this.ascent += Math.max(0, y() - height);
      this.crossings(old, dt);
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
