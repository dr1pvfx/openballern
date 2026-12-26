import { districtTile, vehicleMesh, scooterMesh } from "./routes.js";

// Binary contract with Platforms/Export.swift. Keep geometry on the GPU and
// send just the road frame and one skeletal pose per draw.
function header(bytes, magic) {
  const view = new DataView(bytes);
  if (bytes.byteLength < 16 || view.getUint32(0) !== magic) throw Error("Unexpected asset format");
  const count = view.getUint32(4, true);
  let offset = 16;
  return {
    size: view.getUint32(8,true),
    view,
    floats(n) {
      const data = new Float32Array(bytes, offset, n);
      offset += 4*n;
      return data;
    },
    mesh() {
      if (!count || count % 3 || offset + 20*count !== bytes.byteLength) throw Error("Invalid mesh");
      return new Uint8Array(bytes, offset);
    }
  };
}

export function readScene(bytes, world) {
  const file = header(bytes, 0x4f423033); // OB03
  const length = file.size;
  const samples = file.view.getUint32(12, true);
  if (length !== world.length || !length || (!world.circuit && length % 100) || samples < 2) throw Error("Invalid ride scene");
  const scene = { world, length, samples, route: file.floats(7*(length+1)), trace: file.floats(samples*4), vertices: file.mesh() };
  if (world.circuit) {
    const {ranges} = world.circuit;
    if (!Array.isArray(ranges) || ranges.length !== Math.ceil(length/100)+1 ||
        ranges.at(-1)*20 !== scene.vertices.length ||
        ranges.some((v,i)=>!Number.isInteger(v) || v%3 || v <= (ranges[i-1] ?? 0)))
      throw Error("Invalid circuit sections");
  }
  return scene;
}

export function readBike(bytes) {
  const file = header(bytes, 0x4f424b31); // OBK1
  const phases = file.size;
  const radius = file.view.getFloat32(12, true);
  if (!phases || !(radius > 0 && radius < 1)) throw Error("Invalid bike");
  return { phases, radius, poses: file.floats(phases*32*16), vertices: file.mesh() };
}

function desktopCandidate(device) {
  const platform = device.userAgentData?.platform || device.platform;
  return /^(Win|Mac)/.test(platform) && !(/^Mac/.test(platform) && device.maxTouchPoints > 1)
    && (device.hardwareConcurrency ?? 6) >= 6 && (device.deviceMemory ?? 8) >= 8;
}

// Dual-GPU laptops can otherwise expose only the integrated adapter. This
// is a context creation hint. The driver still chooses the actual device.
export function ridePowerPreference(saved, device = navigator) {
  return saved === "uhd" || (saved !== "standard" && desktopCandidate(device)) ? "high-performance" : "default";
}

// Keep device information in the browser. Unknown adapters, software WebGL
// and iPads using the desktop user agent stay on Standard unless requested.
export function automaticUHD(gl, device = navigator) {
  if (!desktopCandidate(device)) return false;
  const info = gl.getExtension("WEBGL_debug_renderer_info");
  if (!info) return false;
  const gpu = gl.getParameter(info.UNMASKED_RENDERER_WEBGL);
  if (/software|swiftshader|llvmpipe|basic render/i.test(gpu) || gl.getParameter(gl.MAX_TEXTURE_SIZE) < 8192) return false;
  // Match families too. Some browsers omit model numbers even when the
  // adapter is identifiable. Avoid inferring a discrete GPU from CPU alone.
  return /Apple (?:M\d|GPU)|\bRTX\b|GeForce GTX 1[06]|Radeon(?:\(TM\))? (?:RX|Pro)|Intel.*\bArc\b/i.test(gpu);
}

// Drop back only after a sustained slow window, not a single allocation
// hitch. Pauses and buffering restart the measurement. Retry on explicit
// selection or a fresh launch, never on every frame or every ride.
export function rideQuality(recommended, saved) {
  let mode, fallback, frames, elapsed;
  function select(value) {
    mode = value === "standard" || value === "uhd" ? value : "auto";
    fallback = false;
    frames = elapsed = 0;
  }
  select(saved);
  return {
    select,
    get mode() { return mode; },
    get uhd() { return !fallback && (mode === "uhd" || (mode === "auto" && recommended)); },
    get fallback() { return fallback; },
    downgrade() { fallback = true; },
    slow(dt) {
      if (mode !== "auto" || fallback || !recommended) return false;
      if (dt <= 0) { frames = elapsed = 0; return false; }
      frames++;
      elapsed += Math.min(.5,dt);
      if (elapsed < 3) return false;
      const slow = frames / elapsed < 26;
      frames = elapsed = 0;
      return slow;
    }
  };
}

export function rideResolution(width, height, density, uhd) {
  // Supersample low-DPI windows. Limit both the longest side and total
  // pixels so ultra-wide and portrait layouts retain their aspect ratio.
  const scale = uhd
    ? Math.min(Math.max(2,density),3840/Math.max(width,height),Math.sqrt(3840*2160/(width*height)))
    : Math.min(density, 2, 1920 / width, 1200 / height);
  return [Math.max(1, Math.round(width * scale)), Math.max(1, Math.round(height * scale))];
}

const shadowSize = 3072;

// The native mesh reserves 0 for the road, 1–3 for the horizon and 4–35
// for the rider. The camera and lighting below are a small GLSL port.
const vertex = `#version 300 es
layout(location=0) in vec3 position;
layout(location=1) in vec4 tint;
uniform vec3 jersey, stock, enamel, peerPaint;
uniform vec4 palette[48];
layout(location=2) in vec4 normal;
uniform mat4 bones[32];
uniform mat3 road, camera, riderFrame;
uniform vec3 riderPosition;
uniform bool peer;
uniform vec4 storm;
uniform vec3 origin, eye, offset;
uniform vec2 lens, wheel;
out vec3 local, lightingNormal, color;
out vec3 torso;
flat out int joint;
#ifdef UHD
out vec3 lightSpace;
// A 48 m window around the rider, snapped to world-space texels. The
// shadow doesn't crawl across static objects as the road turns or tilts.
vec3 projectSun(vec3 world) {
  vec3 sun = normalize(vec3(-.69,1.,-.53));
  vec3 right = normalize(cross(vec3(0.,1.,0.),sun));
  mat3 basis = mat3(right,cross(sun,right),-sun);
  vec3 p = world*basis;
  const float stepSize = 48./${shadowSize}.;
  vec2 center = (origin*basis).xy;
  p.xy += center-round(center/stepSize)*stepSize;
  return p/vec3(24.,24.,80.);
}
#endif
void main() {
  // Camera-relative volume of falling rain and snow. Offset the field
  // with world movement and wind so drops never follow a camera turn.
  if (storm.w!=0.) {
    float seed=float(gl_VertexID/2);
    vec3 hash=fract(sin(seed*vec3(19.31,7.53,43.72))*3751.84);
    vec3 velocity=vec3(storm.x,storm.w,storm.z);
    vec3 box=vec3(30.,14.,30.);
    vec3 p=mod(hash*box + velocity*storm.y - origin,box)-box*.5;
    p.y+=2.;
    p+=velocity*float(gl_VertexID%2)*.012;
    vec3 v=camera*(transpose(road)*p-eye);
    gl_Position=vec4(v.xy*lens,-v.z-.1,-v.z);
    joint=-2; local=p; lightingNormal=vec3(0.,1.,0.); color=vec3(.85,.92,1.);
    torso=vec3(0.);
    return;
  }
  joint = int(normal.w);
  vec3 p = position;
  int street = int(round(tint.a*255.));
  torso = position;
  vec3 n = normal.xyz;
  color = tint.bgr;
  if (joint >= 4) {
    if (street == 1) color = jersey;
    else if (peer && street>=160 && street<207 && palette[street-160].a>.5) color=palette[street-160].rgb;
    else if (peer && palette[47].a>.5 && distance(color,peerPaint)<.001) color=palette[47].rgb;
    else if (!peer && distance(color,stock)<.001) color = enamel;
    if (joint == 6 || joint == 7) {
      mat2 roll = mat2(wheel.x, wheel.y, -wheel.y, wheel.x);
      p.yz = roll * p.yz;
      n.yz = roll * n.yz;
    }
    mat4 bone = bones[joint - 4];
    local = (bone * vec4(p,1.)).xyz;
    if (peer) {
      local = transpose(road) * (riderFrame * local + riderPosition - origin);
      color = mix(color, vec3(.12,.77,.88), .38);
    }
    n = (peer ? riderFrame : road) * mat3(bone) * n;
  } else {
    if (peer) {
      p = riderFrame * p + riderPosition;
      n = riderFrame * n;
    } else if (joint > 0) p.xz += origin.xz;
    local = transpose(road) * (p + offset - origin);
  }
#ifdef UHD
  lightSpace = projectSun(road*local);
#endif
#ifdef DEPTH
  gl_Position = vec4(lightSpace,1.);
#else
  lightingNormal = normalize(n);
  vec3 v = camera * (local - eye);
  // Infinite far plane, near 5 cm. OpenGL clip depth spans -w to +w.
  gl_Position = vec4(v.xy * lens, -v.z - .1, -v.z);
#endif
}`;

const fragment = `#version 300 es
precision highp float;
in vec3 local, lightingNormal, color;
in vec3 torso;
uniform bool printed;
uniform sampler2D decal;
flat in int joint;
uniform vec3 eye;
uniform bool night;
uniform float fogEnd;
out vec4 pixel;
#ifdef UHD
in vec3 lightSpace;
uniform mat3 road;
uniform vec3 origin;
uniform highp sampler2DShadow shadowMap;
uniform float cloud, seconds;

// Nine hardware-filtered depth comparisons soften silhouettes. Fade the
// edges into unshadowed distance lighting before leaving the map.
float visibility() {
  vec3 edge = abs(lightSpace);
  float fade = smoothstep(.74,1.,max(max(edge.x,edge.y),edge.z));
  if (fade >= 1.) return 1.;
  vec3 uv = lightSpace*.5+.5;
  float light = 0.;
  for (int y=-1;y<=1;y++) for (int x=-1;x<=1;x++) {
    light += texture(shadowMap,uv+vec3(vec2(x,y)/${shadowSize}.,-.00002));
  }
  return mix(light/9.,1.,fade);
}

vec3 illuminate(vec3 albedo, vec3 sun) {
  vec3 n = normalize(lightingNormal);
  float incidence = max(0.,dot(n,sun));
  float sunlit = incidence > 0. ? visibility() : 0.;
  // Cool skylight, warm reflected ground light and a directional key.
  vec3 sky = night ? vec3(.57,.61,.8) : vec3(.68,.76,.87);
  vec3 key = night ? vec3(.4,.42,.49) : vec3(.55,.41,.26);
  vec3 fill = mix(vec3(.48,.44,.43),sky,.5+.5*n.y);
  float direct = sunlit*(1.-.7*cloud);
  vec3 lit = albedo*(fill+direct*key*incidence+cloud*.09);
  if (joint >= 4) {
    vec3 view = normalize(road*(eye-local));
    bool enamel = joint == 4 || joint == 8 || joint >= 27;
    float rim = pow(1.-min(abs(dot(n,view)),1.),3.);
    float gloss = pow(max(dot(n,normalize(sun+view)),0.),enamel ? 56. : 17.);
    lit += sky*.12*rim + key*(enamel ? .64 : .14)*gloss*direct;
  }
  return lit;
}

vec3 water(vec3 base, vec3 sun) {
  // World-anchored ripples, fading before their crests become subpixel.
  vec3 delta = road*(local-eye);
  vec2 p = (road*local + origin).xz * vec2(.23,2.4);
  float phase = p.y + sin(p.x + seconds*.3) + seconds;
  float ripples = sin(phase) + sin(p.y*.63-p.x*.7-seconds*.52);
  float foam = smoothstep(1.61,1.98,ripples)*(1.-smoothstep(.3,2.,fwidth(phase)));
  float reflection = pow(max(0.,dot(normalize(delta.xz),normalize(sun.xz))),18.);
  vec3 ocean = base * (night ? vec3(.36,.43,.65) : vec3(1.));
  return ocean + vec3(1.,.91,.73)*(.13*reflection+foam*.36)*(1.-.7*cloud);
}
#endif
void main() {
  if (joint==-2) {
    pixel=vec4(color,.45);
    return;
  }
  vec3 sun = normalize(vec3(-.69,1.,-.53));
  float d = length(local - eye);
  float light = dot(lightingNormal, sun);
  vec3 haze = night ? vec3(.18,.16,.35) : vec3(.82,.92,1.);
  vec3 c = color;
  if (printed && joint==5) {
    vec2 uv=vec2(torso.x,.39-torso.y)/.26+.5;
    if (all(greaterThanEqual(uv,vec2(0.))) && all(lessThanEqual(uv,vec2(1.)))) {
      uv.x=torso.z>0. ? uv.x*.5 : 1.-uv.x*.5;
      vec4 ink=texture(decal,uv);
      c=mix(c,ink.rgb,ink.a);
    }
  }
  if (joint == 3) {
    c = mix(vec3(.05,.78,.79), vec3(.02,.49,.79), smoothstep(120.,590.,d));
#ifdef UHD
    c = water(c,sun);
#endif
    c = mix(c, haze, smoothstep(230.,1400.,d));
  } else if (joint == 2) {
    c = mix(vec3(.79,.89,.97), vec3(1.,1.,.96), smoothstep(-.74,.24,light));
#ifdef UHD
    c = mix(c,haze,night ? .8 : .4*cloud);
#endif
  } else if (joint == 1) {
    c = mix(c * (.8 + .24 * light), haze, clamp(.36 + d * .00014 - local.y * .0007, 0., 1.));
  } else {
#ifdef UHD
    c = illuminate(c,sun);
#else
    c *= light > .61 ? vec3(1.06,1.04,.99) : light > .12 ? vec3(.98,.96,.93)
       : light > -.42 ? vec3(.82,.86,.91) : vec3(.63,.70,.78);
#endif
    if (joint == 0) {
      // Soft contact shadow on the road directly below the wheels.
      vec2 s = local.xz * vec2(3.2,1.3);
      c *= 1. - .43 * exp(-dot(s,s));
      c = mix(c, haze, smoothstep(55.,fogEnd,d));
    }
#ifndef UHD
    else {
      c += .10 * smoothstep(.83,1.,light);
    }
#endif
  }
  pixel = vec4(c,1.);
}`;

function program(gl, mode) {
  const result = gl.createProgram();
  const flags = mode === "depth" ? "#define UHD\n#define DEPTH" : mode === "uhd" ? "#define UHD" : "";
  const pixel = mode === "depth" ? "#version 300 es\nvoid main() {}" : fragment;
  try {
    for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, pixel]]) {
      const shader = gl.createShader(type);
      try {
        gl.shaderSource(shader, source.replace("#version 300 es","#version 300 es\n"+flags));
        gl.compileShader(shader);
        if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(shader));
        gl.attachShader(result, shader);
      } finally {
        gl.deleteShader(shader);
      }
    }
    gl.linkProgram(result);
    if (!gl.getProgramParameter(result, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(result));
    const locations = {};
    for (const name of ["peerPaint","palette","storm","printed","decal","bones","road","origin","camera",
      "lens","eye","wheel","offset","peer","riderFrame","riderPosition","night","fogEnd","jersey","stock",
      "enamel","cloud","seconds","shadowMap"]) locations[name] = gl.getUniformLocation(result,name);
    return {shader:result, locations};
  } catch (error) {
    gl.deleteProgram(result);
    throw error;
  }
}

const unit = v => {
  const magnitude = Math.hypot(...v);
  return v.map(t => t / magnitude);
};
const cross = ([x,y,z], [a,b,c]) => [y*c-z*b, z*a-x*c, x*b-y*a];
const mix = (a,b,t) => a + (b-a)*t;
export function sample(data, stride, index, field) {
  const i = Math.floor(index);
  const offset = i * stride + field;
  if (index === i) return data[offset];
  return mix(data[offset], data[offset + stride], index - i);
}

// Match RideWorld.riderTurn in road metres. Average axes so a turn
// through north stays continuous, with the original grade and centreline.
export function riderTurn(scene,local) {
  const {route,length,world}=scene;
  const at=(d,i)=>sample(route,7,d,i);
  const forward=unit([at(local,3),at(local,4),at(local,5)]);
  const right=unit(cross(forward,[0,1,0]));
  if (world.roam) return {forward,right,bend:0};
  let x=2*right[0],z=2*right[2],dx=0,dz=0;
  for (let j=-3;j<=3;j++) {
    if (!j) continue;
    const d=local+j*1.5;
    const p=world.track ? Math.max(0,Math.min(length,d)) : (d+length)%length;
    const a=-at(p,5),b=at(p,3),norm=Math.hypot(a,b)||1;
    x+=a/norm;
    z+=b/norm;
    dx-=Math.sign(j)*a/norm;
    dz-=Math.sign(j)*b/norm;
  }
  const bias=Math.max(0,.1-x*right[0]-z*right[2]);
  const axis=unit([x+bias*right[0],0,z+bias*right[2]]);
  const h=Math.hypot(forward[0],forward[2]);
  return {right:axis,forward:[axis[2]*h,forward[1],-axis[0]*h],bend:(dx*axis[2]-dz*axis[0])/18};
}
const lean=(bend,speed)=>Math.max(-.23,Math.min(.23,bend*speed*speed/9.81));

const trackLean = (bend,speed) => Math.max(-.43,Math.min(.43,Math.atan(bend*speed*speed/9.81)));
export function trackBank(local) {
  const d = local % 200;
  const t = Math.max(0,Math.min(1,(Math.min(d,200-d)-24)/36));
  return (3 + 26*t*t*(3-2*t))*Math.PI/180;
}

// Match the native ride surface for passing riders, including the steeper
// inner edge of the two concrete bowls.
export function circuitLift(circuit, local, across, length) {
  const turn = circuit.banks.find(b=>local>b.start && local<b.end);
  const t = turn ? Math.min(1,(local-turn.start)/turn.ramp,(turn.end-local)/turn.ramp) : 0;
  const blend = t*t*(3-2*t);
  if (!circuit.crossfall) return turn ? across*turn.slope*blend : 0;
  const samples = circuit.crossfall;
  const f = Math.max(0, Math.min(1,local/length))*(samples.length-1);
  const i = Math.min(Math.floor(f),samples.length-2);
  const slope = samples[i]+(samples[i+1]-samples[i])*(f-i);
  const outer = slope+(.138-slope)*blend;
  const inner = Math.min(0,Math.max(-4.25,across)+1.5);
  return across*outer+(turn ? inner*(turn.slope-outer)*blend : 0);
}

export const cameras = [
  { title: "Chase", eye: [0, 1.94, 4.65], look: [0, -1.08, -4.65], tangent: .45 },
  { title: "Wide", eye: [-2.15, 3.2, 7.6], look: [2.15, -1.9, -8.6], tangent: .51 },
  { title: "First person", eye: [0, 1.65, -.55], look: [0, -.13, -1], tangent: .57 },
  { title: "Drive side", eye: [2.15, 1.03, .28], look: [-2.15, -.09, -.4], tangent: .62 }
];

// Keep the binary files compressed even inside the offline launchers.
export async function load(path) {
  const res = await fetch(path);
  if (!res.ok) throw Error(`${path} returned ${res.status}`);
  if (!path.endsWith(".gz")) return res.arrayBuffer();
  const stream = res.body.pipeThrough(new DecompressionStream("gzip"));
  return new Response(stream).arrayBuffer();
}

export function renderer(gl, scene, model, jersey = 0xff5322, stock, enamel, print, bikes=[]) {
  const { vertices, route } = scene;
  const peerBikes=new Map(),plain=new Float32Array(48*4);
  let disposed=false;
  const standard = program(gl,"standard");
  let locations, depth, lit, target, shadowMap;
  function use(pass) {
    gl.useProgram(pass.shader);
    locations = pass.locations;
  }
  function mesh() {
    const vao = gl.createVertexArray();
    const buffer = gl.createBuffer();
    gl.bindVertexArray(vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 20, 0);
    gl.vertexAttribPointer(1, 4, gl.UNSIGNED_BYTE, true, 20, 12);
    gl.vertexAttribPointer(2, 4, gl.BYTE, false, 20, 16);
    for (let i = 0; i < 3; i++) gl.enableVertexAttribArray(i);
    return { vao, buffer };
  }
  // Keep the resident bike as a fallback while up to four distinct
  // neighboring models load. Only known catalog IDs can select assets.
  function nearbyModels(riders) {
    const ids=new Set();
    for (const r of riders) {
      if (r.bike && bikes.some(b=>b.id===r.bike)) ids.add(r.bike);
      if (ids.size===4) break;
    }
    for (const [id,slot] of peerBikes) if (!ids.has(id)) {
      if (slot.vao) {gl.deleteVertexArray(slot.vao);gl.deleteBuffer(slot.buffer);}
      peerBikes.delete(id);
    }
    for (const id of ids) {
      if (peerBikes.has(id)) continue;
      const index=bikes.findIndex(b=>b.id===id);
      const slot={paint:parseInt(bikes[index].paint.slice(1),16)};
      peerBikes.set(id,slot);
      load("bike-"+String(index).padStart(2,"0")+".gz").then(readBike).then(peer=>{
        if (disposed || gl.isContextLost() || peerBikes.get(id)!==slot) return;
        Object.assign(slot,mesh());
        gl.bufferData(gl.ARRAY_BUFFER,peer.vertices,gl.STATIC_DRAW);
        slot.model=peer;
      }).catch(()=>{}); // Optional mesh. Keep drawing the rider.
    }
  }
  let decal;
  if (print) {
    decal=gl.createTexture();
    gl.activeTexture(gl.TEXTURE1);
    gl.bindTexture(gl.TEXTURE_2D,decal);
    gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,print);
    gl.generateMipmap(gl.TEXTURE_2D);
    gl.activeTexture(gl.TEXTURE0);
  }
  const horizon = vertices.length / 20;
  const count = horizon + model.vertices.length / 20;
  const car = vehicleMesh(),damaged=vehicleMesh(true),scooter=scooterMesh();
  function paint(rgb) {
    gl.uniform3f(locations.jersey, (rgb >> 16 & 255)/255, (rgb >> 8 & 255)/255, (rgb & 255)/255);
  }
  function colorAt(name,rgb) {
    if (rgb==null) gl.uniform3f(locations[name],-1,-1,-1);
    else gl.uniform3f(locations[name],(rgb>>16&255)/255,(rgb>>8&255)/255,(rgb&255)/255);
  }
  const night = !!scene.world.circuit?.night || (scene.world.theme ?? scene.world.id) === "midnight";
  function setup(pass) {
    use(pass);
    paint(jersey);
    colorAt("stock",stock);
    colorAt("enamel",enamel??stock);
    gl.uniform1i(locations.decal,1);
    gl.uniform1i(locations.shadowMap,0);
    gl.uniform1f(locations.fogEnd,scene.world.id === "gpnordschleife" ? 445 : 220);
    gl.uniform1i(locations.night,night);
  }
  setup(standard);
  const rider = mesh();
  gl.bufferData(gl.ARRAY_BUFFER, count*20+car.length+damaged.length+scooter.length, gl.STATIC_DRAW);
  gl.bufferSubData(gl.ARRAY_BUFFER, 0, vertices);
  gl.bufferSubData(gl.ARRAY_BUFFER, vertices.length, model.vertices);
  gl.bufferSubData(gl.ARRAY_BUFFER,count*20,car);
  gl.bufferSubData(gl.ARRAY_BUFFER,count*20+car.length,damaged);
  gl.bufferSubData(gl.ARRAY_BUFFER,count*20+car.length+damaged.length,scooter);
  gl.enable(gl.DEPTH_TEST);
  if (gl.getError() !== gl.NO_ERROR) throw Error("WebGL scene upload failed");

  // A 100 m block behind the camera, the current block, two ahead and
  // one prefetch. Reuse the same five GPU buffers throughout the ride.
  const blocks = Math.ceil(scene.length / 100);
  const delta = [0,1,2].map(i => route[7 * scene.length + i] - route[i]);
  // Glenmore is one closed bowl. Its four sections stay in view across
  // the infield, with no translated copies or prefetch after the finish.
  const oval = scene.world.id === "glenmore";
  const circuit = scene.world.circuit;
  const pool = Array.from({length: circuit ? 0 : oval ? blocks : scene.cells ? 9 : 5}, mesh);
  let first,mapRevision;
  function prepare(distance) {
    if (circuit) return;
    if (scene.world.roam) {
      if (scene.cells) {
        for (const slot of pool) {
          if (slot.cell && !scene.cells.has(slot.key)) {
            slot.cell=null;
            slot.count=0;
            gl.bindBuffer(gl.ARRAY_BUFFER,slot.buffer);
            gl.bufferData(gl.ARRAY_BUFFER,0,gl.STATIC_DRAW);
          }
        }
        for (const [key,cell] of scene.cells) {
          if (pool.some(slot=>slot.cell===cell)) continue;
          const slot=pool.find(s=>!s.cell);
          gl.bindBuffer(gl.ARRAY_BUFFER,slot.buffer);
          gl.bufferData(gl.ARRAY_BUFFER,cell.terrain,gl.STATIC_DRAW);
          Object.assign(slot,{cell,key,count:cell.terrain.length/20});
        }
        return;
      }
      const x = Math.round(route[0]/80), z = Math.round(route[2]/80);
      if (first === x+","+z) return;
      first = x+","+z;
      const bytes = districtTile(x,z);
      gl.bindBuffer(gl.ARRAY_BUFFER,pool[0].buffer);
      gl.bufferData(gl.ARRAY_BUFFER,bytes,gl.STATIC_DRAW);
      pool[0].count = bytes.length/20;
      return;
    }
    const start = oval ? 0 : Math.floor(distance / 100) - 1;
    const revision=scene.scenery?.update(distance);
    const changed=revision!==mapRevision;
    if (first === start && !changed) return;
    mapRevision=revision;
    first = start;
    for (let i = 0; i < pool.length; i++) {
      const index = start + i;
      const slot = pool[(index + pool.length) % pool.length];
      if (slot.index === index && !changed) continue;
      slot.index = index;
      slot.count = 0;
      const local = (index + blocks) % blocks;
      function upload(bytes) {
        if (slot.index !== index || gl.isContextLost() || !gl.isBuffer(slot.buffer)) return;
        if (!bytes.byteLength || bytes.byteLength % 60) throw Error("Invalid road block");
        gl.bindBuffer(gl.ARRAY_BUFFER, slot.buffer);
        gl.bufferData(gl.ARRAY_BUFFER, bytes, gl.STATIC_DRAW);
        if (gl.getError() !== gl.NO_ERROR) throw Error("Road upload failed");
        slot.count = bytes.byteLength / 20;
      }
      slot.error = null;
      // GPX meshes are already available. Replacing the verge with a new
      // survey must not signal a loading pause or release trainer control.
      if (scene.block) upload(scene.block(index));
      else load(`road-${String(scene.world.first + local).padStart(3, "0")}.gz`).then(upload).catch(error => {
        if (slot.index === index) slot.error = error;
      });
    }
  }

  const bones = new Float32Array(32 * 16);
  let activeView;
  function releaseUHD() {
    if (depth) gl.deleteProgram(depth.shader);
    if (lit) gl.deleteProgram(lit.shader);
    if (target) gl.deleteFramebuffer(target);
    if (shadowMap) gl.deleteTexture(shadowMap);
    depth = lit = target = shadowMap = null;
  }
  // Compile and allocate only on demand. A driver may expose WebGL 2 yet
  // reject the depth attachment or the larger shaders. Retain the original
  // pass so even a mid-ride quality change needs no geometry re-upload.
  draw.setUHD = enabled => {
    if (disposed || gl.isContextLost()) return false;
    if (!!lit === enabled) return enabled;
    activeView = undefined;
    if (enabled) {
      try {
        const [width,height] = gl.getParameter(gl.MAX_VIEWPORT_DIMS);
        if (Math.min(width,height,gl.getParameter(gl.MAX_RENDERBUFFER_SIZE)) < 3840 ||
            gl.getParameter(gl.MAX_TEXTURE_SIZE) < shadowSize) throw Error("Insufficient WebGL limits");
        depth = program(gl,"depth");
        lit = program(gl,"uhd");
        setup(lit);
        target = gl.createFramebuffer();
        shadowMap = gl.createTexture();
        if (!target || !shadowMap) throw Error("No shadow storage");
        gl.activeTexture(gl.TEXTURE0);
        gl.bindTexture(gl.TEXTURE_2D,shadowMap);
        gl.texStorage2D(gl.TEXTURE_2D,1,gl.DEPTH_COMPONENT24,shadowSize,shadowSize);
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_COMPARE_MODE,gl.COMPARE_REF_TO_TEXTURE);
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_COMPARE_FUNC,gl.LEQUAL);
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MAG_FILTER,gl.LINEAR);
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_S,gl.CLAMP_TO_EDGE);
        gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_WRAP_T,gl.CLAMP_TO_EDGE);
        gl.bindFramebuffer(gl.FRAMEBUFFER,target);
        gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.DEPTH_ATTACHMENT,gl.TEXTURE_2D,shadowMap,0);
        gl.drawBuffers([gl.NONE]);
        gl.readBuffer(gl.NONE);
        const complete = gl.checkFramebufferStatus(gl.FRAMEBUFFER) === gl.FRAMEBUFFER_COMPLETE;
        if (gl.getError() !== gl.NO_ERROR || !complete) throw Error("Incomplete shadow map");
        return true;
      } catch (error) {
        // Consume an optional allocation error before the road upload
        // checks its own result. Context loss has a separate recovery path.
        gl.getError();
        console.warn("UHD unavailable, using Standard.",error);
      } finally {
        gl.bindFramebuffer(gl.FRAMEBUFFER,null);
      }
    }
    releaseUHD();
    use(standard);
    return false;
  };
  function pose(distance, turns, bike=model, bank=0) {
    const {radius,poses,phases}=bike;
    const t = (turns % 1) * phases;
    const a = Math.floor(t) * bones.length;
    const b = (a + bones.length) % poses.length;
    for (let i = 0; i < bones.length; i++) bones[i] = mix(poses[a+i], poses[b+i], t % 1);
    if (bank) {
      const c=Math.cos(bank),s=Math.sin(bank);
      for (let i=0;i<bones.length;i+=4) {
        const x=bones[i],y=bones[i+1];
        bones[i]=x*c+y*s;
        bones[i+1]=y*c-x*s;
      }
    }
    gl.uniformMatrix4fv(locations.bones, false, bones);
    gl.uniform2f(locations.wheel, Math.cos(-distance/radius), Math.sin(-distance/radius));
  }
  function frame(local, matrix, position, shift, lane, tilt=0, speed=0) {
    const at = i => sample(route, 7, local, i);
    const {forward,right,bend}=riderTurn(scene,local);
    tilt+=(oval || circuit) ? trackLean(bend,speed) : lean(bend,speed);
    const up=cross(right,forward);
    const c=Math.cos(tilt),s=Math.sin(tilt);
    gl.uniformMatrix3fv(matrix,false,[...right.map((x,i)=>x*c-up[i]*s),...up.map((x,i)=>x*c+right[i]*s),...forward.map(x=>-x)]);
    // The exported racing line is level. Pass and ghost on the outside
    // of the track, on the same cross slope as Velodrome.surface.
    const bank = oval ? trackBank(local) : 0;
    const across = oval ? Math.abs(lane) : lane;
    const lift = circuit ? circuitLift(circuit,local,across,scene.length) : across*Math.sin(bank);
    gl.uniform3fv(position, right.map((v,i) => at(i) + shift*delta[i] +
      (i === 1 ? lift : across*v*Math.cos(bank))));
    return bend;
  }
  function draw(distance, turns, view, riders = [], weather, time=0, speed=0) {
    if (!scene.studio) prepare(distance);
    const lap = Math.floor(distance / scene.length);
    const local = scene.world.roam ? 0 : scene.block ? Math.min(scene.length,distance) : distance % scene.length;
    for (const slot of pool) {
      if (slot.error) throw slot.error;
      if (!scene.world.roam && !slot.count && slot.index !== first + 4) return false;
    }
    const canvas = gl.canvas;
    const [w,h] = rideResolution(canvas.clientWidth,canvas.clientHeight,devicePixelRatio,!!lit);
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      gl.viewport(0, 0, w, h);
      activeView = undefined;
    }
    if (peerBikes.size || riders.length) nearbyModels(riders);
    if (lit) {
      use(depth);
      gl.bindTexture(gl.TEXTURE_2D,null);
      gl.bindFramebuffer(gl.FRAMEBUFFER,target);
      gl.viewport(0,0,shadowSize,shadowSize);
      gl.clear(gl.DEPTH_BUFFER_BIT);
      gl.enable(gl.POLYGON_OFFSET_FILL);
      gl.polygonOffset(1.7,2);
      try {
        opaque(local, lap, distance, turns, riders, speed, true);
      } finally {
        gl.disable(gl.POLYGON_OFFSET_FILL);
        gl.bindFramebuffer(gl.FRAMEBUFFER,null);
        gl.viewport(0,0,w,h);
      }
      use(lit);
      gl.bindTexture(gl.TEXTURE_2D,shadowMap);
      gl.uniform1i(locations.night,night || weather?.sky === "night");
      gl.uniform1f(locations.cloud,weather?.sky === "cloudy" ? 1 : 0);
      gl.uniform1f(locations.seconds,time);
    }
    if (view !== activeView || (oval && view === 3)) {
      activeView = view;
      const { eye, look, tangent } = scene.studio ? view : cameras[view];
      const lift = oval && view === 3 ? eye[0]*Math.tan(trackBank(local)) : 0;
      const back = unit([look[0],look[1]-lift,look[2]]).map(x => -x);
      const x = unit(cross([0,1,0],back));
      const y = cross(back,x);
      gl.uniform3fv(locations.eye, [eye[0],eye[1]+lift,eye[2]]);
      gl.uniformMatrix3fv(locations.camera, false, x.flatMap((v,i) => [v, y[i], back[i]]));
      const zoom = Math.min(1, (w/h) / (view === 3 ? 1 : .6)) / tangent;
      gl.uniform2f(locations.lens, zoom*h/w, zoom);
    }
    gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);
    opaque(local, lap, distance, turns, riders, speed, false);
    if (weather?.intensity) {
      gl.uniform4f(locations.storm,weather.east,time,weather.south,weather.snow?-1.5:-10);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA,gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);
      gl.bindVertexArray(rider.vao);
      gl.drawArrays(gl.LINES,0,2*Math.floor(7000*weather.intensity));
      gl.depthMask(true);
      gl.disable(gl.BLEND);
      gl.uniform4f(locations.storm,0,0,0,0);
    }
    return true;
  }
  function opaque(local, lap, distance, turns, riders, speed, shadow) {
    const bend=frame(local,locations.road,locations.origin,0,0);
    const ownVAO=rider.vao;
    pose(distance, turns,model,(oval || circuit) ? trackLean(bend,speed) : lean(bend,speed));
    gl.uniform3f(locations.offset, 0, 0, 0);
    gl.bindVertexArray(rider.vao);
    if (print) gl.uniform1i(locations.printed,true);
    if (circuit) {
      const {ranges} = circuit;
      const center = i => 7*Math.min(scene.length-1, i*100+50);
      const here = center(Math.floor((local % scene.length)/100));
      if (!shadow) gl.drawArrays(gl.TRIANGLES, 0, ranges[0]);
      const range = shadow ? 175 : 500;
      for (let i=0; i<blocks; i++) {
        const p = center(i);
        const dx = route[p]-route[here], dz = route[p+2]-route[here+2];
        if (dx*dx + dz*dz <= range*range) gl.drawArrays(gl.TRIANGLES, ranges[i], ranges[i+1]-ranges[i]);
      }
      gl.drawArrays(gl.TRIANGLES, horizon, count-horizon);
    } else if (shadow) gl.drawArrays(gl.TRIANGLES,horizon,count-horizon);
    else gl.drawArrays(gl.TRIANGLES, 0, count);
    if (print) gl.uniform1i(locations.printed,false);
    if (riders.length) {
      gl.uniform1i(locations.peer, true);
      for (const [i, rider] of riders.entries()) {
        if (shadow && !rider.position && Math.abs(rider.gap) > 65) continue;
        const d = local + rider.gap;
        const shift = Math.floor(d / scene.length);
        if (scene.block && (d<0 || d>scene.length)) continue;
        if (rider.position) {
          const c=Math.cos(rider.heading),s=Math.sin(rider.heading);
          gl.uniformMatrix3fv(locations.riderFrame,false,[c,0,s,0,1,0,-s,0,c]);
          gl.uniform3fv(locations.riderPosition,rider.position);
        } else frame(scene.block ? d : d - shift*scene.length, locations.riderFrame, locations.riderPosition,
          scene.block ? 0 : shift, rider.lane ?? -1.2 - (i%2)*1.1,
          rider.scooter && rider.impact!=null ? Math.min(1.48,5*rider.impact**2+1.6*rider.impact) : 0,rider.speed);
        const other=peerBikes.get(rider.bike);
        gl.bindVertexArray(other?.model ? other.vao : ownVAO);
        if (rider.car) {
          if (rider.scooter) gl.drawArrays(gl.TRIANGLES,count+(car.length+damaged.length)/20,scooter.length/20);
          else if (rider.impact!=null) gl.drawArrays(gl.TRIANGLES,count+car.length/20,damaged.length/20);
          else gl.drawArrays(gl.TRIANGLES,count,car.length/20);
          continue;
        }
        gl.uniform4fv(locations.palette,other?.model && rider.palette || plain);
        colorAt("peerPaint",other?.paint);
        paint(rider.color ?? 0x38ccde);
        pose(rider.distance, rider.turns, other?.model);
        if (other?.model) gl.drawArrays(gl.TRIANGLES,0,other.model.vertices.length/20);
        else gl.drawArrays(gl.TRIANGLES, horizon, count - horizon);
      }
      gl.uniform1i(locations.peer, false);
      paint(jersey);
    }
    for (const slot of pool) {
      if (!slot.count || slot.index === first + 4) continue;
      const shift = scene.block || scene.world.roam ? 0 : Math.floor(slot.index / blocks) - lap;
      if (slot.cell) {
        const {x,z}=slot.cell;
        if (route[0]<x-230 || route[0]>x+scene.width+230 || route[2]<z-230 || route[2]>z+scene.width+230) continue;
        gl.uniform3f(locations.offset,x,0,z);
      } else gl.uniform3f(locations.offset, shift*delta[0], shift*delta[1], shift*delta[2]);
      gl.bindVertexArray(slot.vao);
      gl.drawArrays(gl.TRIANGLES, 0, slot.count);
    }
  }
  draw.dispose = () => {
    disposed=true;
    nearbyModels([]);
    if (decal) gl.deleteTexture(decal);
    for (const slot of [rider, ...pool]) {
      gl.deleteVertexArray(slot.vao);
      gl.deleteBuffer(slot.buffer);
    }
    releaseUHD();
    gl.deleteProgram(standard.shader);
  };
  return draw;
}
