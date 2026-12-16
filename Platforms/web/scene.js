import { photoLayer } from "./photos.js";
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
  if (length !== world.length || !length || length % 100 || samples < 2) throw Error("Invalid ride scene");
  return { world, length, samples, route: file.floats(7*(length+1)), trace: file.floats(samples*4), vertices: file.mesh() };
}

export function readBike(bytes) {
  const file = header(bytes, 0x4f424b31); // OBK1
  const phases = file.size;
  const radius = file.view.getFloat32(12, true);
  if (!phases || !(radius > 0 && radius < 1)) throw Error("Invalid bike");
  return { phases, radius, poses: file.floats(phases*32*16), vertices: file.mesh() };
}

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
uniform bool peer, survey, shadowPass, backdrop;
out vec3 lightPosition;
const vec3 sunDirection=normalize(vec3(-.69,1.,-.53));
const vec3 sideLight=normalize(cross(vec3(0.,1.,0.),sunDirection));
const vec3 topLight=cross(sunDirection,sideLight);
uniform vec4 storm;
uniform vec3 origin, eye, offset;
uniform vec2 lens, wheel;
out vec3 local, lightingNormal, color;
out vec2 worldXZ;
out vec3 torso;
flat out int street;
flat out int joint;
void main() {
  lightPosition=vec3(0.);
  if (backdrop) {
    vec2 uv=vec2(gl_VertexID==1?3.:-1.,gl_VertexID==2?3.:-1.);
    local=road*transpose(camera)*vec3(uv/lens,-1.);
    gl_Position=vec4(uv,.999999,1.);
    joint=-3; street=0; lightingNormal=color=torso=vec3(0.); worldXZ=vec2(0.);
    return;
  }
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
    worldXZ=p.xz; street=0; torso=vec3(0.);
    return;
  }
  joint = survey ? -1 : int(normal.w);
  vec3 p = position;
  worldXZ = position.xz + offset.xz;
  street = int(round(tint.a*255.));
  torso = position;
  vec3 n = normal.xyz;
  color = survey ? vec3(tint.xy,0.) : tint.bgr;
  if (joint >= 4) {
    if (int(round(tint.a*255.)) == 1) color = jersey;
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
  lightingNormal = normalize(n);
  // Orthographic light projection in rider-relative metres. Shared by the
  // depth pass and receivers, including other cyclists and passing traffic.
  vec3 world=road*local;
  lightPosition=vec3(dot(world,sideLight)/42.,dot(world,topLight)/42.,-dot(world,sunDirection)/130.);
  if (shadowPass) {
    gl_Position=vec4(lightPosition,1.);
    return;
  }
  vec3 v = camera * (local - eye);
  // Infinite far plane, near 5 cm. OpenGL clip depth spans -w to +w.
  gl_Position = vec4(v.xy * lens, -v.z - .1, -v.z);
}`;

const fragment = `#version 300 es
precision highp float;
in vec3 local, lightingNormal, color;
in vec2 worldXZ;
in vec3 torso;
uniform bool printed, ultra, shadowPass;
uniform sampler2D shadowMap;
uniform mat3 road;
uniform vec3 origin;
uniform vec2 climate;
in vec3 lightPosition;
uniform sampler2D decal;
flat in int street;
uniform vec4 patches[32];
uniform int patchCount;
flat in int joint;
uniform vec3 eye;
uniform bool night;
uniform sampler2D imagery;
out vec4 pixel;
float grain(vec2 p) {
  vec3 q=fract(vec3(p.xyx)*vec3(.1031,.103,.0973));
  q+=dot(q,q.yzx+33.33);
  return fract((q.x+q.y)*q.z);
}
float noise2(vec2 p) {
  vec2 i=floor(p),t=fract(p);
  t=t*t*(3.-2.*t);
  return mix(mix(grain(i),grain(i+vec2(1,0)),t.x),mix(grain(i+vec2(0,1)),grain(i+1.),t.x),t.y);
}
vec3 sky(vec3 ray,vec3 sun) {
  float top=max(0.,ray.y);
  vec3 base=night?mix(vec3(.18,.16,.34),vec3(.025,.034,.098),sqrt(top)):
    mix(vec3(.90,.93,.95),vec3(.13,.41,.76),pow(top,.55));
  float glow=pow(max(dot(ray,sun),0.),24.);
  vec2 uv=ray.xz/(.08+top)*2.6+vec2(.004*climate.x,0.);
  float clouds=noise2(uv)*.56+noise2(uv*2.35)*.28+noise2(uv*5.7)*.16;
  float cover=smoothstep(.5,.8,clouds+.24*climate.y)*smoothstep(.0,.13,top);
  base=mix(base,night?vec3(.27,.29,.45):vec3(.99,.97,.94)-.25*climate.y,.86*cover);
  return base+(night?.07:.32)*vec3(1.,.88,.65)*glow*(1.-cover);
}
float visibility(float light) {
  vec3 p=.5*lightPosition+.5;
  float edge=max(abs(lightPosition.x),abs(lightPosition.y));
  if (edge>=1.) return 1.;
  float lit=0., bias=.00009+.00032*(1.-abs(light));
  vec2 texel=1./vec2(textureSize(shadowMap,0));
  for (int i=-1;i<=1;i++) for (int j=-1;j<=1;j++)
    lit+=step(p.z-bias,texture(shadowMap,p.xy+vec2(i,j)*texel).r);
  return mix(lit/9.,1.,smoothstep(.75,1.,edge));
}
void main() {
  if (shadowPass) { pixel=vec4(0.); return; }
  if (joint==-3) { pixel=vec4(sky(normalize(local),normalize(vec3(-.69,1.,-.53))),1.); return; }
  if (joint==-2) {
    pixel=vec4(color,.45);
    return;
  }
  if (joint==0 && street==0) {
    for (int i=0; i<patchCount; i++) {
      vec4 r=patches[i];
      if (all(greaterThanEqual(worldXZ,r.xy)) && all(lessThanEqual(worldXZ,r.zw))) discard;
    }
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
  if (joint == -1) {
    c = mix(texture(imagery,color.xy).rgb, haze, smoothstep(65.,230.,d));
  } else if (joint == 3) {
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
  if (ultra) {
    vec3 n=normalize(lightingNormal),viewDir=normalize(road*(eye-local));
    vec3 reflected=reflect(-viewDir,n);
    float wet=climate.y, day=night?.27:1.;
    if (joint==0 || joint>=4 || joint==-1) {
      float lightFactor=visibility(light);
      if (joint!=-1) {
        float diffuse=max(dot(n,sun),0.)*lightFactor;
        vec3 ambient=mix(vec3(.27,.23,.22),vec3(.55,.65,.82),.5+.5*n.y);
        vec3 direct=vec3(1.,.89,.71)*diffuse*(1.05-.75*wet);
        c*=sqrt(ambient+direct*day);
        float metal=street==16 ? 1. : (joint>=4 ? .33 : .04);
        float spec=pow(max(0.,dot(reflected,sun)),mix(22.,110.,metal));
        c+=vec3(1.,.93,.79)*spec*lightFactor*day*(metal+wet*.38);
        if (joint==0 && n.y>.55) {
          vec2 uv=(road*local+origin).xz;
          float fade=1.-smoothstep(8.,50.,d);
          c*=1.+fade*(.085*(grain(floor(uv*42.))-.5)+.1*(noise2(uv*.5)-.5));
          float gloss=pow(1.-clamp(dot(n,viewDir),0.,1.),4.)*.52;
          c=mix(c,sky(reflected,sun),gloss*wet*fade);
        }
      } else c*=.77+.23*lightFactor;
      c=mix(c,haze,1.-exp(-d*(.0007+.003*wet)));
    } else if (joint==3) {
      vec2 uv=(road*local+origin).xz;
      float ripple=noise2(uv*vec2(.5,3.)+climate.x*.35);
      c=mix(c,sky(reflected,sun),.25+.3*ripple);
    }
    c=clamp((c-.5)*1.045+.5,0.,1.);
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

export function renderer(gl, scene, model, jersey = 0xff5322, stock, enamel, print, bikes=[],quality="balanced") {
  const { vertices, route } = scene;
  const peerBikes=new Map(),plain=new Float32Array(48*4);
  let disposed=false;
  const shader = program(gl);
  const locations = {};
  for (const name of ["shadowPass","shadowMap","ultra","climate","backdrop","peerPaint","palette","storm","printed","decal","patches", "patchCount", "survey", "bones", "road", "origin", "camera", "lens", "eye", "wheel", "offset", "peer", "riderFrame", "riderPosition", "night", "jersey", "stock", "enamel"]) {
    locations[name] = gl.getUniformLocation(shader, name);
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
    gl.uniform1i(locations.decal,1);
    gl.activeTexture(gl.TEXTURE0);
  }
  const shadowSize=Math.min(2048,gl.getParameter(gl.MAX_TEXTURE_SIZE));
  let shadows=null,depth=null;
  if (quality==="ultra" && !scene.studio) {
    shadows=gl.createFramebuffer();
    depth=gl.createTexture();
    gl.activeTexture(gl.TEXTURE2);
    gl.bindTexture(gl.TEXTURE_2D,depth);
    gl.texStorage2D(gl.TEXTURE_2D,1,gl.DEPTH_COMPONENT24,shadowSize,shadowSize);
    for (const p of [gl.TEXTURE_MIN_FILTER,gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D,p,gl.NEAREST);
    for (const p of [gl.TEXTURE_WRAP_S,gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D,p,gl.CLAMP_TO_EDGE);
    gl.bindFramebuffer(gl.FRAMEBUFFER,shadows);
    gl.framebufferTexture2D(gl.FRAMEBUFFER,gl.DEPTH_ATTACHMENT,gl.TEXTURE_2D,depth,0);
    gl.drawBuffers([gl.NONE]);
    gl.readBuffer(gl.NONE);
    if (!depth || !shadows || gl.checkFramebufferStatus(gl.FRAMEBUFFER)!==gl.FRAMEBUFFER_COMPLETE || gl.getError()!==gl.NO_ERROR) {
      gl.deleteTexture(depth);gl.deleteFramebuffer(shadows);
      depth=shadows=null;
    }
    gl.bindFramebuffer(gl.FRAMEBUFFER,null);
    gl.activeTexture(gl.TEXTURE0);
  }
  gl.canvas.dataset.quality=shadows ? "ultra" : "balanced";
  gl.uniform1i(locations.ultra,!!shadows);
  gl.uniform1i(locations.shadowMap,2);
  const horizon = vertices.length / 20;
  const count = horizon + model.vertices.length / 20;
  const car = vehicleMesh(),damaged=vehicleMesh(true),scooter=scooterMesh();
  function paint(rgb) {
    gl.uniform3f(locations.jersey, (rgb >> 16 & 255)/255, (rgb >> 8 & 255)/255, (rgb & 255)/255);
  }
  paint(jersey);
  function colorAt(name,rgb) {
    if (rgb==null) gl.uniform3f(locations[name],-1,-1,-1);
    else gl.uniform3f(locations[name],(rgb>>16&255)/255,(rgb>>8&255)/255,(rgb&255)/255);
  }
  colorAt("stock",stock);
  colorAt("enamel",enamel??stock);
  gl.uniform1i(locations.night, scene.world.id === "midnight");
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
  const pool = Array.from({length: scene.cells ? 9 : 5}, mesh);
  const photos=scene.photos ? photoLayer(gl,scene) : null;
  let first,revision;
  function prepare(distance) {
    if (scene.world.roam) {
      if (scene.cells) {
        photos?.prepare(route[0],route[2]);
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
    const start = Math.floor(distance / 100) - 1;
    const at=7*Math.min(scene.length,Math.floor(distance));
    const version=photos?.prepare(route[at],route[at+2]);
    if (first === start && version===revision) return;
    const changed=revision!==version;
    revision=version;
    first = start;
    for (let i = 0; i < pool.length; i++) {
      const index = start + i;
      const slot = pool[(index + pool.length) % pool.length];
      if (slot.index === index) {
        if (changed) {
          const bytes=scene.block(index,photos.covered);
          gl.bindBuffer(gl.ARRAY_BUFFER,slot.buffer);
          gl.bufferData(gl.ARRAY_BUFFER,bytes,gl.STATIC_DRAW);
          slot.count=bytes.length/20;
        }
        continue;
      }
      slot.index = index;
      slot.count = 0;
      const local = (index + blocks) % blocks;
      const data = scene.block ? Promise.resolve(scene.block(index,photos?.covered)) :
        load(`road-${String(scene.world.first + local).padStart(3, "0")}.gz`);
      data.then(bytes => {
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
    tilt+=lean(bend,speed);
    const up=cross(right,forward);
    const c=Math.cos(tilt),s=Math.sin(tilt);
    gl.uniformMatrix3fv(matrix,false,[...right.map((x,i)=>x*c-up[i]*s),...up.map((x,i)=>x*c+right[i]*s),...forward.map(x=>-x)]);
    gl.uniform3fv(position, right.map((v,i) => at(i) + shift*delta[i] + v*lane));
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
    const scale = Math.min(devicePixelRatio, 2, (shadows?2880:1920) / canvas.clientWidth, (shadows?1800:1200) / canvas.clientHeight);
    const w = Math.max(1, Math.round(canvas.clientWidth * scale));
    const h = Math.max(1, Math.round(canvas.clientHeight * scale));
    if (canvas.width !== w || canvas.height !== h) {
      canvas.width = w;
      canvas.height = h;
      gl.viewport(0, 0, w, h);
      activeView = undefined;
    }
    const bend=frame(local, locations.road, locations.origin, 0, 0);
    if (view !== activeView) {
      activeView = view;
      const { eye, look, tangent } = scene.studio ? view : cameras[view];
      const back = unit(look).map(x => -x);
      const x = unit(cross([0,1,0],back));
      const y = cross(back,x);
      gl.uniform3fv(locations.eye, eye);
      gl.uniformMatrix3fv(locations.camera, false, x.flatMap((v,i) => [v, y[i], back[i]]));
      const zoom = Math.min(1, (w/h) / (view === 3 ? 1 : .6)) / tangent;
      gl.uniform2f(locations.lens, zoom*h/w, zoom);
    }
    if (peerBikes.size || riders.length) nearbyModels(riders);
    const ownVAO=rider.vao;
    const geometry=depthOnly=>{
      pose(distance, turns,model,lean(bend,speed));
      gl.uniform3f(locations.offset, 0, 0, 0);
      gl.bindVertexArray(rider.vao);
      if (print) gl.uniform1i(locations.printed,true);
      gl.drawArrays(gl.TRIANGLES, depthOnly ? horizon : 0, depthOnly ? count-horizon : count);
      if (print) gl.uniform1i(locations.printed,false);
      if (riders.length) {
        gl.uniform1i(locations.peer, true);
        for (const [i, rider] of riders.entries()) {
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
      if (scene.cells && photos) photos.clip(locations.patches,locations.patchCount);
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
    };
    if (shadows) {
      gl.uniform2f(locations.climate,time,weather?.intensity||0);
      gl.activeTexture(gl.TEXTURE2);
      gl.bindTexture(gl.TEXTURE_2D,null);
      gl.bindFramebuffer(gl.FRAMEBUFFER,shadows);
      gl.viewport(0,0,shadowSize,shadowSize);
      gl.clear(gl.DEPTH_BUFFER_BIT);
      gl.uniform1i(locations.shadowPass,true);
      geometry(true);
      gl.uniform1i(locations.shadowPass,false);
      gl.bindFramebuffer(gl.FRAMEBUFFER,null);
      gl.viewport(0,0,w,h);
      gl.bindTexture(gl.TEXTURE_2D,depth);
      gl.activeTexture(gl.TEXTURE0);
    }
    gl.clear(gl.COLOR_BUFFER_BIT|gl.DEPTH_BUFFER_BIT);
    if (shadows) {
      gl.bindVertexArray(ownVAO);
      gl.uniform1i(locations.backdrop,true);
      gl.depthMask(false);
      gl.drawArrays(gl.TRIANGLES,0,3);
      gl.depthMask(true);
      gl.uniform1i(locations.backdrop,false);
    }
    geometry(false);
    if (photos) {
      gl.uniform1i(locations.patchCount,0);
      gl.uniform3f(locations.offset,0,0,0);
      gl.uniform1i(locations.survey,true);
      photos.paint();
      gl.uniform1i(locations.survey,false);
      draw.photoStatus=photos.label;
      draw.refresh=photos.busy;
    }
    if (weather?.intensity) {
      gl.uniform4f(locations.storm,weather.east,time,weather.south,weather.snow?-1.5:-10);
      gl.enable(gl.BLEND);
      gl.blendFunc(gl.SRC_ALPHA,gl.ONE_MINUS_SRC_ALPHA);
      gl.depthMask(false);
      gl.bindVertexArray(ownVAO);
      gl.drawArrays(gl.LINES,0,2*Math.floor(7000*weather.intensity));
      gl.depthMask(true);
      gl.disable(gl.BLEND);
      gl.uniform4f(locations.storm,0,0,0,0);
    }
    return true;
  }
  draw.dispose = () => {
    disposed=true;
    nearbyModels([]);
    if (decal) gl.deleteTexture(decal);
    if (shadows) {gl.deleteFramebuffer(shadows);gl.deleteTexture(depth);}
    photos?.dispose();
    for (const slot of [rider, ...pool]) {
      gl.deleteVertexArray(slot.vao);
      gl.deleteBuffer(slot.buffer);
    }
    gl.deleteProgram(shader);
  };
  return draw;
}
