// Read the native PhotoMapLibrary v1 archive or a photo-map.py directory.
// File handles stay local to this tab. Never construct URLs from the manifest.
const MiB=1<<20, meshLimit=8+350000*20+500000*12;
function check(value) { if (!value) throw Error("Invalid photo map"); }
const between=(n,min,max)=>Number.isFinite(n) && n>=min && n<=max;
const integer=(n,max)=>Number.isInteger(n) && between(n,1,max);
const decode=data=>JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(data));
async function digest(data) {
  return btoa(String.fromCharCode(...new Uint8Array(await crypto.subtle.digest("SHA-256",data))));
}
function validText(s,max) {
  return typeof s==="string" && s.trim()===s && !/[\p{Cc}\u2028\u2029]/u.test(s) &&
    integer(new TextEncoder().encode(s).length,max);
}
function project(anchor,origin,bounds) {
  const {latitude:lat,longitude:lon,altitude}=origin;
  check(between(lat,-90,90) && between(lon,-180,180) && between(altitude,-600,9200));
  const deg=Math.PI/180, north=6371008.8*deg,east=north*Math.cos(anchor.lat*deg);
  const x=((lon-anchor.lon+540)%360-180)*east,z=(anchor.lat-lat)*north;
  const e2=.00669437999014,k=1-e2*Math.sin(lat*deg)**2,n=6378137/Math.sqrt(k);
  const sx=east/(n*deg*Math.max(1e-8,Math.cos(lat*deg))), sz=north*k/(n*deg*(1-e2));
  check(sx>0 && sx<10);
  const {west:w,east:e,south:s,north:t}=bounds;
  check(between(w,-600,600) && between(e,w,600) && between(s,-600,600) && between(t,s,600));
  return {x,z,y:altitude-anchor.ele,sx,sz,left:x+w*sx,right:x+e*sx,top:z-t*sz,bottom:z-s*sz};
}
const gap=(t,x,z)=>Math.hypot(Math.max(t.left-x,x-t.right,0),Math.max(t.top-z,z-t.bottom,0));

export async function photoPack(files,scene) {
  let index,pack,payload,folder;
  if (files.length===1) {
    pack=files[0];
    check(pack.size>36 && pack.size<=8196*MiB+36);
    const footer=await pack.slice(-36).arrayBuffer();
    const length=new DataView(footer).getUint32(32,true);
    payload=pack.size-36-length;
    check(integer(length,4*MiB) && integer(payload,8192*MiB));
    const data=await pack.slice(payload,payload+length).arrayBuffer();
    check(await digest(data)===btoa(String.fromCharCode(...new Uint8Array(footer,0,32))));
    index=decode(data);
  } else {
    folder=new Map();
    for (const file of files) {
      if (file.webkitRelativePath?.split("/").length>2) continue;
      check(!folder.has(file.name));
      folder.set(file.name,file);
    }
    const manifest=folder.get("manifest.json");
    check(manifest && integer(manifest.size,2*MiB));
    index=decode(await manifest.arrayBuffer());
  }
  check(index.version===1 && validText(index.name,120) && validText(index.credit,512) &&
    Array.isArray(index.tiles) && integer(index.tiles.length,8192));
  let offset=0;
  const origin=scene.coordinates?.(0,0);
  const anchor=scene.anchor || {lat:origin.latitude,lon:origin.longitude,ele:0};
  function locate(origin,bounds) {
    const t=project(anchor,origin,bounds);
    if (scene.cells) {
      const {x,z}=scene.project(origin.latitude,origin.longitude);
      const scale=Math.cos(anchor.lat*Math.PI/180)/Math.cos(origin.latitude*Math.PI/180);
      t.left=x+bounds.west*t.sx;t.right=x+bounds.east*t.sx;
      t.sz*=scale;
      t.top=z-bounds.north*t.sz;t.bottom=z-bounds.south*t.sz;
      t.x=x;t.z=z;
    }
    return t;
  }
  const tiles=index.tiles.map((entry,id)=>{
    if (!pack) {
      const mesh=folder.get(id+".mesh"),jpeg=folder.get(id+".jpg");
      check(mesh && jpeg && integer(mesh.size,meshLimit) && integer(jpeg.size,16*MiB));
      offset+=mesh.size+jpeg.size;
      return {id,...locate(entry,{west:-600,east:600,south:-600,north:600}),
        file:new Blob([mesh,jpeg]),meshBytes:mesh.size};
    }
    const {vertices,triangles,jpegBytes,pixels,digest}=entry;
    check(entry.offset===offset && integer(vertices,350000) && vertices>=3 && integer(triangles,500000) &&
      integer(jpegBytes,16*MiB) && integer(pixels,4096**2) && typeof digest==="string" && /^[A-Za-z0-9+/]{43}=$/.test(digest));
    const meshBytes=8+20*vertices+12*triangles;
    offset+=meshBytes+jpegBytes;
    return {id,...locate(entry.origin,entry.bounds),vertices,triangles,digest,pixels,
      file:pack.slice(entry.offset,offset),meshBytes};
  });
  check(offset<=8192*MiB && (!pack || offset===payload));

  // 500 m bins bound the broad phase on long GPX rides.
  const grid=new Map();
  const bin=(x,z)=>Math.floor(x/500)+65536*Math.floor(z/500);
  for (const t of tiles) {
    const k=bin(t.x,t.z);
    if (!grid.has(k)) grid.set(k,[]);
    grid.get(k).push(t);
  }
  function nearby(x,z,radius) {
    const list=[];
    for (let a=-3;a<=3;a++) for (let b=-3;b<=3;b++) {
      const group=grid.get(bin(x,z)+a+65536*b);
      if (group) for (const t of group) if (gap(t,x,z)<=radius) list.push(t);
    }
    return list.sort((a,b)=>gap(a,x,z)-gap(b,x,z) || Math.hypot(x-a.x,z-a.z)-Math.hypot(x-b.x,z-b.z));
  }
  if (scene.cells) return {name:index.name,credit:index.credit,count:tiles.length,nearby};
  let match=false;
  for (let i=0;i<=scene.length;i+=100) {
    if (nearby(scene.route[7*i],scene.route[7*i+2],550).length) {match=true;break;}
  }
  if (!match) throw Error("This map is too far from the GPX.");
  return {name:index.name,credit:index.credit,count:tiles.length,nearby};
}

function jpegSize(data) {
  const view=new DataView(data.buffer,data.byteOffset,data.byteLength);
  check(view.getUint16(0)===0xffd8 && view.getUint16(data.length-2)===0xffd9);
  for (let i=2;i<data.length;) {
    check(data[i++]===255);
    while (data[i]===255) i++;
    const tag=data[i++],len=view.getUint16(i);
    check(len>=2 && i+len<=data.length && tag!==0xda);
    if ([0xc0,0xc1,0xc2].includes(tag)) {
      const w=view.getUint16(i+5),h=view.getUint16(i+3);
      check(len>=8 && integer(w,4096) && integer(h,4096));
      return [w,h];
    }
    i+=len;
  }
  throw Error();
}

// Fit only the immediate road shoulder. The original course controls the
// rider height and physics even where survey and GPX elevations disagree.
function shoulder(route,step=7) {
  const bins=new Map(),key=(x,z)=>Math.floor(x/16)+131072*Math.floor(z/16);
  for (let i=0;i+7<route.length;i+=step) {
    const x=route[i],z=route[i+2];
    const loX=Math.min(x,route[i+7])-12,hiX=Math.max(x,route[i+7])+12;
    const loZ=Math.min(z,route[i+9])-12,hiZ=Math.max(z,route[i+9])+12;
    for(let a=Math.floor(loX/16);a<=Math.floor(hiX/16);a++) {
      for(let b=Math.floor(loZ/16);b<=Math.floor(hiZ/16);b++) {
        const k=a+131072*b;
        if (!bins.has(k)) bins.set(k,[]);
        bins.get(k).push(i);
      }
    }
  }
  function fit(x,y,z) {
    const bucket=bins.get(key(x,z));
    if (!bucket) return y;
    let best=144,h=y;
    for(const p of bucket) {
      const dx=route[p+7]-route[p],dz=route[p+9]-route[p+2];
      const u=x-route[p],v=z-route[p+2];
      const t=Math.max(0,Math.min(1,(dx*u+dz*v)/Math.max(.001,dx*dx+dz*dz)));
      const d=(u-dx*t)**2+(v-dz*t)**2;
      if (d<best) {best=d;h=route[p+1]+(route[p+8]-route[p+1])*t-.18;}
    }
    const t=Math.max(0,(Math.sqrt(best)-5)/7);
    return h+(y-h)*t*t*(3-2*t);
  }
  fit.near=(x,z)=>bins.has(key(x,z));
  return fit;
}

// Bisect long survey edges near the course before fitting the shoulder.
// Shared midpoints preserve the UVs and avoid a crack between adjacent faces.
function fitRoad(points,faces,height,spacing=2) {
  const vertices=new Float32Array(points.length+80000*5);
  const indices=new Uint32Array(faces.length+80000*3);
  vertices.set(points);
  let count=points.length/5,used=0;
  const midpoints=new Map();
  const length=(a,b)=>(vertices[a*5]-vertices[b*5])**2+(vertices[a*5+2]-vertices[b*5+2])**2;
  function split(a,b,c,depth) {
    check(depth<=32 && used<indices.length);
    const ab=length(a,b),bc=length(b,c),ca=length(c,a),max=Math.max(ab,bc,ca);
    if (max>spacing*spacing) {
      const [i,j,k]=max===ab ? [a,b,c] : max===bc ? [b,c,a] : [c,a,b];
      const lerp=(l,t)=>vertices[5*i+l]*(1-t)+vertices[5*j+l]*t;
      const n=Math.min(160,Math.ceil(Math.sqrt(max)/12));
      for(let p=0;p<n;p++) {
        const t=(p+.5)/n;
        if (!height.near(lerp(0,t),lerp(2,t))) continue;
        const edge=Math.min(i,j)*500000+Math.max(i,j);
        let m=midpoints.get(edge);
        if (m===undefined) {
          check(count*5<vertices.length);
          m=count++;
          midpoints.set(edge,m);
          for(let l=0;l<5;l++) vertices[m*5+l]=lerp(l,.5);
        }
        split(i,m,k,depth+1);
        split(m,j,k,depth+1);
        return;
      }
    }
    indices[used++]=a;indices[used++]=b;indices[used++]=c;
  }
  try {
    for (let i=0;i<faces.length;i+=3) split(faces[i],faces[i+1],faces[i+2],0);
  } catch {
    // Dense surveys over many streets can exhaust the subdivision budget.
    // Retry at coarser spacing without dropping the original survey.
    if (spacing<8) return fitRoad(points,faces,height,spacing*2);
    vertices.set(points);
    indices.set(faces);
    count=points.length/5;
    used=faces.length;
  }
  for (let i=0;i<count*5;i+=5) vertices[i+1]=height(vertices[i],vertices[i+1],vertices[i+2]);
  return {vertices:vertices.subarray(0,count*5),indices:indices.subarray(0,used)};
}

export async function decodeTile(tile,height) {
  const data=await tile.file.arrayBuffer();
  if (tile.digest) check(await digest(data)===tile.digest);
  const view=new DataView(data);
  const n=view.getUint32(0,true),m=view.getUint32(4,true);
  check(integer(n,350000) && n>=3 && integer(m,500000) && tile.meshBytes===8+20*n+12*m);
  if (tile.digest) check(tile.vertices===n && tile.triangles===m);
  const vertices=new Float32Array(data,8,5*n),indices=new Uint32Array(data,8+20*n,3*m);
  for (let i=0;i<indices.length;i+=3) {
    const a=indices[i]*5,b=indices[i+1]*5,c=indices[i+2]*5;
    check(Math.max(a,b,c)<5*n);
    const x=vertices[b]-vertices[a],y=vertices[b+1]-vertices[a+1],z=vertices[b+2]-vertices[a+2];
    const u=vertices[c]-vertices[a],v=vertices[c+1]-vertices[a+1],w=vertices[c+2]-vertices[a+2];
    check((y*w-z*v)**2+(z*u-x*w)**2+(x*v-y*u)**2>0);
  }
  let left=Infinity,top=Infinity,right=-Infinity,bottom=-Infinity;
  for (let i=0;i<vertices.length;i+=5) {
    const e=vertices[i],north=vertices[i+1],up=vertices[i+2];
    check(Math.abs(e)<=600 && Math.abs(north)<=600 && Math.abs(up)<=1000 &&
      between(vertices[i+3],0,1) && between(vertices[i+4],0,1));
    const x=tile.x+e*tile.sx,z=tile.z-north*tile.sz;
    left=Math.min(left,x);right=Math.max(right,x);top=Math.min(top,z);bottom=Math.max(bottom,z);
    vertices[i]=x;vertices[i+1]=tile.y+up;vertices[i+2]=z;
  }
  const fitted=fitRoad(vertices,indices,height);
  const [w,h]=jpegSize(new Uint8Array(data,tile.meshBytes));
  if (tile.digest) check(tile.pixels===w*h);
  const image=await createImageBitmap(tile.file.slice(tile.meshBytes,undefined,"image/jpeg"));
  if (image.width!==w || image.height!==h) { image.close(); throw Error(); }
  return {...fitted,image,bounds:{left,right,top,bottom},pixels:w*h,triangles:fitted.indices.length/3};
}

if (typeof DedicatedWorkerGlobalScope!=="undefined" && self instanceof DedicatedWorkerGlobalScope) {
  let height;
  self.onmessage=async({data})=>{
    if (data.route) {height=shoulder(data.route);return;}
    try {
      const result=await decodeTile(data,data.streets ? shoulder(data.streets,14) : height);
      self.postMessage(result,[result.vertices.buffer,result.indices.buffer,result.image]);
    } catch {self.postMessage({failed:true});}
  };
}

// One decode at a time, then transfer geometry and the bitmap directly to
// the renderer. Bound all three costs independently for dense city scans.
export function photoLayer(gl,scene) {
  const worker=new Worker(new URL("./photos.js",import.meta.url),{type:"module"});
  if (!scene.cells) worker.postMessage({route:scene.route});
  const resident=new Map(),bad=new Set();
  let active,stopped=false,queue=[],revision=0,lastX=Infinity,lastZ=Infinity;
  const terrain=new Set();
  const intersects=(c,t)=>c.x<t.right+16 && c.x+scene.width>t.left-16 &&
    c.z<t.bottom+16 && c.z+scene.width>t.top-16;
  function release(tile) {
    const mesh=resident.get(tile);
    if (!mesh) return;
    gl.deleteVertexArray(mesh.vao);
    gl.deleteBuffer(mesh.buffer);
    gl.deleteBuffer(mesh.elements);
    gl.deleteTexture(mesh.texture);
    resident.delete(tile);
    revision++;
  }
  function next() {
    if (active || stopped) return;
    active=queue.find(t=>!resident.has(t) && !bad.has(t));
    if (!active) return;
    if (!scene.cells) { worker.postMessage(active); return; }
    // Clip the road index to the incoming survey patch. Atlas paths are
    // independent segments, so no artificial connector may cross a block.
    const roads=[];
    for (const cell of scene.cells.values()) {
      if (!intersects(cell,active)) continue;
      for (const [a,b,c,d] of cell.paths) {
        if (cell.x+Math.max(a,c)<active.left-16 || cell.x+Math.min(a,c)>active.right+16 ||
            cell.z+Math.max(b,d)<active.top-16 || cell.z+Math.min(b,d)>active.bottom+16) continue;
        const n=Math.ceil(Math.hypot(c-a,d-b)/6);
        for (let i=0;i<n;i++) {
          const x=a+(c-a)*i/n,z=b+(d-b)*i/n,u=a+(c-a)*(i+1)/n,v=b+(d-b)*(i+1)/n;
          roads.push(x+cell.x,cell.elevation(x,z),z+cell.z,0,0,0,0,u+cell.x,cell.elevation(u,v),v+cell.z,0,0,0,0);
        }
      }
    }
    active.refit=false;
    const streets=new Float32Array(roads);
    worker.postMessage({...active,streets},[streets.buffer]);
  }
  function refresh(x,z) {
    lastX=x;lastZ=z;
    let pixels=0,triangles=0,bytes=0;
    queue=[];
    for (const tile of scene.photos.nearby(x,z,240)) {
      if (bad.has(tile)) continue;
      if (scene.cells && !Array.from(scene.cells.values()).some(c=>c.x<tile.right && c.x+scene.width>tile.left &&
          c.z<tile.bottom && c.z+scene.width>tile.top)) continue;
      const p=tile.pixels || 4096**2,t=tile.cost || (tile.triangles || 500000)+80000;
      if (pixels+p>24*1024**2 || triangles+t>1200000 || bytes+tile.meshBytes+2560000>96*MiB) continue;
      pixels+=p;triangles+=t;bytes+=tile.meshBytes+2560000;
      queue.push(tile);
      if (queue.length===32) break;
    }
    for (const tile of resident.keys()) if (!queue.includes(tile)) release(tile);
    next();
  }
  worker.onerror=()=>{stopped=true;active=null;};
  worker.onmessage=({data})=>{
    if (stopped) {data.image?.close();return;}
    const tile=active;
    active=null;
    try {
      check(!data.failed);
      Object.assign(tile,data.bounds,{pixels:data.pixels,cost:data.triangles});
      if (tile.refit || !queue.includes(tile) || gap(tile,lastX,lastZ)>240) return;
      const mesh={vao:gl.createVertexArray(),buffer:gl.createBuffer(),elements:gl.createBuffer(),
        texture:gl.createTexture(),count:data.indices.length};
      resident.set(tile,mesh);
      gl.bindVertexArray(mesh.vao);
      gl.bindBuffer(gl.ARRAY_BUFFER,mesh.buffer);
      gl.bufferData(gl.ARRAY_BUFFER,data.vertices,gl.STATIC_DRAW);
      gl.vertexAttribPointer(0,3,gl.FLOAT,false,20,0);
      gl.vertexAttribPointer(1,2,gl.FLOAT,false,20,12);
      gl.enableVertexAttribArray(0);gl.enableVertexAttribArray(1);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER,mesh.elements);
      gl.bufferData(gl.ELEMENT_ARRAY_BUFFER,data.indices,gl.STATIC_DRAW);
      gl.bindTexture(gl.TEXTURE_2D,mesh.texture);
      gl.texImage2D(gl.TEXTURE_2D,0,gl.RGBA,gl.RGBA,gl.UNSIGNED_BYTE,data.image);
      for (const axis of [gl.TEXTURE_WRAP_S,gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D,axis,gl.CLAMP_TO_EDGE);
      gl.texParameteri(gl.TEXTURE_2D,gl.TEXTURE_MIN_FILTER,gl.LINEAR_MIPMAP_LINEAR);
      gl.generateMipmap(gl.TEXTURE_2D);
      check(gl.getError()===gl.NO_ERROR);
      revision++;
    } catch {release(tile);bad.add(tile);}
    finally {
      data.image?.close();
      if (tile.digest && !data.failed) next();
      else refresh(lastX,lastZ);
    }
  };
  return {
    prepare(x,z) {
      // A survey can straddle two Atlas cells. When the second street
      // network arrives, fit only patches that overlap the newly loaded cell.
      let changed=false;
      if (scene.cells) {
        for (const cell of terrain) if (!scene.cells.has(cell.i+","+cell.j)) terrain.delete(cell);
        for (const cell of scene.cells.values()) {
          if (terrain.has(cell)) continue;
          terrain.add(cell);
          changed=true;
          for (const tile of resident.keys()) if (intersects(cell,tile)) release(tile);
          if (active && intersects(cell,active)) active.refit=true;
        }
      }
      if (changed || Math.hypot(x-lastX,z-lastZ)>15) refresh(x,z);
      return revision;
    },
    clip(areas,count) {
      const bounds=[];
      for (const t of resident.keys()) bounds.push(t.left,t.top,t.right,t.bottom);
      if (bounds.length) gl.uniform4fv(areas,bounds);
      gl.uniform1i(count,resident.size);
    },
    covered(x,y,z) {
      for (const t of resident.keys()) if (gap(t,x,z)<2) return true;
      return false;
    },
    paint() {
      for (const mesh of resident.values()) {
        gl.bindTexture(gl.TEXTURE_2D,mesh.texture);
        gl.bindVertexArray(mesh.vao);
        gl.drawElements(gl.TRIANGLES,mesh.count,gl.UNSIGNED_INT,0);
      }
    },
    get busy() {return !!active;},
    get label() {
      if (stopped) return "3D map unavailable";
      const text=resident.size ? "3D map · "+resident.size+(resident.size===1?" tile":" tiles") : active ? "Loading 3D map…" : "Outside 3D coverage";
      return bad.size ? text+" · "+bad.size+" unreadable" : text;
    },
    dispose() {
      stopped=true;
      worker.terminate();
      for (const tile of resident.keys()) release(tile);
    }
  };
}
