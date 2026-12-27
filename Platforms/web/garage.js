import { fitRider, riderDrag } from "./fitting.js";
import { customize, designer } from "./studio.js";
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
  const requested=config.fit||0;
  // Component offsets are relative to the neutral rig. Refit that mesh to
  // the selected measurements after changing its topology.
  const styled=!!design.reward || Object.keys(design.styles||{}).length>0;
  const fit=styled || design.measurements ? 0 : requested;
  const read=index=>load((index?"fit-"+index+"-":"bike-")+suffix).then(readBike);
  const build=catalog.builds[model];
  const wheel=build.wheels.find(w=>w.name===design.wheels);
  const gear=build.equipment.find(g=>g.name===design.gear);
  const [base,second,parts]=await Promise.all([read(fit),design.mix ? read(design.second) : null,
    wheel||gear ? load("parts-"+suffix) : null]);
  if (second) blend(base,second,design.mix);
  const components=[];
  for (const item of [wheel,gear]) if (item) components.push({
    data:new Uint8Array(parts,item.offset,item.count*20),range:item===gear ? build.ranges[fit] : null
  });
  base.loads=await customize(catalog,model,base,design,components);
  if (design.measurements || fit!==requested) {
    const [height,weight]=catalog.fits[requested];
    fitRider(base,catalog.rigs[model],design.measurements||{height,weight});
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

// Only the opt-in spec plate in MeasuredBuild.swift carries measurements.
// Names and decals such as tyreName never select a tread.
export function measuredBike(kit) {
  if (!kit.clubBike || kit.catalogueBike || kit.bonusBike || ["kubikes","zwiftRide"].includes(kit.clubBike)) return;
  const match=/^@(\d{2})mm\/(\d{3})mm\/([1-9]\d{3,4})g$/.exec(kit.topTubeName);
  if (!match) return;
  const [,width,crank,grams]=match.map(Number);
  if (width>=23 && width<=55 && crank>=145 && crank<=175 && grams>=4000 && grams<=60000)
    return {width,kg:grams/1000};
}

// BikeTyre.catalog defines tread. The measured width, independent of the
// catalogue size, selects a row from BikePhysics.Tyres. The ride asset test
// checks these names against the exported native tyre loads.
const knobbyTyres=new Set(["Ravelle Gravel 38","Torven Gravel 42","Durvek Ridge 45","Tanvyr Trail 47"]);
function measuredRolling(width,tyre,surface) {
  const [rolling,hardpack,loose]=knobbyTyres.has(tyre)
    ? width<=42 ? [.0055,.007,.016] : width<=48 ? [.0065,.007,.013] : [.008,.009,.012]
    : width<=28 ? [.004,.010,.026] : width<=32 ? [.004,.0085,.022] : [.005,.008,.019];
  return {rolling,hardpack,loose}[surface||"rolling"];
}

// A mesh can be reused across multiple rides. Apply its load to each
// fresh ride configuration, including when no GPU resources changed.
export function applyLoads(catalog,config,loads=[]) {
  const {design={},model,calibration={},measured,speedPreset="virtualRacing"}=config,build=catalog.builds[model];
  if (!design.physics) return;
  if (loads.length) {
    const stock=build.stock;
    for (const [key,property] of Object.entries({bikeKg:"mass",inertia:"inertia",efficiency:"efficiency",cda:"drag",crr:design.surface||"rolling"})) {
      const value=loads.reduce((v,load)=>v+load[property]-stock[property],config[key]);
      if (Number.isFinite(value)) config[key]=Math.max(0,value);
    }
  }
  // Resolve the preset after all component and reward deltas. A measured
  // custom build without an explicit tyre uses BikePhysics' smooth tread.
  if (measured && !design.reward) {
    config.bikeKg=measured.kg;
    config.crr=measuredRolling(measured.width,design.styles?.tyres,design.surface);
  }
  if (!design.novelty && speedPreset==="virtualRacing" && (design.surface||"rolling")==="rolling")
    config.crr=.004;
  config.bikeKg=calibration.bikeKg ?? config.bikeKg;
  for (const key of ["cda","crr"]) {
    const value=calibration[key] ?? config[key];
    config[key]=design.novelty?Math.max(config[key],value):value;
  }
  if (config.sensor && design.source!=="crank") config.efficiency=1;
}

export function printSheet(image,art) {
  if (!image && !art?.name && !art?.chest && !art?.number) return null;
  const canvas=document.createElement("canvas");
  canvas.width=2048;canvas.height=1024;
  const ctx=canvas.getContext("2d");
  ctx.textAlign="center";
  ctx.fillStyle=art?.ink||"#ffffff";
  for (const x of [512,1536]) {
    const front=x>1024;
    const text=!art?.textSide || art.textSide==="both" || (art.textSide==="front")===front;
    const name=front ? art?.chest||art?.name : art?.name;
    const logo=image && (art?.side==="both" || (art?.side==="front")===front);
    if ((logo || (text && (name || art?.number))) && ["Light","Dark"].includes(art?.panel)) {
      ctx.fillStyle=art.panel==="Light"?"#f5f5ee":"#131523";
      ctx.fillRect(x-512,0,1024,1024);
      ctx.fillStyle=art.ink;
    }
    if (logo) {
      const scale=1024*(art?.scale||1)/Math.max(image.width,image.height);
      const w=image.width*scale,h=image.height*scale;
      ctx.drawImage(image,x-w/2,512-h/2,w,h);
    }
    if (!text) continue;
    if (name) {
      ctx.font="bold 130px sans-serif";
      ctx.fillText(name,x,142,970);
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
  const preset=get("speed-preset");
  if (preference("speedPreset")==="realistic") preset.value="realistic";
  preset.onchange=()=>remember("speedPreset",preset.value);
  let plate;
  for (const id of ["model","stock-build"]) get(id).addEventListener("change",()=>{plate=undefined;});
  const fields=["model","rider-fit","paint","jersey","wheels","gear-pack","print-name","print-number",
    "ink","print-side","print-scale","chest-name","text-side","print-panel","position","surface","power-source","custom-body","height","fat","auto-load","weight"];
  const colorsUI=new Map();
  for (const key of colors) {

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
  const studio=designer(catalog,fields,rewards,selectBike);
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
    plate,
    fields:Object.fromEntries(fields.map(id=>[id,get(id).type==="checkbox"?get(id).checked:get(id).value])),
    colors:Object.fromEntries([...colorsUI].filter(([,v])=>v.active.checked).map(([key,v])=>[key,rgb(v.swatch.value)]))
  });
  function config() {
    const {colors}=snapshot();
    const design={colors,wheels:get("wheels").value,gear:get("gear-pack").value};
    const size=fit.selectedIndex;
    if (get("custom-body").checked) {
      design.measurements={height:bounded(+get("height").value,120,225),weight:bounded(+get("weight").value,25,250),
        fat:get("fat").value ? bounded(+get("fat").value,1,75) : null};
    }
    const {styles,reward}=studio.selection();
    design.styles=styles;
    design.reward=reward?.id;
    design.novelty=!!reward?.load.novelty;
    design.physics=get("auto-load").checked || design.novelty;
    get("auto-load").disabled=design.novelty;
    preset.disabled=!design.physics || design.novelty;
    for (const id of ["position","surface","power-source"]) get(id).disabled=!design.physics;
    const build=builds[model.selectedIndex],stock=build.stock;
    const wheels=build.wheels.find(w=>w.name===design.wheels)?.load||stock;
    const gear=build.equipment.find(g=>g.name===design.gear)?.load||stock;
    const bikeKg=wheels.mass+gear.mass-stock.mass;
    design.surface=get("surface").value;
    design.source=get("power-source").value;
    const speedPreset=design.novelty?"realistic":preset.value;
    const measured=measuredBike({clubBike:bikes[model.selectedIndex].id,topTubeName:plate,catalogueBike:design.reward});
    const calibration={};
    for (const [key,id] of [["bikeKg","bike-kg"],["cda","cda"],["crr","crr"]]) {
      if (get(id).value && get(id).validity.valid) calibration[key]=get(id).valueAsNumber;
    }
    const body=design.measurements||{height:fits[size][0],weight:bounded(+get("weight").value,25,250)};
    const area=riderDrag(body,styles,get("position").value,catalog.rigs[model.selectedIndex].flatBar,speedPreset);
    const load=design.physics ? {bikeKg,cda:area+wheels.drag,crr:wheels[design.surface],
      inertia:wheels.inertia,efficiency:wheels.efficiency,tuned:true,speedPreset,calibration,measured} :
      {bikeKg:9,cda:.32,crr:.004,...calibration,tuned:Object.keys(calibration).length>0};
    const preview={design,model:model.selectedIndex,...load};
    applyLoads(catalog,preview,reward?[reward.load]:[]);
    get("speed-note").textContent=!design.physics?"Manual settings use 9 kg, 0.32 m² and 0.004 unless calibrated.":
      design.novelty?"This bike keeps its minimum drag and rolling resistance.":
      speedPreset==="realistic"?"Drag follows rider size. Tyres and road surface set rolling resistance.":
      "Rider size affects drag less. Paved roads use race tyres at 0.004 rolling resistance.";
    const info=measured && design.physics?measured.width+" mm · ":"";
    const customTyres=design.physics && !measured && styles.tyres && !calibration.crr &&
      (speedPreset==="realistic" || design.surface!=="rolling");
    get("build-info").textContent=info+preview.bikeKg.toFixed(2)+" kg · "+
      (customTyres?"Selected tyre resistance applied at start":preview.crr.toFixed(4)+" rolling resistance");
    const art={chest:get("chest-name").value.trim(),textSide:get("text-side").value,panel:get("print-panel").value,
      side:get("print-side").value,ink:get("ink").value,name:get("print-name").value.trim(),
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
    plate=state.plate;
    for (const id of fields) {
      const el=get(id),value=state.fields[id]??(el.options ? el.options[0].value : el.defaultValue);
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
  panel.addEventListener("change",event=>event.target===preset?config():record());
  get("weight").addEventListener("change",record);
  for (const id of ["bike-kg","cda","crr"]) get(id).addEventListener("change",config);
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
    plate=kit.clubBike===bikes[model.selectedIndex].id && measuredBike(kit)?kit.topTubeName:undefined;
    studio.import(kit);
    get("print-name").value=(kit.jerseyName||"").slice(0,24);
    get("chest-name").value=(kit.chestName||"").slice(0,24);
    get("print-number").value=String(kit.jerseyNumber||"").slice(0,5);
    get("text-side").value=({Back:"back",Chest:"front"})[kit.printPlacement]||"both";
    get("print-panel").value=["Light","Dark"].includes(kit.printPanel)?kit.printPanel:"None";
    get("ink").value=/^#[0-9a-f]{6}$/i.test(kit.printColor)?kit.printColor:kit.printPanel==="Light"?"#131523":"#ffffff";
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
