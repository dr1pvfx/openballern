// Match the native and Companion track selection and directional fingerprint.
// The GPX file stays local. Signed-in rides share the current virtual position.
export async function readTrack(text, name) {
  const invalid = () => { throw Error("Choose a continuous GPX track or route between 20 m and 500 km."); };
  if (text.length > 32*1024*1024 || /<!DOCTYPE/i.test(text)) invalid();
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
  async function fingerprint(input) {
    const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",input));
    return "gpx-"+Array.from(digest.slice(0,16),n=>n.toString(16).padStart(2,"0")).join("");
  }
  // Reverse the original fixes before interpolation, including missing elevation sentinels.
  const forward=await fingerprint(data);
  const bytes=new Uint8Array(data.buffer), reverse=new Uint8Array(bytes.length);
  for (let i=0;i<bytes.length;i+=12) reverse.set(bytes.subarray(i,i+12),bytes.length-i-12);
  const backward=await fingerprint(reverse);
  const roundTrip=id=>fingerprint(new TextEncoder().encode("return-v1/"+id.slice(4)));
  const scene=buildTrack(best,Math.round(meters),forward,name.slice(0,80) || "GPX ride");
  scene.ids=[forward,backward,await roundTrip(forward),await roundTrip(backward)];
  return scene;
}

// Metre samples use the same seven floats as the Swift world exporter.
export function buildTrack(points,length,id,name) {
  const route = new Float32Array(7*(length+1));
  let i = 1, climb = 0;
  let height = points.find(p=>p.ele!==null)?.ele ?? 0;
  for (const p of points) {
    p.ele ??= height;
    climb += Math.max(0,p.ele-height);
    height = p.ele;
  }
  const anchor=points[0], north=6371008.8*Math.PI/180, east=north*Math.cos(anchor.lat*Math.PI/180);
  let longitude=0;
  for (let j=0;j<points.length;j++) {
    if (j) longitude+=(points[j].lon-points[j-1].lon+540)%360-180;
    points[j].x=longitude*east;
    points[j].z=(anchor.lat-points[j].lat)*north;
  }
  for (let d=0; d<=length; d++) {
    while (i<points.length-1 && d>points[i].d) i++;
    const a=points[i-1], b=points[i];
    const t=Math.min(1,(d-a.d)/(b.d-a.d));
    route[7*d]=a.x+(b.x-a.x)*t;
    route[7*d+1]=a.ele+(b.ele-a.ele)*t-anchor.ele;
    route[7*d+2]=a.z+(b.z-a.z)*t;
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
  const coordinates=(x,z)=>({latitude:anchor.lat-z/north,longitude:((anchor.lon+x/east+180)%360+360)%360-180});
  const project=(lat,lon)=>({x:((lon-anchor.lon+540)%360-180)*east,z:(anchor.lat-lat)*north});
  const loop=Math.hypot(route[7*length],route[7*length+2])<=Math.min(50,length*.1);
  const descent=Math.max(0,climb-height+anchor.ele);
  return {world,route,length,anchor,coordinates,project,loop,descent,climb,vertices:new Uint8Array(),
    block:(index,map)=>roadBlock(route,length,index,false,map)};
}

// Keep the coordinate origin fixed when reversing a route.
export function routeVariant(source,reverse,returning) {
  returning=returning && !source.loop;
  if (!reverse && !returning) return source;
  const end=source.length, turn=5, lane=1.48;
  const length=returning ? 2*end+turn : end;
  const route=new Float32Array(7*(length+1));
  for (let d=0;d<=end;d++) {
    const i=7*(reverse ? end-d : d), j=7*d;
    for (let k=0;k<7;k++) route[j+k]=source.route[i+k]*(reverse && k>=3 ? -1 : 1);
    if (!returning) continue;
    const back=7*(length-d);
    route[back]=route[j]+2*lane*route[j+5];
    route[back+1]=route[j+1];
    route[back+2]=route[j+2]-2*lane*route[j+3];
    for (let k=3;k<7;k++) route[back+k]=-route[j+k];
  }
  if (returning) {
    const i=7*end, fx=route[i+3], fz=route[i+5];
    for (let d=1;d<turn;d++) {
      const s=Math.sin(Math.PI*d/turn), c=Math.cos(Math.PI*d/turn);
      route.set([route[i]+lane*(fx*s+fz*(1-c)),route[i+1],route[i+2]+lane*(fz*s-fx*(1-c)),
        fx*c+fz*s,0,fz*c-fx*s,0],i+7*d);
    }
  }
  const id=source.ids[Number(reverse)+2*Number(returning)];
  const name=source.world.name+(reverse ? " · Reverse" : "")+(returning ? " · Out & back" : "");
  const ascent=Math.round(returning ? source.climb+source.descent : reverse ? source.descent : source.climb);
  const start=source.coordinates(route[0],route[2]);
  const gate=Math.floor(end/100);
  return {...source,source,reverse,returning,length,route,world:{...source.world,id,name,ascent,length},
    startGPS:{lat:start.latitude,lon:start.longitude},turnAt:returning ? end : null,
    block:(index,map)=>roadBlock(route,end,returning && index>gate ? 2*gate-index : index,returning,map)};
}

// Build only visible low-poly terrain. Colors and normals use OB03 packing.
function geometry() {
  let words = new Uint32Array(8192), used=0;
  const float = new Float32Array(1), bits = new Uint32Array(float.buffer);
  const number = x => { float[0]=x; return bits[0]; };
  function face(a,b,c,d,rgb,normal=0x007f00) {
    if (used+30>words.length) {
      const larger=new Uint32Array(words.length*2);
      larger.set(words);
      words=larger;
    }
    for (const p of [a,b,c,a,c,d]) {
      words[used++]=number(p[0]); words[used++]=number(p[1]); words[used++]=number(p[2]);
      words[used++]=rgb; words[used++]=normal;
    }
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
  return {face,box,tree,bytes:()=>new Uint8Array(words.buffer,0,used*4)};
}
function roadBlock(route,length,index,returning=false,map) {
  const mesh=geometry(), {face,tree,bytes}=mesh;
  map?.draw?.(mesh);
  const point=(d,lane,y=0) => {
    const at = Math.max(0,Math.min(length,d));
    const get = k=>route[at*7+k];
    return [get(0)-lane*get(5)+(d-at)*get(3),get(1)+y,get(2)+lane*get(3)+(d-at)*get(5)];
  };
  for (let d=index*100;d<index*100+100;d+=2) {
    const strip=(a,b,h,color)=>face(point(d,a,h),point(d,b,h),point(d+2,b,h),point(d+2,a,h),color);
    if (returning && d===length-length%2) {
      for (let k=0;k<14;k++) strip(-5+k*.5,-4.5+k*.5,.035,k%2 ? 0xffffff : 0x191f30);
    }
    strip(-5,2,0,0x555966);
    strip(-5,-4.86,.02,0xfffcde);
    strip(1.86,2,.02,0xfffcde);
    if (d%6===0) strip(-1.55,-1.45,.02,0xfffcde);
    const mapped=map?.contains(point(d,0));
    for (const side of [-1,1]) {
      const verge=-1.5+side*3.5;
      if (mapped) {
        const edge=verge+side*1.5;
        face(point(d,verge),point(d,edge,-.45),point(d+2,edge,-.45),point(d+2,verge),0x84b868);
      } else strip(verge,side*90,-.025,0x84b868);
      if (!mapped && d%18===0) {
        const [x,y,z] = point(d,side*(8+3*Math.sin(d)));
        tree(x,y,z,5.5+2*Math.cos(d*.21),side===1);
        tree(x+side*7,y,z,7+2*Math.sin(d),false);
        if (d%36===0) tree(x+side*11,y,z+6,10,true);
      }
    }
  }
  return bytes();
}

export function scooterMesh() {
  const {box,bytes}=geometry();
  box(0,.11,0,.085,.075,.46,0x55ceab);
  for (const z of [-.47,.47]) box(0,0,z,.035,.23,.112,0x191f30);
  box(0,.15,-.44,.032,.91,.032,0x229173);
  box(0,1.05,-.44,.28,.05,.035,0x252b37);
  box(0,.2,.44,.08,.04,.05,0xff3d29);
  return bytes();
}
export function vehicleMesh(broken=false) {
  const {box,bytes}=geometry();
  box(0,.28,0,.91,.72,2.12,0x387fb8);
  box(0,1,-.1,.76,.53,1.18,0x27405a);
  box(0,1.53,-.1,.77,.07,1.21,0x529cca);
  for (const side of [-1,1]) {
    for (const front of [-1,1]) box(side*.84,0,front*1.36,.13,.61,.32,0x242936);
    box(side*.63,.68,2.13,.21,.17,.02,0xff3d29);
    if (!broken || side>0) box(side*.96,1.04,-.85,.14,.12,.08,0x273753);
  }
  return bytes();
}

// An offline open district. Stream square tiles around the rider, independent
// of distance travelled. Each 80 m grid intersection has four exits.
export function district() {
  const length = 1000;
  const route = new Float32Array(7*(length+1));
  route[5]=-1;
  return {roomWorld:"gpx-01a71a50000000000000000000000002",world:{id:"roam",name:"Free roam",length,roam:true}, length, route, vertices:new Uint8Array()};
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
  const hex=await checksum(source);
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

async function mapCell(x,y,fetchMap,allowReviewed=true) {
  const response=await fetchMap("atlas-tiles/"+x+"/"+y);
  let atlas;
  if (response.ok) atlas=await unpack(response);
  else if (response.status===404 && allowReviewed) {
    const reviewed=await fetchMap("maps/game/"+x+"/"+y);
    if (!reviewed.ok) throw Error();
    atlas={version:1,tile:await reviewed.json()};
  } else throw Error();
  const {tile,ways=[],trees=[],credits=[]}=atlas;
  if (atlas.version!==1 || tile.version!==1 || tile.x!==x || tile.y!==y || tile.style!=="game" ||
      !Array.isArray(tile.objects) || tile.objects.length>4000 || ways.length>5000 || trees.length>20000 ||
      tile.heights.length!==4225 || !tile.heights.every(v=>Number.isFinite(v) && v>=-600 && v<=9200) ||
      !Array.isArray(ways) || !Array.isArray(trees) || !Array.isArray(credits) || credits.length>4 ||
      ![tile.credit,...credits].every(s=>typeof s==="string" && s.length>0 && s.length<=2048)) throw Error();
  const ground=(u,v)=>{
    const a=Math.max(0,Math.min(64,u*64)),b=Math.max(0,Math.min(64,v*64));
    const i=Math.min(63,Math.floor(a)),j=Math.min(63,Math.floor(b));
    const line=k=>tile.heights[65*k+i]*(1-a+i)+tile.heights[65*k+i+1]*(a-i);
    return line(j)*(1-b+j)+line(j+1)*(b-j);
  };
  return {tile,ways,trees,credits:[tile.credit,...credits],ground,reviewed:!response.ok};
}

async function streetCell(x,y,width,east,south,fetchMap,stitch) {
  const {tile,ways,trees,credits,ground}=await mapCell(x,y,fetchMap);
  stitch(tile.heights);
  const scene={credits};
  const {face,box,bytes}=geometry();
  const point=(u,v,h=0)=>[u*width,ground(u,v)+h,v*width];
  const valid=p=>Array.isArray(p) && p.length>=2 && p.slice(0,2).every(t=>Number.isFinite(t)&&t>=0&&t<=1);
  for (let a=0;a<64;a++) for (let b=0;b<64;b++) {
    const corner=(i,j)=>point((a+i)/64,(b+j)/64);
    face(corner(0,0),corner(1,0),corner(1,1),corner(0,1),0x92b679);
  }
  let nearest=Infinity, start, budget=65000;
  const paths=scene.paths=[], bins=new Map();
  function index(minX,minZ,maxX,maxZ,kind,test) {
    for(let i=Math.max(0,Math.floor(minX*32));i<=Math.min(31,Math.floor(maxX*32));i++) {
      for(let j=Math.max(0,Math.floor(minZ*32));j<=Math.min(31,Math.floor(maxZ*32));j++) {
        const key=i+32*j;
        if(!bins.has(key)) bins.set(key,{roads:[],walls:[]});
        bins.get(key)[kind].push(test);
      }
    }
  }
  function road(path,size) {
    if (!Number.isFinite(size) || size<=0 || size>25 || path.length>65536 || !path.every(valid)) throw Error();
    for (let i=1;i<path.length && budget>0;i++) {
      const [a,b]=path[i-1],[c,d]=path[i];
      const length=Math.hypot(c-a,d-b);
      if (!length) continue;
      const dx=(c-a)/length,dz=(d-b)/length;
      const project=(u,v)=>Math.max(0,Math.min(length,(u-a)*dx+(v-b)*dz));
      const distance=(u,v,t=project(u,v))=>Math.hypot(u-a-dx*t,v-b-dz*t)*width;
      const gap=distance(east,south);
      if (gap<nearest) {
        nearest=gap;
        const t=project(east,south);
        start={x:(a+dx*t)*width,z:(b+dz*t)*width,angle:Math.atan2(dx,-dz)};
      }
      const margin=(size/2+1)/width;
      paths.push([a*width,b*width,c*width,d*width,size]);
      const lane=Math.max(margin,2.8/width);
      index(Math.min(a,c)-lane,Math.min(b,d)-lane,Math.max(a,c)+lane,Math.max(b,d)+lane,
        "roads",{distance,project,a,b,dx,dz,size});
      const edge=(t,k)=>point(a+dx*t-dz*k*size/width,b+dz*t+dx*k*size/width,.12);
      const steps=Math.ceil(length*width/6);
      for (let n=0;n<steps && budget-->0;n++) {
        const lo=length*n/steps,hi=length*(n+1)/steps;
        face(edge(lo,-.5),edge(lo,.5),edge(hi,.5),edge(hi,-.5),0x01565968);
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
      const xs=points.map(p=>p[0]),zs=points.map(p=>p[1]);
      index(Math.min(...xs),Math.min(...zs),Math.max(...xs),Math.max(...zs),"walls",points);
    }
  }
  scene.nearest=nearest;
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
  scene.align=(px,pz,fx,fz)=>{
    const u=px/width,v=pz/width;
    const bin=bins.get(Math.floor(u*32)+32*Math.floor(v*32));
    let nearest=2.8,assist=0;
    for (const r of bin?.roads || []) {
      const t=r.project(u,v),d=r.distance(u,v,t);
      if (d>=nearest) continue;
      const dot=fx*r.dx+fz*r.dz;
      if (Math.abs(dot)<.92) continue;
      nearest=d;
      const course=(fx*r.dz-fz*r.dx)*Math.sign(dot);
      const offset=width*(fx*(r.b+r.dz*t-v)-fz*(r.a+r.dx*t-u));
      assist=Math.max(-.055,Math.min(.055,course*.33+offset*.022));
    }
    return assist;
  };
  scene.passable=(px,pz)=>{
    const u=px/width,v=pz/width;
    const bin=bins.get(Math.floor(u*32)+32*Math.floor(v*32));
    if (!bin || bin.roads.some(r=>r.distance(u,v)<r.size/2+1)) return true;
    return !bin.walls.some(ring=>{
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

// A fixed GPX keeps its route samples, grade, direction, gates and distance.
// Only the scenery mesh can change when a tile finishes loading.
export function mappedTrack(track,local,online) {
  if (!track.world.track || !(local || online)) return track;
  const {route,length}=track,world={...track.world};
  const cells=new Map(),pending=new Set(),retry=new Map();
  let block=-1,revision=0,probe=0,visible=[];
  const fetchMap=async path=>{
    const saved=await local?.(path);
    return saved?.ok || !online ? saved : online(path);
  };
  function load(x,y,key) {
    pending.add(key);
    // A reviewed tile is useful now, but generated coverage can arrive
    // later. Recheck only Atlas and retain the current mesh on failure.
    const refresh=cells.has(key);
    const request=refresh ? mapCell(x,y,online,false) : mapCell(x,y,fetchMap);
    request.catch(error=>{
      if (!refresh && local && online) return mapCell(x,y,local);
      throw error;
    }).then(cell=>{
      if (!wanted.has(key)) return;
      cells.set(key,projectCell(track,cell));
      if (cell.reviewed && online) retry.set(key,Date.now()+30000);
      else retry.delete(key);
      revision++;
    }).catch(()=>{
      if (wanted.has(key)) retry.set(key,Date.now()+30000);
    }).finally(()=>{pending.delete(key);probe=0;});
  }
  // Request the current area only, even after a jump, reversal or recovery.
  // Never wait on scenery to start a ride or advance the workout clock.
  const wanted=new Set();
  function update(distance,now=Date.now()) {
    const next=Math.floor(distance/100);
    if (block===next && now<probe) return revision;
    const moved=block!==next;
    block=next;
    probe=now+30000;
    const at=7*Math.min(length,Math.floor(distance));
    const {latitude,longitude}=track.coordinates(route[at],route[at+2]);
    const rad=latitude*Math.PI/180;
    const east=(longitude+180)/360*16384, south=(1-Math.asinh(Math.tan(rad))/Math.PI)*8192;
    const margin=Math.min(.99,320/(40075016.686*Math.cos(rad)/16384));
    wanted.clear();
    if (Math.abs(latitude)<=85) for (const i of [0,-1,1]) for (const j of [0,-1,1]) {
      const col=Math.floor(east)+i,y=Math.floor(south)+j,x=(col+16384)%16384;
      if (east<col-margin || east>col+1+margin || south<y-margin || south>y+1+margin) continue;
      const key=x+","+y;
      wanted.add(key);
      const due=retry.has(key) ? retry.get(key)<=now : !cells.has(key);
      if (pending.size<2 && due && !pending.has(key)) load(x,y,key);
    }
    for (const key of cells.keys()) if (!wanted.has(key)) {cells.delete(key);revision++;}
    for (const key of retry.keys()) if (!wanted.has(key)) retry.delete(key);
    visible=Array.from(cells.values());
    world.credit=[...new Set([track.world.credit,...visible.flatMap(c=>c.credits)].filter(Boolean))].join(" · ");
    if (moved && visible.length) revision++;
    return revision;
  }
  return {...track,world,scenery:{update},block(index) {
    if (!visible.length) return track.block(index);
    return track.block(index,{
      contains:([x,,z])=>visible.some(c=>c.contains(x,z)),
      draw:index===block ? mesh=>drawSurvey(mesh,track,block,visible) : null
    });
  }};
}

// Convert Web Mercator cells to the GPX's fixed local frame, including
// tracks crossing the date line. Do this once per cell, never per frame.
function projectCell(track,{tile,ways,trees,credits,ground}) {
  const corner=(x,y)=>track.project(Math.atan(Math.sinh(Math.PI*(1-y/8192)))*180/Math.PI,x*360/16384-180);
  const a=corner(tile.x,tile.y),b=corner(tile.x+1,tile.y+1);
  const w=b.x-a.x,h=b.z-a.z;
  if (!(w>0 && h>0)) throw Error();
  const contains=(x,z)=>x>=a.x && x<b.x && z>=a.z && z<b.z;
  const elevation=(x,z)=>ground((x-a.x)/w,(z-a.z)/h);
  const point=([u,v])=>{
    if (!(Number.isFinite(u) && u>=0 && u<=1 && Number.isFinite(v) && v>=0 && v<=1)) throw Error();
    return [a.x+w*u,a.z+h*v];
  };
  const buildings=[],roads=[],plants=[];
  let budget=96000;
  function path(points) {
    if (!Array.isArray(points) || (budget-=points.length)<0) throw Error();
    return points.map(point);
  }
  function road(points,size) {
    if (!(Number.isFinite(size) && size>0 && size<=25)) throw Error();
    roads.push({points:path(points),size});
  }
  for (const [kind,size,line] of ways) if (!["wall","fence","hedge"].includes(kind)) road(line,size);
  for (const {kind,points,height,color} of tile.objects) {
    if (!Array.isArray(points) || points.length>256) throw Error();
    if (!ways.length && ["road","path","cycleway"].includes(kind)) road(points,kind==="road"?6:3);
    if (kind==="building" && Number.isFinite(height) && height>=1 && height<=1000 && points.length>=3) {
      buildings.push({points:path(points),height,color:/^#[0-9a-f]{6}$/i.test(color)?parseInt(color.slice(1),16):0xdeb799});
    }
    if (!trees.length && kind==="tree" && points.length) plants.push([...point(points[0]),6]);
  }
  for (const tree of trees) {
    const height=tree[2];
    if (Number.isFinite(height) && height>0 && height<=85) plants.push([...point(tree),height]);
  }
  return {contains,elevation,credits,roads,buildings,plants};
}

function drawSurvey({face,tree},track,block,cells) {
  const {route,length}=track;
  const center=Math.min(length,block*100+50),cx=route[7*center],cz=route[7*center+2];
  const nearby=(x,z)=>Math.abs(x-cx)<240 && Math.abs(z-cz)<240;
  const altitude=(x,z)=>cells.find(c=>c.contains(x,z))?.elevation(x,z);
  // GPX elevation is relative to the start, unlike surveyed heights. Fit
  // nearby terrain to the riding line without changing the riding line.
  const path=[];
  for (let d=Math.max(0,center-350);;d=Math.min(length,d+6)) {
    const x=route[7*d],z=route[7*d+2];
    path.push({x,z,y:route[7*d+1],alt:altitude(x,z)});
    if (d>=Math.min(length,center+350)) break;
  }
  function sample(x,z) {
    let best=Infinity,y=0,alt,fx=0,fz=0;
    for (let i=1;i<path.length;i++) {
      const a=path[i-1],b=path[i],dx=b.x-a.x,dz=b.z-a.z;
      const t=Math.max(0,Math.min(1,((x-a.x)*dx+(z-a.z)*dz)/(dx*dx+dz*dz||1)));
      const d=(x-a.x-dx*t)**2+(z-a.z-dz*t)**2;
      if (d>=best) continue;
      best=d;
      fx=dx;fz=dz;
      y=a.y+(b.y-a.y)*t;
      alt=a.alt!=null && b.alt!=null ? a.alt+(b.alt-a.alt)*t : a.alt??b.alt;
    }
    const distance=Math.sqrt(best),rise=alt==null ? 0 : (altitude(x,z)??alt)-alt;
    return {distance,fx,fz,y:y-.32+Math.max(-distance*.5,Math.min(distance*.5,rise))*Math.min(1,distance/12)};
  }
  const point=(x,z,h=0)=>[x,sample(x,z).y+h,z];
  let prev;
  for (let x=cx-240;x<=cx+240;x+=6) {
    const row=[];
    for (let z=cz-240;z<=cz+240;z+=6) {
      const i=row.length;
      row.push(point(x,z));
      if (prev && i) face(prev[i-1],row[i-1],row[i],prev[i],0x92b679);
    }
    prev=row;
  }
  let budget=9000,trees=300;
  for (const cell of cells) {
    for (const {points,size} of cell.roads) {
      for (let i=1;i<points.length && budget>0;i++) {
        const [x,z]=points[i-1],[u,v]=points[i],dx=u-x,dz=v-z;
        if (Math.min(x,u)>cx+240 || Math.max(x,u)<cx-240 || Math.min(z,v)>cz+240 || Math.max(z,v)<cz-240) continue;
        const span=Math.hypot(dx,dz),steps=Math.ceil(span/5);
        const edge=(n,k)=>point(x+dx*n/steps-dz*k*size/span,z+dz*n/steps+dx*k*size/span,.12);
        for (let n=0;n<steps && budget-->0;n++) {
          const px=x+dx*(n+.5)/steps,pz=z+dz*(n+.5)/steps;
          if (!nearby(px,pz)) continue;
          // Don't draw a second lane beneath the GPX. Preserve crossings.
          const {distance,fx,fz}=sample(px,pz);
          if (distance<4 && Math.abs(dx*fx+dz*fz)>.9*span*Math.hypot(fx,fz)) continue;
          face(edge(n,-.5),edge(n,.5),edge(n+1,.5),edge(n+1,-.5),0x01565968);
        }
      }
    }
    for (const {points,height,color} of cell.buildings) {
      if (budget<=0 || !points.some(([x,z])=>nearby(x,z))) continue;
      // The GPX may cross a building footprint due to GPS drift. Check
      // its whole extent so a wall cannot span the camera or the road.
      const xs=points.map(p=>p[0]),zs=points.map(p=>p[1]);
      const x0=Math.min(...xs)-6,x1=Math.max(...xs)+6,z0=Math.min(...zs)-6,z1=Math.max(...zs)+6;
      if (path.some(p=>p.x>x0 && p.x<x1 && p.z>z0 && p.z<z1)) continue;
      const base=points.map(([x,z])=>point(x,z));
      const roof=Math.max(...base.map(p=>p[1]))+height;
      const top=points.map(([x,z])=>[x,roof,z]);
      const winding=Math.sign(points.reduce((area,[x,z],i)=>{
        const [u,v]=points[(i+1)%points.length];
        return area+x*v-z*u;
      },0));
      for (let i=0;i<points.length;i++,budget--) {
        const j=(i+1)%points.length;
        const dx=xs[j]-xs[i],dz=zs[j]-zs[i],scale=127*winding/(Math.hypot(dx,dz)||1);
        const normal=(Math.round(dz*scale)&255)|((Math.round(-dx*scale)&255)<<16);
        if (normal) face(base[i],base[j],top[j],top[i],color,normal);
        if (i>0 && j!==0) face(top[0],top[i],top[j],top[j],0x725759);
      }
    }
    for (const [x,z,h] of cell.plants) {
      if (!trees) break;
      if (!nearby(x,z)) continue;
      const {y,distance}=sample(x,z);
      if (distance<6) continue;
      tree(x,y,z,h,trees--%2);
    }
  }
}

// Keep a continuous coordinate frame around the virtual start. Tile addresses
// wrap at the date line, while the rider's position never wraps.
export async function streetScene(lat,lon,fetchMap,bearing) {
  if (!(Math.abs(lat)<=85 && Math.abs(lon)<=180)) throw Error();
  const rad=lat*Math.PI/180;
  const east=(lon+180)/360*16384, south=(1-Math.asinh(Math.tan(rad))/Math.PI)*8192;
  const x=Math.floor(east),y=Math.floor(south);
  const width=40075016.686*Math.cos(rad)/16384;
  const scene=district(), cells=new Map(), pending=new Set(), retry=new Map();
  const key=(i,j)=>i+","+j;
  const address=i=>((x+i)%16384+16384)%16384;
  const lookup=(i,j)=>cells.get(key(i,j));
  const cellAt=(px,pz)=>lookup(Math.floor(px/width),Math.floor(pz/width));
  const credits=()=>{scene.world.credit=[...new Set(Array.from(cells.values()).flatMap(c=>c.credits))].join(" · ");};
  let centerX=0,centerZ=0;
  const nearby=(i,j)=>Math.abs(i-centerX)<=1 && Math.abs(j-centerZ)<=1;

  async function load(i,j) {
    if (y+j<0 || y+j>=16384) throw Error();
    // Prefer already visible heights when neighboring cells come from
    // different elevation sources, including the reviewed-tile fallback.
    let heights;
    function stitch(grid) {
      heights=grid;
      for (const [di,dj] of [[-1,0],[1,0],[0,-1],[0,1]]) {
        const other=lookup(i+di,j+dj);
        if (!other) continue;
        for(let n=0;n<=64;n++) {
          const index=(dx,dz)=>(dx?(dx+1)*32:n)+65*(dz?(dz+1)*32:n);
          grid[index(di,dj)]=other.heights[index(-di,-dj)];
        }
      }
    }
    const cell=await streetCell(address(i),y+j,width,east-x-i,south-y-j,fetchMap,stitch);
    if (nearby(i,j)) {
      cells.set(key(i,j),{...cell,i,j,x:i*width,z:j*width,heights});
      credits();
    }
    return cell;
  }
  const first=await load(0,0);
  if (!first.start || first.nearest>260) throw Error();
  scene.start=first.start;
  if (Number.isFinite(bearing) && Math.cos(scene.start.angle-bearing*Math.PI/180)<0) scene.start.angle+=Math.PI;
  scene.world.id="streets-atlas";
  scene.world.name="Atlas streets";
  scene.terrain=first.terrain;
  scene.cells=cells;
  scene.width=width;
  scene.roomWorld="gpx-01a71a50000000000000000000000001";
  scene.project=(latitude,longitude)=>{
    const dx=(longitude+180)/360*16384-x;
    return {x:(dx-16384*Math.round(dx/16384))*width,
      z:((1-Math.asinh(Math.tan(latitude*Math.PI/180))/Math.PI)*8192-y)*width};
  };
  scene.coordinates=(px,pz)=>({
    latitude:Math.atan(Math.sinh(Math.PI*(1-(y+pz/width)/8192)))*180/Math.PI,
    longitude:((x+px/width)*360/16384%360+360)%360-180
  });

  // Issue at most two requests at a time, driven by movement.
  scene.stream=(px,pz,now=Date.now())=>{
    const i=Math.floor(px/width),j=Math.floor(pz/width);
    if (centerX!==i || centerZ!==j) {
      centerX=i;centerZ=j;
      for (const [k,c] of cells) if (!nearby(c.i,c.j)) cells.delete(k);
      retry.clear();
      credits();
    }
    for (const di of [0,-1,1]) for (const dj of [0,-1,1]) {
      if (pending.size>=2) return;
      const a=i+di,b=j+dj,k=key(a,b);
      if (cells.has(k) || pending.has(k) || retry.get(k)>now) continue;
      const margin=Math.min(260,width*.85);
      if (px<a*width-margin || px>(a+1)*width+margin || pz<b*width-margin || pz>(b+1)*width+margin) continue;
      pending.add(k);
      load(a,b).catch(()=>{if (nearby(a,b)) retry.set(k,now+30000);}).finally(()=>pending.delete(k));
    }
  };
  scene.align=(px,pz,fx,fz)=>{
    const cell=cellAt(px,pz);
    return cell?.align(px-cell.x,pz-cell.z,fx,fz) || 0;
  };
  scene.passable=(px,pz)=>{
    const cell=cellAt(px,pz);
    scene.warning="";
    if (!cell) {
      const k=key(Math.floor(px/width),Math.floor(pz/width));
      scene.warning=retry.has(k) && !pending.has(k) ? "No coverage · Turn back or retry shortly" : "Loading streets…";
      return false;
    }
    return cell.passable(px-cell.x,pz-cell.z);
  };
  scene.elevation=(px,pz)=>{
    const cell=cellAt(px,pz) || cellAt(scene.route[0],scene.route[2]) || first;
    return cell.elevation(px-(cell.x||0),pz-(cell.z||0));
  };
  return scene;
}

// A local pack preserves the server's compressed Atlas payloads, reviewed
// fallback tiles and attribution. Opening one never enables network fallback.
const addressPattern=/^(atlas-tiles|maps\/game)\/(\d{1,5})\/(\d{1,5})$/;
async function checksum(bytes) {
  const digest=new Uint8Array(await crypto.subtle.digest("SHA-256",bytes));
  return Array.from(digest,n=>n.toString(16).padStart(2,"0")).join("");
}
export async function saveArea(lat,lon,fetchMap) {
  if (!(Math.abs(lat)<=85 && Math.abs(lon)<180)) throw Error();
  const x=Math.floor((lon+180)/360*16384),y=Math.floor((1-Math.asinh(Math.tan(lat*Math.PI/180))/Math.PI)*8192);
  const items=[],chunks=[];
  for (const i of [0,-1,1]) for (const j of [0,-1,1]) {
    const suffix="/"+((x+i+16384)%16384)+"/"+(y+j);
    let path="atlas-tiles"+suffix,res=await fetchMap(path);
    if (res.status===404) {
      path="maps/game"+suffix;
      res=await fetchMap(path);
    }
    if (res.status===404 && (i || j)) continue;
    if (!res.ok) throw Error();
    const bytes=await res.arrayBuffer();
    if (!bytes.byteLength || bytes.byteLength>2<<20) throw Error();
    const hash=await checksum(bytes);
    if (path.startsWith("atlas-") && res.headers.get("X-Atlas-SHA256")!==hash) throw Error();
    items.push({path,hash,size:bytes.byteLength});
    chunks.push(bytes);
  }
  const header=new TextEncoder().encode(JSON.stringify({version:1,lat,lon,items}));
  const size=new DataView(new ArrayBuffer(4));
  size.setUint32(0,header.length,true);
  return new Blob([size,header,...chunks],{type:"application/octet-stream"});
}

export async function openArea(file) {
  if (!file || file.size>19<<20) throw Error();
  const size=new DataView(await file.slice(0,4).arrayBuffer()).getUint32(0,true);
  if (!size || size>4096) throw Error();
  let at=4+size;
  const {version,lat,lon,items}=JSON.parse(await file.slice(4,at).text());
  if (version!==1 || !Number.isFinite(lat) || Math.abs(lat)>85 || !Number.isFinite(lon) || Math.abs(lon)>=180 ||
      !Array.isArray(items) || !items.length || items.length>9) throw Error();
  const blobs=new Map();
  for (const {path,hash,size} of items) {
    const match=typeof path==="string" && path.match(addressPattern);
    if (!match || +match[2]>16383 || +match[3]>16383 || blobs.has(path) ||
        !Number.isInteger(size) || size<1 || size>2<<20 || at+size>file.size) throw Error();
    const blob=file.slice(at,at+size);
    if (await checksum(await blob.arrayBuffer())!==hash) throw Error();
    blobs.set(path,{blob,hash});
    at+=size;
  }
  if (at!==file.size) throw Error();
  const fetchMap=async path=>{
    const item=blobs.get(path);
    return item ? new Response(item.blob,{headers:{"X-Atlas-SHA256":item.hash}}) : new Response(null,{status:404});
  };
  return {lat,lon,count:items.length,fetchMap};
}
