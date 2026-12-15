// Binary contract with Platforms/Export.swift. Keep geometry on the GPU and
// send just the road frame and one skeletal pose per draw.
export function readScene(bytes) {
  const view = new DataView(bytes);
  if (bytes.byteLength < 24 || view.getUint32(0) !== 0x4f423032) throw Error("Expected an OB02 scene");
  const count = view.getUint32(4, true);
  const length = view.getUint32(8, true);
  const phases = view.getUint32(12, true);
  const samples = view.getUint32(16, true);
  const radius = view.getFloat32(20, true);
  let offset = 24;
  function floats(n) {
    const data = new Float32Array(bytes, offset, n);
    offset += 4 * n;
    return data;
  }
  const route = floats(7 * (length + 1));
  const poses = floats(phases * 32 * 16);
  const trace = floats(samples * 4);
  if (length !== 8000 || !phases || samples < 2 || !(radius > 0) || !count || count % 3 ||
      offset + 20 * count !== bytes.byteLength) throw Error("Invalid ride scene");
  const vertices = new Uint8Array(bytes, offset);
  return { length, radius, count, phases, samples, route, poses, trace, vertices };
}

// The native mesh reserves 0 for the road, 1–3 for the horizon and 4–35
// for the rider. The camera and lighting below are a small GLSL port.
const vertex = `#version 300 es
layout(location=0) in vec3 position;
layout(location=1) in vec3 tint;
layout(location=2) in vec4 normal;
uniform mat4 bones[32];
uniform mat3 road, camera;
uniform vec3 origin, eye, offset;
uniform vec2 lens, wheel;
out vec3 local, lightingNormal, color;
flat out int joint;
void main() {
  joint = int(normal.w);
  vec3 p = position;
  vec3 n = normal.xyz;
  color = tint.bgr;
  if (joint >= 4) {
    if (joint == 6 || joint == 7) {
      mat2 roll = mat2(wheel.x, wheel.y, -wheel.y, wheel.x);
      p.yz = roll * p.yz;
      n.yz = roll * n.yz;
    }
    mat4 bone = bones[joint - 4];
    local = (bone * vec4(p,1.)).xyz;
    n = road * mat3(bone) * n;
  } else {
    if (joint != 0) p.xz += origin.xz;
    local = transpose(road) * (p + offset - origin);
  }
  lightingNormal = normalize(n);
  vec3 v = camera * (local - eye);
  // Infinite far plane, near 5 cm. OpenGL clip depth spans -w to +w.
  gl_Position = vec4(v.xy * lens, -v.z - .1, -v.z);
}`;

const fragment = `#version 300 es
precision highp float;
in vec3 local, lightingNormal, color;
flat in int joint;
uniform vec3 eye;
out vec4 pixel;
void main() {
  vec3 sun = normalize(vec3(-.69,1.,-.53));
  float d = length(local - eye);
  float light = dot(lightingNormal, sun);
  vec3 haze = vec3(.82,.92,1.);
  vec3 c = color;
  if (joint == 3) {
    c = mix(vec3(.05,.78,.79), vec3(.02,.49,.79), smoothstep(120.,590.,d));
    c = mix(c, haze, smoothstep(230.,1400.,d));
  } else if (joint == 2) {
    c = mix(vec3(.79,.89,.97), vec3(1.,1.,.96), smoothstep(-.74,.24,light));
  } else if (joint == 1) {
    c = mix(c * (.8 + .24 * light), haze, clamp(.36 + d * .00014 - local.y * .0007, 0., 1.));
  } else {
    c *= light > .61 ? vec3(1.06,1.04,.99) : light > .12 ? vec3(.98,.96,.93)
       : light > -.42 ? vec3(.82,.86,.91) : vec3(.63,.70,.78);
    if (joint == 0) {
      // Soft contact shadow on the road directly below the wheels.
      vec2 s = local.xz * vec2(3.2,1.3);
      c *= 1. - .43 * exp(-dot(s,s));
      c = mix(c, haze, smoothstep(55.,220.,d));
    } else {
      c += .10 * smoothstep(.83,1.,light);
    }
  }
  pixel = vec4(c,1.);
}`;

function program(gl) {
  const result = gl.createProgram();
  for (const [type, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, source);
    gl.compileShader(shader);
    if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(shader));
    gl.attachShader(result, shader);
    gl.deleteShader(shader);
  }
  gl.linkProgram(result);
  if (!gl.getProgramParameter(result, gl.LINK_STATUS)) throw Error(gl.getProgramInfoLog(result));
  gl.useProgram(result);
  return result;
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

export const cameras = [
  { title: "Chase", eye: [-.66, 1.94, 4.65], look: [.66, -1.08, -4.65], tangent: .45 },
  { title: "Wide", eye: [-2.15, 3.2, 7.6], look: [2.15, -1.9, -8.6], tangent: .51 },
  { title: "Side", eye: [2.15, 1.03, .28], look: [-2.15, -.09, -.4], tangent: .62 }
];

// Keep the binary files compressed even inside the offline launchers.
export async function load(path) {
  const res = await fetch(path);
  if (!res.ok) throw Error(`${path} returned ${res.status}`);
  if (!path.endsWith(".gz")) return res.arrayBuffer();
  const stream = res.body.pipeThrough(new DecompressionStream("gzip"));
  return new Response(stream).arrayBuffer();
}

export function renderer(gl, scene) {
  const { count, vertices, route, radius, poses, phases } = scene;
  const shader = program(gl);
  const locations = {};
  for (const name of ["bones", "road", "origin", "camera", "lens", "eye", "wheel", "offset"]) {
    locations[name] = gl.getUniformLocation(shader, name);
  }
  function mesh() {
    const vao = gl.createVertexArray();
    const buffer = gl.createBuffer();
    gl.bindVertexArray(vao);
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 20, 0);
    gl.vertexAttribPointer(1, 3, gl.UNSIGNED_BYTE, true, 20, 12);
    gl.vertexAttribPointer(2, 4, gl.BYTE, false, 20, 16);
    for (let i = 0; i < 3; i++) gl.enableVertexAttribArray(i);
    return { vao, buffer };
  }
  const rider = mesh();
  gl.bufferData(gl.ARRAY_BUFFER, vertices, gl.STATIC_DRAW);
  gl.enable(gl.DEPTH_TEST);
  if (gl.getError() !== gl.NO_ERROR) throw Error("WebGL scene upload failed");

  // A 100 m block behind the camera, the current block, two ahead and
  // one prefetch. Reuse the same five GPU buffers throughout the ride.
  const blocks = scene.length / 100;
  const delta = [0,1,2].map(i => route[7 * scene.length + i] - route[i]);
  const pool = Array.from({length: 5}, mesh);
  let first;
  function prepare(distance) {
    const start = Math.floor(distance / 100) - 1;
    if (first === start) return;
    first = start;
    for (let i = 0; i < pool.length; i++) {
      const index = start + i;
      const slot = pool[(index + pool.length) % pool.length];
      if (slot.index === index) continue;
      slot.index = index;
      slot.count = 0;
      const local = (index + blocks) % blocks;
      load(`coast-${String(local).padStart(2, "0")}.gz`).then(bytes => {
        if (slot.index !== index || gl.isContextLost() || !gl.isBuffer(slot.buffer)) return;
        if (!bytes.byteLength || bytes.byteLength % 60) throw Error("Invalid road block");
        gl.bindBuffer(gl.ARRAY_BUFFER, slot.buffer);
        gl.bufferData(gl.ARRAY_BUFFER, bytes, gl.STATIC_DRAW);
        if (gl.getError() !== gl.NO_ERROR) throw Error("Road upload failed");
        slot.count = bytes.byteLength / 20;
      }).catch(error => {
        if (slot.index === index) slot.error = error;
      });
      slot.error = null;
    }
  }

  const bones = new Float32Array(32 * 16);
  let activeView;
  function draw(distance, turns, view) {
    prepare(distance);
    const lap = Math.floor(distance / scene.length);
    const local = distance % scene.length;
    for (const slot of pool) {
      if (slot.error) throw slot.error;
      if (!slot.count && slot.index !== first + 4) return false;
    }
    const canvas = gl.canvas;
    const scale = Math.min(devicePixelRatio, 2, 1920 / canvas.clientWidth, 1200 / canvas.clientHeight);
    const w = Math.max(1, Math.round(canvas.clientWidth * scale));
    const h = Math.max(1, Math.round(canvas.clientHeight * scale));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      gl.viewport(0, 0, w, h);
      activeView = undefined;
    }
    const at = i => sample(route, 7, local, i);
    const forward = unit([at(3), at(4), at(5)]);
    const right = unit(cross(forward, [0,1,0]));
    gl.uniformMatrix3fv(locations.road, false, [...right, ...cross(right,forward), ...forward.map(x => -x)]);
    gl.uniform3f(locations.origin, at(0), at(1), at(2));
    if (view !== activeView) {
      activeView = view;
      const { eye, look, tangent } = cameras[view];
      const back = unit(look).map(x => -x);
      const x = unit(cross([0,1,0],back));
      const y = cross(back,x);
      gl.uniform3fv(locations.eye, eye);
      gl.uniformMatrix3fv(locations.camera, false, x.flatMap((v,i) => [v, y[i], back[i]]));
      const zoom = Math.min(1, (w/h) / (view === 2 ? 1 : .6)) / tangent;
      gl.uniform2f(locations.lens, zoom*h/w, zoom);
    }
    const t = (turns % 1) * phases;
    const a = Math.floor(t) * bones.length;
    const b = (a + bones.length) % poses.length;
    for (let i = 0; i < bones.length; i++) bones[i] = mix(poses[a+i], poses[b+i], t % 1);
    gl.uniformMatrix4fv(locations.bones, false, bones);
    gl.uniform2f(locations.wheel, Math.cos(-distance/radius), Math.sin(-distance/radius));
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.uniform3f(locations.offset, 0, 0, 0);
    gl.bindVertexArray(rider.vao);
    gl.drawArrays(gl.TRIANGLES, 0, count);
    for (const slot of pool) {
      if (slot.index === first + 4) continue;
      const shift = Math.floor(slot.index / blocks) - lap;
      gl.uniform3f(locations.offset, shift*delta[0], shift*delta[1], shift*delta[2]);
      gl.bindVertexArray(slot.vao);
      gl.drawArrays(gl.TRIANGLES, 0, slot.count);
    }
    return true;
  }
  return draw;
}
