import { load } from "./scene.js";

// Each pack has a little-endian JSON length, a UTF-8 index and packed OBK1
// triangles. Keep one bike and one rider pack, even after many previews.
let frame, clothing;
function cached(path) {
  const bike=path!=="rider.gz", entry=bike ? frame : clothing;
  if (entry?.path===path) return entry.pending;
  const pending=load(path).then(decodePack).catch(error=>{
    if (frame?.pending===pending) frame=null;
    if (clothing?.pending===pending) clothing=null;
    throw error;
  });
  if (bike) frame={path,pending}; else clothing={path,pending};
  return pending;
}
export function decodePack(buffer) {
  const size=new DataView(buffer).getUint32(0,true);
  if (!size || size>buffer.byteLength-4 || (buffer.byteLength-4-size)%60) throw Error("Invalid studio pack");
  return {index:JSON.parse(new TextDecoder().decode(new Uint8Array(buffer,4,size))),
    triangles:new Uint8Array(buffer,4+size)};
}

export function assemble(raw,rig,parts=[],patches=[]) {
  const count=raw.byteLength/20,removed=new Uint8Array(count/3),add=[];
  function omit(first,n) {
    if (first%3 || n%3 || first<0 || n<0 || first+n>count) throw Error("Invalid component range");
    removed.fill(1,first/3,(first+n)/3);
  }
  for (const {pack,key,value,rider} of patches) {
    const patch=pack.index[key]?.[value];
    if (!patch || !Array.isArray(patch.remove) || patch.remove.length%2) throw Error("Unknown component");
    const {remove,offset,count:n}=patch;
    if (offset<0 || offset%60 || n<0 || n%3 || offset+n*20>pack.triangles.byteLength) throw Error("Invalid component");
    const first=rider?rig.bikeVertices:0;
    for(let i=0;i<remove.length;i+=2) omit(first+remove[i],remove[i+1]);
    add.push(pack.triangles.subarray(offset,offset+n*20));
  }
  for (const part of parts) {
    if (part.range) omit(...part.range);
    else for (let i=0;i<count;i+=3) {
      const joint=raw[20*i+19];
      if (joint===6 || joint===7) removed[i/3]=1;
    }
    add.push(part.data);
  }
  const bytes=new Uint8Array(raw.length+add.reduce((n,a)=>n+a.length,0)-60*removed.reduce((s,n)=>s+n,0));
  let dst=0;
  for (let i=0;i<removed.length;) {
    if (removed[i]) {i++; continue;}
    const start=i;
    while (i<removed.length && !removed[i]) i++;
    bytes.set(raw.subarray(60*start,60*i),dst);
    dst+=60*(i-start);
  }
  for (const item of add) {bytes.set(item,dst);dst+=item.length;}
  return bytes;
}

export async function customize(catalog,model,base,design,parts) {
  const specs=[];
  const {glasses,eyeStyle="",browStyle=""}=design.styles||{};
  const clearLens=["None","Round"].includes(glasses);
  if (clearLens) specs.push({key:"eyewear",value:[glasses,eyeStyle,browStyle].join("/"),rider:true});
  if (design.reward) specs.push({key:"catalogueBike",value:design.reward});
  for (const [fields,rider] of [[catalog.riderChoices,true],[catalog.bikeChoices,false]]) {
    for (const field of fields) {
      if (clearLens && ["glasses","eyeStyle","browStyle"].includes(field.key)) continue;
      const value=design.styles?.[field.key];
      if (value && field.options.includes(value)) specs.push({key:field.key,value,rider});
    }
  }
  const patches=await Promise.all(specs.map(async s=>({...s,pack:await cached(s.rider ? "rider.gz" :
    "style-"+String(model).padStart(2,"0")+".gz")})));
  if (patches.length || parts.length) base.vertices=assemble(base.vertices,catalog.rigs[model],parts,patches);
  return patches.map(p=>p.pack.index[p.key][p.value].load).filter(Boolean);
}

const get=id=>document.getElementById(id);
export function designer(catalog,fields,rewards,selectBike) {
  const groups=new Map(), controls=new Map(), stock=get("stock-build");
  for (const bike of catalog.rewardBikes) {
    const option=new Option(bike.name,bike.id);
    stock.add(option);
    rewards.push({item:bike,option});
  }
  fields.push("stock-build");
  for (const [title,options] of [["Rider",catalog.riderChoices],["Bike",catalog.bikeChoices]]) {
    for (const field of options) {
      const group=title+" · "+field.group;
      if (!groups.has(group)) {
        const section=document.createElement("details"),heading=document.createElement("summary"),grid=document.createElement("div");
        heading.textContent=group;
        grid.className="pair";
        section.append(heading,grid);
        get("styles").append(section);
        groups.set(group,grid);
      }
      const label=document.createElement("label"),select=document.createElement("select");
      select.id="style-"+field.key;
      select.add(new Option("Factory",""));
      for (const value of field.options) {
        const option=new Option(value,value);
        select.add(option);
        rewards.push({item:{name:value,level:field.levels[value]||1},option});
      }
      fields.push(select.id);
      label.append(field.label,select);
      groups.get(group).append(label);
      controls.set(field.key,select);
    }
  }
  // Alternate replacements for the same geometry must be mutually exclusive.
  const sets=[["build","physique"],["pattern","jerseyPattern"],["gear-pack","bottles","bag","guards"],
    ["groupset","crankset","derailleur","cassette"],["wheels","rearWheel","frontWheel","tyres","spokes","hubs","rimGraphics"],
    ["mudguardLook","guards"],["brakes","noBrakeLook"]];
  function clearSiblings(key) {
    const control=k=>controls.get(k)||get(k);
    if (!control(key).value) return;
    for (const set of sets) if (set.includes(key)) {
      for (const k of set) {
        if (key===k || (["bag","guards","bottles"].includes(key) && ["bag","guards","bottles"].includes(k)) ||
            (["frontWheel","rearWheel"].includes(key) && ["frontWheel","rearWheel"].includes(k)) ||
            (["crankset","derailleur","cassette"].includes(key) && ["crankset","derailleur","cassette"].includes(k))) continue;
        control(k).value="";
      }
    }
  }
  function clearBike() {
    for (const field of catalog.bikeChoices) controls.get(field.key).value="";
    get("gear-pack").value=get("wheels").value="";
  }
  stock.onchange=()=>{
    const reward=catalog.rewardBikes.find(b=>b.id===stock.value);
    if (!reward) {selectBike();return;}
    clearBike();
    get("model").selectedIndex=reward.model;
    selectBike();
    get("paint").value="#"+reward.paint.toString(16).padStart(6,"0");
  };
  get("model").addEventListener("change",()=>{stock.value="";});
  for (const key of [...controls.keys(),"wheels","gear-pack"]) {
    (controls.get(key)||get(key)).addEventListener("change",()=>{
      clearSiblings(key);
      if ((key==="browStyle" || key==="eyeStyle") && controls.get(key).value &&
          !["None","Round"].includes(controls.get("glasses").value)) controls.get("glasses").value="None";
      if (!catalog.riderChoices.some(f=>f.key===key)) stock.value="";
    });
  }
  get("reset-style").onclick=()=>{
    for (const select of controls.values()) select.value="";
    clearBike();stock.value="";
    selectBike();
    stock.dispatchEvent(new Event("change",{bubbles:true}));
  };
  return {
    selection() {
      const styles={};
      for (const [key,select] of controls) if(select.value && !select.selectedOptions[0].disabled) styles[key]=select.value;
      const reward=catalog.rewardBikes.find(b=>b.id===stock.value && b.model===get("model").selectedIndex && !stock.selectedOptions[0].disabled);
      get("stock-detail").textContent=reward?.detail||"";
      if (reward) get("bike-name").textContent=reward.name;
      else get("bike-name").textContent=catalog.bikes[get("model").selectedIndex].name;
      return {styles,reward};
    },
    import(kit) {
      stock.value="";
      for (const [key,select] of controls) {
        select.value=[...select.options].some(o=>!o.disabled && o.value===kit[key]) ? kit[key] : "";
        clearSiblings(key);
      }
      const reward=catalog.rewardBikes.find(b=>b.id===kit.catalogueBike);
      if (reward && [...stock.options].some(o=>!o.disabled && o.value===reward.id)) {
        stock.value=reward.id;stock.onchange();
      }
    }
  };
}
