import { load, readBike, renderer } from "./scene.js";
import { riderLevel, preference, remember } from "./library.js";

const get=id=>document.getElementById(id);
const rgb=value=>parseInt(value.slice(1),16);
const bounded=(value,min,max)=>Math.max(min,Math.min(max,value));

// Blend only corresponding bones. Bike fittings can change topology with
// saddle height, so never interpolate across a joint or triangle boundary.
export function blend(a,b,t) {
  if (a.phases!==b.phases || a.radius!==b.radius) throw Error("Incompatible poses");
  const groups=model=>{
    const result=Array.from({length:36},()=>[]);
    for (let i=0;i<model.vertices.length;i+=60) result[model.vertices[i+19]].push(i/4);
    return result;
  };
  const x=groups(a),y=groups(b);
  const coords=m=>new Float32Array(m.vertices.buffer,m.vertices.byteOffset,m.vertices.length/4);
  const av=coords(a),bv=coords(b);
  for (const [joint,list] of x.entries()) {
    if (list.length!==y[joint].length) continue;
    for (let j=0;j<list.length;j++) {
      const i=list[j],k=y[joint][j];
      for (let v=0;v<15;v+=5) for (let d=0;d<3;d++) {
        av[i+v+d]+=(bv[k+v+d]-av[i+v+d])*t;
      }
    }
  }
  for (let i=0;i<a.poses.length;i++) a.poses[i]+=(b.poses[i]-a.poses[i])*t;
  return a;
}

export async function buildModel(catalog,config) {
  const {model,design={}}=config;
  const suffix=String(model).padStart(2,"0")+".gz";
  const fit=config.fit||0;
  const read=index=>load((index?"fit-"+index+"-":"bike-")+suffix).then(readBike);
  const build=catalog.builds[model];
  const wheel=build.wheels.find(w=>w.name===design.wheels);
  const gear=build.equipment.find(g=>g.name===design.gear);
  const [base,second,parts]=await Promise.all([read(fit),design.mix ? read(design.second) : null,
    wheel||gear ? load("parts-"+suffix) : null]);
  if (second) blend(base,second,design.mix);
  if (parts) {
    const [start,count]=build.ranges[fit];
    const raw=base.vertices;
    const out=new Uint8Array(raw.length+20*((wheel?.count||0)+(gear?.count||0)));
    let offset=0;
    for (let i=0;i<raw.length;i+=60) {
      const joint=raw[i+19];
      if ((wheel && (joint===6 || joint===7)) || (gear && i>=20*start && i<20*(start+count))) continue;
      out.set(raw.subarray(i,i+60),offset);
      offset+=60;
    }
    for (const item of [wheel,gear]) if (item) {
      const data=new Uint8Array(parts,item.offset,item.count*20);
      out.set(data,offset);
      offset+=data.length;
    }
    base.vertices=out.subarray(0,offset);
  }
  if (design.colors || design.width) {
    const palette=catalog.colors.map(key=>design.colors?.[key]);
    const v=base.vertices,view=new DataView(v.buffer,v.byteOffset,v.byteLength);
    for (let i=0;i<v.length;i+=20) {
      const color=palette[v[i+15]-160];
      if (color!=null) view.setUint32(i+12,color,true);
      if (design.width && v[i+19]===5) view.setFloat32(i,view.getFloat32(i,true)*design.width,true);
    }
  }
  return base;
}

export function printSheet(image,art) {
  if (!image && !art?.name && !art?.number) return null;
  const canvas=document.createElement("canvas");
  canvas.width=2048;canvas.height=1024;
  const ctx=canvas.getContext("2d");
  ctx.textAlign="center";
  ctx.fillStyle=art?.ink||"#ffffff";
  for (const x of [512,1536]) {
    const front=x>1024;
    if (image && (art?.side==="both" || (art?.side==="front")===front)) {
      const scale=1024*(art?.scale||1)/Math.max(image.width,image.height);
      const w=image.width*scale,h=image.height*scale;
      ctx.drawImage(image,x-w/2,512-h/2,w,h);
    }
    if (art?.name) {
      ctx.font="bold 130px sans-serif";
      ctx.fillText(art.name,x,142,970);
    }
    if (art?.number) {
      ctx.font="bold 240px sans-serif";
      ctx.fillText(art.number,x,988,950);
    }
  }
  return canvas;
}

export function garage(catalog,image,selectBike) {
  const {colors,builds,fits,finishes,bikes}=catalog;
  const rewards=[];
  const model=get("model"),fit=get("rider-fit"),panel=get("garage");
  const fields=["model","rider-fit","paint","jersey","wheels","gear-pack","print-name","print-number",
    "ink","print-side","print-scale","custom-body","height","fat","auto-load","weight"];
  const colorsUI=new Map();
  for (const key of colors) {
    if (["pocketColor","logoColor","topTubeColor"].includes(key)) continue;
    const label=document.createElement("label"),active=document.createElement("input"),swatch=document.createElement("input");
    const title=key.replace(/Color$/,"").replace(/[A-Z]/g,c=>" "+c.toLowerCase());
    active.type="checkbox";
    swatch.type="color";
    swatch.value="#ff7628";
    swatch.setAttribute("aria-label",title+" color");
    swatch.oninput=()=>{active.checked=true;};
    label.className="check";
    label.append(active,title,swatch);
    get("palette").append(label);
    colorsUI.set(key,{active,swatch});
  }
  for (const [key,items] of [["wheels",builds[0].wheels],["gear-pack",builds[0].equipment],["finishes",finishes]]) {
    for (const item of items) {
      const option=new Option(item.name,item.color||item.name);
      rewards.push({item,option});
      get(key).add(option);
    }
  }
  function unlock() {
    const level=riderLevel();
    for (const {option,item} of rewards) {
      option.disabled=Number(item.level)>level;
      option.text=item.name+(option.disabled?" · Level "+item.level:"");
    }
  }
  unlock();
  panel.addEventListener("toggle",unlock);
  get("setup").addEventListener("toggle",unlock);
  get("finishes").onchange=e=>{
    if (e.target.value) get("jersey").value=e.target.value;
    e.target.selectedIndex=0;
  };
  const snapshot=()=>({
    fields:Object.fromEntries(fields.map(id=>[id,get(id).type==="checkbox"?get(id).checked:get(id).value])),
    colors:Object.fromEntries([...colorsUI].filter(([,v])=>v.active.checked).map(([key,v])=>[key,rgb(v.swatch.value)]))
  });
  function config() {
    const {colors}=snapshot();
    const design={colors,wheels:get("wheels").value,gear:get("gear-pack").value};
    let size=fit.selectedIndex;
    if (get("custom-body").checked) {
      const height=bounded(+get("height").value,151,205),kg=bounded(+get("weight").value,25,250);
      const bmi=kg/(height/100)**2;
      const ranked=fits.map(([h,m],i)=>({i,score:Math.hypot((h-height)/12,(m/(h/100)**2-bmi)/6)})).sort((a,b)=>a.score-b.score);
      size=ranked[0].i;
      design.second=ranked[1].i;
      design.mix=ranked[0].score/(ranked[0].score+ranked[1].score);
      const fat=get("fat").value ? bounded(+get("fat").value,1,75) : 20;
      const [h,m]=fits[size];
      design.width=1+.09*Math.tanh((bmi-m/(h/100)**2)/9)+.06*Math.tanh((fat-20)/17);
    }
    const build=builds[model.selectedIndex],stock=build.stock;
    const wheels=build.wheels.find(w=>w.name===design.wheels)?.load||stock;
    const gear=build.equipment.find(g=>g.name===design.gear)?.load||stock;
    const bikeKg=wheels.mass+gear.mass-stock.mass;
    get("build-info").textContent=bikeKg.toFixed(2)+" kg · "+wheels.rolling.toFixed(4)+" rolling resistance";
    const load=get("auto-load").checked ? {bikeKg,cda:.28+wheels.drag,crr:wheels.rolling,
      inertia:wheels.inertia,efficiency:wheels.efficiency,tuned:true} : {};
    const art={side:get("print-side").value,ink:get("ink").value,name:get("print-name").value.trim(),
      number:get("print-number").value.trim(),scale:+get("print-scale").value/100};
    return {design,fit:size,model:model.selectedIndex,jersey:rgb(get("jersey").value),paint:rgb(get("paint").value),art,...load};
  }
  const canvas=get("spin"),dialog=get("preview-bike");
  let gl,draw,frame,turns=0,yaw=1.3,pitch=.16,last=0;
  canvas.onpointerdown=e=>canvas.setPointerCapture(e.pointerId);
  canvas.onpointermove=e=>{
    if (!canvas.hasPointerCapture(e.pointerId)) return;
    yaw-=e.movementX*.015;
    pitch=bounded(pitch+e.movementY*.01,-.35,1.3);
  };
  function animate(now) {
    turns+=(Math.min(100,now-last)/60000)*(+get("spin-rpm").value);
    last=now;
    const r=+get("spin-distance").value;
    const x=r*Math.cos(pitch)*Math.sin(yaw),y=r*Math.sin(pitch),z=r*Math.cos(pitch)*Math.cos(yaw);
    draw(turns*2,turns,{eye:[x,.88+y,z],look:[-x,-y,-z],tangent:.48});
    frame=requestAnimationFrame(animate);
  }
  get("inspect").onclick=async()=>{
    const options=config();
    get("inspect").disabled=true;
    try {
      const mesh=await buildModel(catalog,options);
      if (!get("setup").open) return;
      gl??=canvas.getContext("webgl2",{alpha:true,antialias:true});
      const studio={studio:true,world:{roam:true},length:1,vertices:new Uint8Array(),
        route:new Float32Array([0,0,0,0,0,-1,0,0,0,0,0,0,-1,0])};
      draw=renderer(gl,studio,mesh,options.jersey,rgb(bikes[options.model].paint),options.paint,printSheet(image(),options.art));
      dialog.showModal();
      frame=requestAnimationFrame(animate);
    } catch {get("build-info").textContent="Preview unavailable. Check your connection and WebGL support.";}
    finally { get("inspect").disabled=false; }
  };
  get("preview-close").onclick=()=>dialog.close();
  dialog.onclose=()=>{ cancelAnimationFrame(frame);draw?.dispose();draw=null; };
  const looks=preference("looks")||[];
  const refresh=()=>get("looks").replaceChildren(...looks.map((look,i)=>new Option(look.name,String(i))));
  const undo=[],redo=[];
  function apply(state) {
    for (const id of fields) {
      const el=get(id),value=state.fields[id];
      if (el.type==="checkbox") el.checked=!!value;
      else el.value=value;
      if (id==="model") selectBike();
    }
    for (const [key,{active,swatch}] of colorsUI) {
      active.checked=state.colors[key]!=null;
      if (active.checked) swatch.value="#"+state.colors[key].toString(16).padStart(6,"0");
    }
    config();
    current=snapshot();
  }
  let current=snapshot();
  function record() {
    undo.push(current);
    if (undo.length>48) undo.shift();
    redo.length=0;
    current=snapshot();
    config();
  }
  panel.addEventListener("change",record);
  get("weight").addEventListener("change",record);
  get("undo-look").onclick=()=>{if (undo.length) {redo.push(current);apply(undo.pop());}};
  get("redo-look").onclick=()=>{if (redo.length) {undo.push(current);apply(redo.pop());}};
  get("save-look").onclick=async()=>{
    const name=get("look-name").value.trim();
    if (!name) {get("look-name").focus();return;}
    const old=looks.findIndex(l=>l.name===name);
    if (!get("settings").reportValidity()) return;
    if (old>=0) looks.splice(old,1);
    looks.unshift({name,...snapshot()});
    looks.splice(24);
    refresh();
    await remember("looks",looks);
  };
  get("apply-look").onclick=()=>{if (looks.length) {undo.push(current);redo.length=0;apply(looks[get("looks").selectedIndex]);}};
  get("delete-look").onclick=async()=>{
    if (!looks.length) return;
    looks.splice(get("looks").selectedIndex,1);
    refresh();
    await remember("looks",looks);
  };
  config.companion=kit=>{
    for (const [key,{active,swatch}] of colorsUI) {
      active.checked=/^#[0-9a-f]{6}$/i.test(kit[key]);
      if (active.checked) swatch.value=kit[key];
    }
    record();
  };
  refresh();
  config();
  return config;
}
