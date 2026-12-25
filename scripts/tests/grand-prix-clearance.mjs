// Check the actual triangles shared by Metal and WebGL, including across
// section boundaries. A correct height profile alone cannot catch a hillside
// or a roof that was drawn through the lower road of a crossover.
import { readFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import { readScene, circuitLift } from "../../Platforms/web/scene.js";

function blocked({vertices, route, length, world}, across=0) {
  if (across) {
    route = route.slice();
    for (let d=0; d<length; d++) {
      const row = 7*d, dx = route[row+3], dz = route[row+5];
      const scale = across / Math.hypot(dx,dz);
      route[row] -= scale*dz;
      route[row+1] += circuitLift(world.circuit,d,across,length);
      route[row+2] += scale*dx;
    }
  }
  const pos = new Float32Array(vertices.buffer, vertices.byteOffset, vertices.byteLength/4);
  const colors = new Uint32Array(vertices.buffer, vertices.byteOffset, vertices.byteLength/4);
  const cells = new Map();
  const key = (x,z) => x*65536+z;
  for (let d=0; d<length; d++) {
    const k = key(Math.floor(route[7*d]/8),Math.floor(route[7*d+2]/8));
    if (!cells.has(k)) cells.set(k,[]);
    cells.get(k).push(d);
  }
  for (let i=5*world.circuit.ranges[0]; i<pos.length; i+=15) {
    const ax=pos[i], az=pos[i+2], bx=pos[i+5], bz=pos[i+7], cx=pos[i+10], cz=pos[i+12];
    const ux=bx-ax, uz=bz-az, vx=cx-ax, vz=cz-az;
    const det = ux*vz-uz*vx;
    if (Math.abs(det)<1e-6) continue;
    const x0 = Math.floor(Math.min(ax,bx,cx)/8), x1 = Math.floor(Math.max(ax,bx,cx)/8);
    const z0 = Math.floor(Math.min(az,bz,cz)/8), z1 = Math.floor(Math.max(az,bz,cz)/8);
    for (let x=x0; x<=x1; x++) for (let z=z0; z<=z1; z++) {
      const row = cells.get(key(x,z));
      if (!row) continue;
      for (const d of row) {
        const px=route[7*d]-ax, pz=route[7*d+2]-az;
        const u=(px*vz-pz*vx)/det, v=(pz*ux-px*uz)/det;
        if (u<0 || v<0 || u+v>1) continue;
        const h = (1-u-v)*pos[i+1]+u*pos[i+6]+v*pos[i+11]-route[7*d+1];
        if (h>0.09 && h<3.1) {
          return world.id+" at "+d+" m, "+h.toFixed(2)+" m overhead, material #"+colors[i+3].toString(16);
        }
      }
    }
  }
}

const asset = name => readFileSync("dist/ride-lab/web/"+name);
const {worlds} = JSON.parse(asset("rides.json"));
let laps = 0, meters = 0;
const errors = [];
for (const [index,world] of worlds.entries()) {
  if (!world.circuit) continue;
  const bytes = gunzipSync(asset("world-"+index+".gz"));
  const scene = readScene(bytes.buffer.slice(bytes.byteOffset,bytes.byteOffset+bytes.byteLength),world);
  const lanes = world.id === "gpnordschleife" ? [0,-1.5,1.5,-2.75,2.75] : [0];
  for (const lane of lanes) {
    const hit = blocked(scene,lane);
    if (hit) errors.push(hit+" at lateral offset "+lane+" m");
  }
  laps++;
  meters += scene.length;
}
if (laps!==161 || errors.length) throw Error(errors.join("\n") || "Incomplete Grand Prix catalogue");
console.log("Clearance checked at "+meters+" one-metre stations on "+laps+" Grand Prix layouts, including four extra lines on the full Nordschleife.");
