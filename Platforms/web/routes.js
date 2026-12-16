// Match the native and Companion track selection and directional fingerprint.
// XML metadata and coordinates are not sent to multiplayer.
export async function readTrack(text, name) {
  const invalid = () => { throw Error("Choose a continuous GPX track or route between 20 m and 500 km."); };
  if (text.length > 8*1024*1024 || /<!DOCTYPE/i.test(text)) invalid();
  const root = new DOMParser().parseFromString(text,"application/xml").documentElement;
  if (root.localName !== "gpx") invalid();
  const children = (node,key) => Array.from(node.children).filter(c => c.localName === key);
  let best = [], meters = 0, count = 0;
  for (const kind of ["trk","rte"]) {
    if (meters >= 20) break;
    for (const line of children(root,kind)) {
      let segment = [], length = 0;
      const flush = () => {
        if (length > meters) { best = segment; meters = length; }
        segment = []; length = 0;
      };
      for (const section of kind === "trk" ? children(line,"trkseg") : [line]) {
        let start = true;
        for (const point of children(section,kind+"pt")) {
          if (++count > 250000) invalid();
          const field = key => Number(point.getAttribute(key)?.trim() || NaN);
          const lat = field("lat"), lon = field("lon");
          if (!(Math.abs(lat)<=90 && Math.abs(lon)<=180)) invalid();
          const height = Number(children(point,"ele")[0]?.textContent.trim() || NaN);
          const ele = height>=-500 && height<=9000 ? height : null;
          const prev = segment.at(-1);
          if (prev) {
            const rad = Math.PI/180;
            const h = Math.sin((lat-prev.lat)*rad/2)**2 + Math.cos(lat*rad)*Math.cos(prev.lat*rad)*Math.sin((lon-prev.lon)*rad/2)**2;
            const step = 12742017.6*Math.asin(Math.sqrt(Math.min(1,h)));
            if (step < .25) { prev.ele ??= ele; start = false; continue; }
            if (kind==="trk" && ((start && step>15) || (segment.length>2 && step>5000 && step>40*length/(segment.length-1)))) flush();
            else length += step;
          }
          segment.push({lat,lon,ele,d:length});
          start = false;
        }
      }
      flush();
    }
  }
  if (meters < 20 || meters > 500000) invalid();
  const data = new DataView(new ArrayBuffer(best.length*12));
  const round = x => Math.sign(x)*Math.round(Math.abs(x));
  best.forEach(({lat,lon,ele},i) => {
    data.setInt32(12*i,round(lat*1e7),true);
    data.setInt32(12*i+4,round(lon*1e7),true);
    data.setInt32(12*i+8,ele===null ? -2147483648 : round(ele*1000),true);
  });
  const digest = new Uint8Array(await crypto.subtle.digest("SHA-256",data));
  const id = "gpx-"+Array.from(digest.slice(0,16), n=>n.toString(16).padStart(2,"0")).join("");
  return buildTrack(best,Math.round(meters),id,name.slice(0,80) || "GPX ride");
}

// Metre samples use the same seven floats as the Swift world exporter.
export function buildTrack(points,length,id,name) {
  const route = new Float32Array(7*(length+1));
  let i = 1, x = 0, z = 0, climb = 0;
  let height = points.find(p=>p.ele!==null)?.ele ?? 0;
  for (const p of points) {
    p.ele ??= height;
    climb += Math.max(0,p.ele-height);
    height = p.ele;
  }
  const span = (a,b) => Math.atan2(((b.lon-a.lon+540)%360-180)*Math.cos((a.lat+b.lat)*Math.PI/360),b.lat-a.lat);
  for (let d=0; d<=length; d++) {
    while (i<points.length-1 && d>points[i].d) i++;
    const a=points[i-1], b=points[i];
    const y = a.ele+(b.ele-a.ele)*Math.min(1,(d-a.d)/(b.d-a.d));
    const angle = span(a,b);
    route[7*d]=x;
    route[7*d+1]=y-points[0].ele;
    route[7*d+2]=z;
    x+=Math.sin(angle); z-=Math.cos(angle);
  }
  for (let d=0; d<=length; d++) {
    const a=Math.max(0,d-4), b=Math.min(length,d+4);
    const diff = k => route[7*b+k]-route[7*a+k];
    const horizontal = Math.hypot(diff(0),diff(2));
    const grade = Math.max(-35,Math.min(35,100*diff(1)/(b-a)));
    route[7*d+3]=horizontal>.1 ? diff(0)/horizontal : 0;
    route[7*d+4]=grade/100;
    route[7*d+5]=horizontal>.1 ? diff(2)/horizontal : -1;
    route[7*d+6]=grade;
  }
  const world = {id,name,length,ascent:Math.round(climb),track:true};
  return {world,route,length,vertices:new Uint8Array(),block:index=>roadBlock(route,length,index)};
}

// Build only visible low-poly terrain. Colors and normals use OB03 packing.
function geometry() {
  const words = [];
  const float = new Float32Array(1), bits = new Uint32Array(float.buffer);
  const number = x => { float[0]=x; return bits[0]; };
  function face(a,b,c,d,rgb,normal=0x007f00) {
    for (const p of [a,b,c,a,c,d]) words.push(number(p[0]),number(p[1]),number(p[2]),rgb,normal);
  }
  function box(x,y,z,w,h,l,color) {
    const corners = dy => [[x-w,y+dy,z-l],[x+w,y+dy,z-l],[x+w,y+dy,z+l],[x-w,y+dy,z+l]];
    const low=corners(0),high=corners(h);
    face(...high,color);
    for (let i=0;i<4;i++) {
      const j=(i+1)%4;
      face(low[i],low[j],high[j],high[i],color,[0x810000,0x7f,0x7f0000,0x81][i]);
    }
  }
  function tree(x,y,z,height=5,broad=false) {
    const h=height/5;
    box(x,y,z,.11*h,2.4*h,.11*h,0x80563b);
    const layers=broad ? [[1.8,1.1],[2.5,1.7],[3.75,1.44],[4.8,.65],[5,0]] :
      [[1,1.36],[2.5,.75],[2.52,1.1],[3.7,.45],[3.72,.75],[5.6,0]];
    const shades=broad ? [0x357b57,0x459460,0x68a954,0x88bf63] :
      [0x1d6959,0x1a5c51,0x297965,0x206956,0x3e906b];
    const v=(i,j)=>{
      const [dy,r]=layers[j], a=i*Math.PI/4;
      return [x+Math.sin(a)*r*h,y+dy*h,z+Math.cos(a)*r*h];
    };
    for(let i=0;i<8;i++) for(let j=0;j<layers.length-1;j++){
      const a=(i+.5)*Math.PI/4;
      const normal=(Math.round(100*Math.sin(a))&255)|(55<<8)|((Math.round(100*Math.cos(a))&255)<<16);
      face(v(i,j),v(i+1,j),v(i+1,j+1),v(i,j+1),shades[j],normal);
    }
  }
  return {face,box,tree,bytes:()=>new Uint8Array(new Uint32Array(words).buffer)};
}
function roadBlock(route,length,index) {
  const {face,tree,bytes}=geometry();
  const point=(d,lane,y=0) => {
    const at = Math.max(0,Math.min(length,d));
    const get = k=>route[at*7+k];
    return [get(0)-lane*get(5)+(d-at)*get(3),get(1)+y,get(2)+lane*get(3)+(d-at)*get(5)];
  };
  for (let d=index*100;d<index*100+100;d+=2) {
    const strip=(a,b,h,color)=>face(point(d,a,h),point(d,b,h),point(d+2,b,h),point(d+2,a,h),color);
    strip(-5,2,0,0x555966);
    strip(-5,-4.86,.02,0xfffcde);
    strip(1.86,2,.02,0xfffcde);
    if (d%6===0) strip(-1.55,-1.45,.02,0xfffcde);
    for (const side of [-1,1]) {
      strip(-1.5+side*3.5,side*90,-.025,0x84b868);
      if (d%18===0) {
        const [x,y,z] = point(d,side*(8+3*Math.sin(d)));
        tree(x,y,z,5.5+2*Math.cos(d*.21),side===1);
        tree(x+side*7,y,z,7+2*Math.sin(d),false);
        if (d%36===0) tree(x+side*11,y,z+6,10,true);
      }
    }
  }
  return bytes();
}

export function vehicleMesh() {
  const {box,bytes}=geometry();
  box(0,.28,0,.91,.72,2.12,0x387fb8);
  box(0,1,-.1,.76,.53,1.18,0x27405a);
  box(0,1.53,-.1,.77,.07,1.21,0x529cca);
  for (const side of [-1,1]) {
    for (const front of [-1,1]) box(side*.84,0,front*1.36,.13,.61,.32,0x242936);
    box(side*.63,.68,2.13,.21,.17,.02,0xff3d29);
  }
  return bytes();
}

// An offline open district. Stream square tiles around the rider, independent
// of distance travelled. Each 80 m grid intersection has four exits.
export function district() {
  const length = 1000;
  const route = new Float32Array(7*(length+1));
  route[5]=-1;
  return {world:{id:"roam",name:"Free roam",length,roam:true}, length, route, vertices:new Uint8Array()};
}
export function districtTile(cx,cz) {
  const {box,face,tree,bytes}=geometry();
  for (let i=-2;i<=2;i++) for (let j=-2;j<=2;j++) {
    const x=(cx+i)*80, z=(cz+j)*80;
    const rect=(a,b,w,l,h,col)=>face([a,h,b],[a+w,h,b],[a+w,h,b+l],[a,h,b+l],col);
    rect(x-5,z-5,80,80,0,0x515965);
    rect(x+5,z+5,70,70,.02,0xb7bbb4);
    rect(x+8,z+8,64,64,.04,0x85bb6e);
    for (let k=8;k<73;k+=6) {
      rect(x-.08,z+k,.16,3,.02,0xfff8cf);
      rect(x+k,z-.08,3,.16,.02,0xfff8cf);
    }
    for (let k=0;k<8;k++) {
      rect(x-4+k,z+5.25,.55,2,.022,0xdedbc8);
      rect(x+5.25,z-4+k,2,.55,.022,0xdedbc8);
    }
    for (const step of [14,29,51,66]) {
      tree(x+7,0,z+step,5+Math.cos(step)*1.3,true);
      tree(x+step,0,z+73,5.6,true);
      tree(x+73,0,z+step,5.2,true);
      tree(x+step,0,z+7,6,true);
    }
    for (const side of [1,-1]) {
      const px=x+side*5.7,pz=z+side*9;
      box(px,0,pz,.08,5,.08,0x354355);
      box(px-side*.7,5,pz,.76,.07,.07,0x354355);
      box(px-side*1.35,4.9,pz,.42,.09,.19,0xffe6af);
    }
    const colors=[0xf1bc88,0xe29d82,0xdedbc3,0x97bdd2];
    for (let a=0;a<3;a++) for (let b=0;b<3;b++) {
      const v=Math.floor(Math.abs(Math.sin(x+z*13+a*7+b*42)*217));
      const h=5+v%14,px=x+19+21*a,pz=z+19+21*b;
      box(px,0,pz,8,h,8,colors[v%4]);
      box(px,h,pz,8.3,.3,8.3,0x48586e);
      for (let y=1.5;y<h-1;y+=3) {
        for (const offset of [-6,-3,0,3,6]) {
          const glass=(v+offset+Math.floor(y))%5 ? 0x435972 : 0xb9e3ed;
          const lo=offset-1,hi=offset+1;
          for (const side of [-8.04,8.04]) {
            if (a===0 && side<0 || a===2 && side>0)
              face([px+side,y,pz+lo],[px+side,y,pz+hi],[px+side,y+1.6,pz+hi],[px+side,y+1.6,pz+lo],glass,0x7f);
            if (b===0 && side<0 || b===2 && side>0)
              face([px+lo,y,pz+side],[px+hi,y,pz+side],[px+hi,y+1.6,pz+side],[px+lo,y+1.6,pz+side],glass,0x7f0000);
          }
        }
      }
      if (a!==1) {
        const side=a===0?-1:1;
        box(px+side*8.15,.05,pz,.2,2.8,1.3,0x273b4b);
        box(px+side*8.5,3,pz,1,.19,3.8,v%2?0xc55335:0x287169);
      }
    }
  }
  return bytes();
}

// ATG2 delta coding uses the same fixed-point lanes as AtlasGeometry.swift.
export function atlasJSON(bytes) {
  const limit=8<<20;
  const fail=()=>{throw Error("Invalid Atlas geometry");};
  if (bytes.length>limit) fail();
  const decoder=new TextDecoder("utf8",{fatal:true});
  if (decoder.decode(bytes.subarray(0,4))!=="ATG2") return JSON.parse(decoder.decode(bytes));
  const end=8+new DataView(bytes.buffer,bytes.byteOffset,bytes.byteLength).getUint32(4,true);
  if (end>bytes.length) fail();
  const lanes=[0,0,1,3,6,10,12,16,20], previous=Array(20).fill(0);
  const scales=[100,1e7,1e7,1,1,1,1e7,1e7,10,10,1e7,1e7,1e7,1e7,10,10,1e7,1e7,10,10];
  let cursor=end, total=0;
  const text=decoder.decode(bytes.subarray(8,end)).replace(/[\x01-\x07]/g,token=>{
    const tag=token.charCodeAt(0), tuple=[];
    for (let lane=lanes[tag];lane<lanes[tag+1];lane++) {
      let code=0;
      for (let shift=0;;shift+=7) {
        if (shift>=35 || cursor>=bytes.length) fail();
        const b=bytes[cursor++];
        code+=(b&127)*2**shift;
        if (b<128) break;
      }
      let n=previous[lane]+=code%2 ? -(code+1)/2 : code/2;
      if (Math.abs(n)>1e8) fail();
      if (tag>=5 && tuple.length<2) {
        if (n<0 || n>(tag===6?4096:8192)) fail();
        const scaled=n*(tag===6?1e7:1e6)/4096;
        n=(scaled%1===.5 ? Math.round(scaled/2)*2 : Math.round(scaled))*(tag===6?1:5);
      }
      tuple.push(n/scales[lane]);
    }
    const result=JSON.stringify(tag===1 ? tuple[0] : tuple);
    total+=result.length-1;
    if (total+end-8>limit) fail();
    return result;
  });
  if (cursor!==bytes.length) fail();
  return JSON.parse(text);
}
async function unpack(response) {
  const source=new Uint8Array(await response.arrayBuffer());
  if (source.byteLength>2<<20) throw Error();
  const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",source));
  const hex=Array.from(digest,n=>n.toString(16).padStart(2,"0")).join("");
  if (response.headers.get("X-Atlas-SHA256")!==hex) throw Error();
  const reader=new Blob([source]).stream().pipeThrough(new DecompressionStream("deflate-raw")).getReader();
  const bytes=new Uint8Array(8<<20);
  let length=0;
  try {
    for (;;) {
      const {value,done}=await reader.read();
      if (done) return atlasJSON(bytes.subarray(0,length));
      bytes.set(value,length);
      length+=value.byteLength;
    }
  } finally { await reader.cancel(); }
}

export async function streetScene(lat,lon,fetchMap) {
  const rad=lat*Math.PI/180;
  const east=(lon+180)/360*16384, south=(1-Math.asinh(Math.tan(rad))/Math.PI)*8192;
  const x=Math.floor(east),y=Math.floor(south);
  const width=40075016.686*Math.cos(rad)/16384;
  const response=await fetchMap("atlas-tiles/"+x+"/"+y);
  let atlas;
  if (response.ok) atlas=await unpack(response);
  else if (response.status===404) {
    const reviewed=await fetchMap("maps/game/"+x+"/"+y);
    if (!reviewed.ok) throw Error();
    atlas={version:1,tile:await reviewed.json()};
  } else throw Error();
  const {tile,ways=[],trees=[],credits=[]}=atlas;
  if (atlas.version!==1 || tile.version!==1 || tile.x!==x || tile.y!==y || tile.style!=="game" ||
      !Array.isArray(tile.objects) || tile.objects.length>4000 || ways.length>5000 || trees.length>20000 ||
      tile.heights.length!==4225 || !tile.heights.every(v=>Number.isFinite(v) && v>=-600 && v<=9200) ||
      !tile.credit || credits.length>4) throw Error();
  const ground=(u,v)=>{
    const a=Math.max(0,Math.min(64,u*64)),b=Math.max(0,Math.min(64,v*64));
    const i=Math.min(63,Math.floor(a)),j=Math.min(63,Math.floor(b));
    const line=k=>tile.heights[65*k+i]*(1-a+i)+tile.heights[65*k+i+1]*(a-i);
    return line(j)*(1-b+j)+line(j+1)*(b-j);
  };
  const scene=district();
  scene.world.id="streets-"+x+"-"+y;
  scene.world.name="Atlas streets";
  scene.world.credit=[...new Set([tile.credit,...credits])].join(" · ");
  const {face,tree,bytes}=geometry();
  const point=(u,v,h=0)=>[u*width,ground(u,v)+h,v*width];
  const valid=p=>Array.isArray(p) && p.length>=2 && p.slice(0,2).every(t=>Number.isFinite(t)&&t>=0&&t<=1);
  for (let a=0;a<64;a++) for (let b=0;b<64;b++) {
    const corner=(i,j)=>point((a+i)/64,(b+j)/64);
    face(corner(0,0),corner(1,0),corner(1,1),corner(0,1),0x92b679);
  }
  let nearest=Infinity, start, budget=65000;
  const streets=[],walls=[];
  function road(path,size) {
    if (!Number.isFinite(size) || size<=0 || size>25 || !path.every(valid)) throw Error();
    for (let i=1;i<path.length && budget>0;i++) {
      const [a,b]=path[i-1],[c,d]=path[i];
      const length=Math.hypot(c-a,d-b);
      if (!length) continue;
      const dx=(c-a)/length,dz=(d-b)/length;
      const project=(u,v)=>Math.max(0,Math.min(length,(u-a)*dx+(v-b)*dz));
      const distance=(u,v,t=project(u,v))=>Math.hypot(u-a-dx*t,v-b-dz*t)*width;
      const gap=distance(east-x,south-y);
      if (gap<nearest) {
        nearest=gap;
        const t=project(east-x,south-y);
        start={x:(a+dx*t)*width,z:(b+dz*t)*width,angle:Math.atan2(dx,-dz)};
      }
      streets.push((u,v)=>distance(u,v)<size/2+1);
      const edge=(t,k)=>point(a+dx*t-dz*k*size/width,b+dz*t+dx*k*size/width,.12);
      const steps=Math.ceil(length*width/6);
      for (let n=0;n<steps && budget-->0;n++) {
        const lo=length*n/steps,hi=length*(n+1)/steps;
        face(edge(lo,-.5),edge(lo,.5),edge(hi,.5),edge(hi,-.5),0x565968);
      }
    }
  }
  for (const [kind,size,path] of ways) if (!["wall","fence","hedge"].includes(kind)) road(path,size);
  for (const {kind,points,height,color} of tile.objects) {
    if (points.length>256 || !points.every(valid)) throw Error();
    if (["road","cycleway","path"].includes(kind)) road(points,kind==="road"?6:3);
    if (kind==="building" && height>=1 && height<=1000 && points.length>=3) {
      const roof=points.map(([u,v])=>point(u,v,height));
      const paint=/^#[0-9a-f]{6}$/i.test(color)?parseInt(color.slice(1),16):0xdeb799;
      for (let i=0;i<points.length && budget-->0;i++) {
        const j=(i+1)%points.length;
        face(point(...points[i]),point(...points[j]),roof[j],roof[i],paint,0x00007f);
        if (i>0 && j!==0) face(roof[0],roof[i],roof[j],roof[j],0x725759);
      }
      walls.push(points);
    }
  }
  if (!start) throw Error();
  for (const tree of trees.slice(0,1200)) {
    const [u,v,h,w]=tree;
    if (!valid(tree) || !(h>0 && h<=85 && w>0 && w<=32)) continue;
    const [px,py,pz]=point(u,v);
    box(px,py,pz,.18,h*.6,.18,0x705037);
    box(px,py+h*.35,pz,w*.4,h*.65,w*.4,0x467c4b);
  }
  scene.start=start;
  scene.terrain=bytes();
  scene.elevation=(px,pz)=>ground(px/width,pz/width)+.16;
  scene.passable=(px,pz)=>{
    const u=px/width,v=pz/width;
    if (u<=0 || v<=0 || u>=1 || v>=1) return false;
    if (streets.some(on=>on(u,v))) return true;
    return !walls.some(ring=>{
      let inside=false;
      for (let i=0,j=ring.length-1;i<ring.length;j=i++) {
        const [a,b]=ring[i],[c,d]=ring[j];
        if ((b>v)!==(d>v) && u<(c-a)*(v-b)/(d-b)+a) inside=!inside;
      }
      return inside;
    });
  };
  return scene;
}
