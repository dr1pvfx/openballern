const $ = selector => document.querySelector(selector);
const canvas = $('canvas'), ctx = canvas.getContext('2d'), report = $('.report');
const number = n => n.toLocaleString('en-US');
const key = ([x,y]) => x * 16384 + y;
const game = '#67e7c4', preview = '#ff642e';
let width, height, scale, minimum, cx, cy, land, pins = [], selected;
let streaming = false;
let places = [], cells = new Map(), current, checking = false;

function world() {
  cx = 8192; cy = 7510; scale = minimum;
  select(null);
}

function select(place) {
  selected = place;
  if (place) {
    const xs = place.cells.map(c => c[0]), ys = place.cells.map(c => c[1]);
    const left = Math.min(...xs), right = Math.max(...xs)+1;
    const top = Math.min(...ys), bottom = Math.max(...ys)+1;
    scale = Math.min(95, (width-64)/(right-left), (height-185)/(bottom-top));
    cx = (left+right)/2;
    cy = (top+bottom)/2 + 34/scale;
    describe(place);
  }
  report.hidden = !place;
  for (const button of $('#places').querySelectorAll('button')) {
    button.setAttribute('aria-pressed', button.dataset.id === place?.name ? 'true' : 'false');
  }
  draw();
}

function describe(place) {
    $('#focus').textContent = place.name;
    $('#detail').textContent = place.info + (place.classic ? '' : ' · ' + number(place.cells.length) + ' tiles');
    $('#classic').hidden = !place.classic;
    if (place.classic) $('#classic').href = '/v1/atlas-classics/' + encodeURIComponent(place.classic);
}

function list() {
  const match = $('input').value.trim().toLowerCase();
  const items = document.createDocumentFragment();
  let group;
  for (const place of places) {
    if (!(place.name+' '+place.info).toLowerCase().includes(match)) continue;
    if (place.group !== group) {
      const title = document.createElement('h2');
      title.className = 'group'+(place.preview ? ' preview' : '');
      title.textContent = group = place.group;
      items.append(title);
    }
    const button = document.createElement('button'), title = document.createElement('span');
    const info = document.createElement('small');
    button.className = 'place';
    button.dataset.id = place.name;
    button.setAttribute('aria-pressed', String(place === selected));
    title.textContent = place.name;
    info.textContent = place.info;
    title.append(info);
    button.append(title);
    button.onclick = () => {
      select(place);
      if (width === $('.board').clientWidth) canvas.scrollIntoView({block:'nearest'});
    };
    items.append(button);
  }
  if (!items.childNodes.length) {
    const empty = document.createElement('p');
    empty.textContent = 'No locations found.';
    items.append(empty);
  }
  $('#places').replaceChildren(items);
}
$('input').oninput = list;

function update(base, pack, community, mapped = [], classics = []) {
  const state = JSON.stringify([base,pack,community,mapped,classics,streaming]);
  if (current === state) return;
  $('#stream').hidden = !streaming;
  const {bundled} = base, {routes,tiles} = pack;
  const index = new Map();
  function add(row, field) {
    const id = key(row);
    if (!index.has(id)) index.set(id, {x:row[0], y:row[1]});
    const cell = index.get(id);
    cell[field] = row;
    const line = field === 'preview' ? row[4] : row[2];
    if (line) cell.roads = new Path2D(line);
  }
  bundled.forEach(row => add(row,'bundled'));
  community.forEach(row => add(row,'approved'));
  mapped.forEach(row => add(row,'mapped'));
  tiles.forEach(row => add(row,'preview'));
  const outline = new Path2D();
  for (const ring of base.land) {
    for (const [i,[lon,lat]] of ring.entries()) {
      outline[i ? 'lineTo' : 'moveTo']((lon+180)*16384/360,8192*(1-Math.asinh(Math.tan(lat*Math.PI/180))/Math.PI));
    }
    outline.closePath();
  }
  land = outline;
  cells = index;
  places = [{group:'In game',name:'Hamburg · Süderelbe',info:'Germany · Bundled scenery',cells:bundled}];
  const regions = new Map();
  for (const row of community) {
    const id = row.map(n => Math.floor(n/32)).join(' / ');
    if (!regions.has(id)) regions.set(id,[]);
    regions.get(id).push(row);
  }
  for (const rows of regions.values()) {
    const [x,y] = rows[0], lon = (x+.5)*360/16384-180;
    const lat = Math.atan(Math.sinh(Math.PI*(1-(y+.5)/8192)))*180/Math.PI;
    places.push({group:'In game',name:lat.toFixed(2)+'°, '+lon.toFixed(2)+'°',info:'Community scenery',cells:rows});
  }
  for (const route of classics) {
    const done = route.cells.filter(row => cells.get(key(row))?.mapped).length;
    places.push({group:'Featured routes',name:route.name,preview:true,cells:route.cells,classic:route.id,
      info:route.country+' · '+(route.metres/1000).toFixed(1)+' km · '+done+'/'+route.cells.length+' mapped'});
  }
  for (const route of routes) {
    places.push({group:'Atlas previews',name:route.name,preview:true,cells:route.cells,
      info:route.country+' · '+route.category+' · '+(route.metres/1000).toFixed(1)+' km'});
  }
  const areas = new Map();
  for (const row of mapped) {
    const id = row.map(n => Math.floor(n / 128)).join('/');
    if (!areas.has(id)) areas.set(id, []);
    areas.get(id).push(row);
  }
  for (const rows of areas.values()) {
    const [x,y] = rows[0], lon = (x+.5)*360/16384-180;
    const lat = Math.atan(Math.sinh(Math.PI*(1-(y+.5)/8192)))*180/Math.PI;
    places.push({group:streaming?'Live Atlas':'Live mapping',preview:!streaming,name:lat.toFixed(2)+'°, '+lon.toFixed(2)+'°',
      info:number(rows.length)+' mapped tiles',cells:rows});
  }
  $('#total').textContent = number(cells.size);
  $('#routes').textContent = number(routes.length);
  $('#distance').textContent = number(Math.round(routes.reduce((n,r) => n+r.metres,0)/1000));
  $('#counts').textContent = [bundled.length+' bundled',community.length+' community',tiles.length+' route tiles',number(mapped.length)+' live tiles'].join(' · ');
  selected = places.find(p => p.name === selected?.name);
  if (!selected) report.hidden = true;
  else if (selected.classic && !$('#classic').hidden) describe(selected);
  list();
  draw();
  current = state;
}

async function read(url, optional = false) {
  const response = await fetch(url,{cache:'no-cache',signal:AbortSignal.timeout(15000)});
  if (optional && response.status === 404) return {routes:[],tiles:[]};
  if (!response.ok) throw Error('Coverage unavailable');
  if (url === '/v1/atlas-coverage') streaming = response.headers.get('X-Atlas-Streaming') === '1';
  return response.json();
}
async function refresh() {
  if (checking || document.hidden) return;
  checking = true;
  const status = $('#status');
  try {
    update(...await Promise.all([read('/assets/atlas.json'),read('/assets/previews.json',true),read('/v1/coverage'),...['atlas-coverage','atlas-classics'].map(path => read('/v1/'+path,true).then(data => Array.isArray(data) ? data : []))]));
    status.textContent = 'Checked '+new Date().toLocaleTimeString()+' · Refreshes every minute';
    status.className = 'ok';
  } catch {
    status.textContent = (current ? 'Showing previous coverage.' : 'Coverage unavailable.')+' Retrying in a minute.';
    status.className = '';
  } finally { checking = false; }
}

const sx = x => width/2+(x-cx)*scale, sy = y => height/2+(y-cy)*scale;
function draw() {
  if (!width || !land) return;
  ctx.clearRect(0,0,width,height);
  pins = [];
  if (scale < 2) {
    ctx.save();
    ctx.translate(sx(0),sy(0));
    ctx.scale(scale,scale);
    ctx.fillStyle = '#374a50';
    ctx.fill(land,'evenodd');
    ctx.restore();
  }
  let step = 1;
  while (step*scale < 46) step *= 2;
  ctx.beginPath();
  for (let x=sx(0)%(step*scale); x<width; x+=step*scale) {ctx.moveTo(x,0);ctx.lineTo(x,height);}
  for (let y=sy(0)%(step*scale); y<height; y+=step*scale) {ctx.moveTo(0,y);ctx.lineTo(width,y);}
  ctx.strokeStyle = '#c9e6ef14';ctx.lineWidth = 1;ctx.stroke();

  if (scale < 2) {
    // At global scale, merge nearby places into a single clickable marker.
    for (const place of places) {
      const x = sx(place.cells.reduce((n,row)=>n+row[0]+.5,0)/place.cells.length);
      const y = sy(place.cells.reduce((n,row)=>n+row[1]+.5,0)/place.cells.length);
      if (x < -15 || y < -15 || x > width+15 || y > height+15) continue;
      let pin = pins.find(p=>Math.hypot(p.x-x,p.y-y)<30);
      if (!pin) { pin = {x,y,items:[]}; pins.push(pin); }
      pin.items.push(place);
    }
    for (const {x,y,items} of pins) {
      const multi = items.length>1, colour = items[0].preview ? preview : game;
      ctx.fillStyle = colour+'32';
      ctx.beginPath();ctx.arc(x,y,multi?19:13,0,Math.PI*2);ctx.fill();
      ctx.fillStyle = colour;ctx.strokeStyle = '#171d22';ctx.lineWidth = 1.5;
      ctx.beginPath();ctx.arc(x,y,multi?13:6,0,Math.PI*2);ctx.fill();ctx.stroke();
      ctx.font = 'bold 12px "DM Sans", sans-serif';
      ctx.fillStyle = '#101419';ctx.textAlign = 'center';
      if (multi) ctx.fillText(items.length,x,y+4);
      if (width>550) {
        const name = multi ? (items.every(p=>p.info.startsWith('South Africa'))?'Cape Peninsula':'') : items[0].name.split(' · ')[0];
        ctx.lineWidth = 4;
        ctx.strokeText(name,x,y+27);ctx.fillStyle = 'white';ctx.fillText(name,x,y+27);
      }
    }
    return;
  }

  const focus = selected && new Set(selected.cells.map(key));
  const size = Math.max(2,scale-1);
  if (selected?.classic) {
    ctx.strokeStyle = '#ffae81';
    ctx.lineWidth = 1;
    for (const row of selected.cells) {
      if (!cells.get(key(row))?.mapped) ctx.strokeRect(sx(row[0]),sy(row[1]),size,size);
    }
  }
  for (const [id,c] of cells) {
    const x = sx(c.x), y = sy(c.y);
    if (x < -size || y < -size || x > width || y > height) continue;
    ctx.globalAlpha = !focus || focus.has(id) ? 1 : .24;
    ctx.fillStyle = c.bundled || c.approved || (c.mapped && streaming) ? game : preview;
    ctx.fillRect(x,y,size,size);
    if ((c.preview || (c.mapped && !streaming)) && (c.bundled || c.approved || (c.mapped && streaming))) {
      ctx.fillStyle = preview;
      ctx.beginPath();ctx.moveTo(x,y);ctx.lineTo(x+size,y);ctx.lineTo(x,y+size);ctx.fill();
    }
    if (c.roads && size >= 10) {
      ctx.save();
      ctx.translate(x,y);
      ctx.scale(size/64,size/64);
      ctx.strokeStyle = '#141d24a8';
      ctx.lineWidth = Math.max(.48,50/size);
      ctx.stroke(c.roads);
      ctx.restore();
    }
  }
  ctx.globalAlpha = 1;
}

function zoom(factor, x=width/2, y=height/2) {
  const previous = scale;
  scale = Math.min(160,Math.max(minimum,scale*factor));
  if (scale === minimum) return world();
  cx += (x-width/2)*(1/previous-1/scale);
  cy += (y-height/2)*(1/previous-1/scale);
  draw();
}
function pick(x,y) {
  if (scale<2) {
    const pin = pins.find(p=>Math.hypot(p.x-x,p.y-y)<20);
    if (!pin) return zoom(2,x,y);
    if (pin.items.length===1) return select(pin.items[0]);
    const rows = new Map(pin.items.flatMap(p=>p.cells.map(c=>[key(c),c])));
    return select({name:pin.items.length+' locations',cells:[...rows.values()],info:'Shared coverage'});
  }
  const i = Math.floor(cx+(x-width/2)/scale), j = Math.floor(cy+(y-height/2)/scale);
  if (i<0 || j<0 || i>=16384 || j>=16384) return;
  const c = cells.get(key([i,j]));
  if (!c) return zoom(2,x,y);
  const sources = [c.bundled && 'Bundled',c.approved && 'Community',c.preview && 'Atlas preview',c.mapped && (streaming?'Live Atlas':'Live mapping')].filter(Boolean);
  $('#classic').hidden = true;
  $('#focus').textContent = sources.join(' + ');
  $('#detail').textContent = '14 / '+i+' / '+j+(c.preview?' · '+number(c.preview[2])+' tree crowns · '+number(c.preview[3])+' building parts':'');
  report.hidden = false;
}
let drag;
canvas.onpointerdown = e => {
  if (!e.isPrimary) return;
  canvas.setPointerCapture(e.pointerId);
  drag = {x:e.offsetX,y:e.offsetY,cx,cy};
};
canvas.onpointermove = e => {
  if (!drag || !e.isPrimary) return;
  cx = drag.cx-(e.offsetX-drag.x)/scale;
  cy = drag.cy-(e.offsetY-drag.y)/scale;
  draw();
};
canvas.onpointerup = e => {
  if (!drag || !e.isPrimary) return;
  if (Math.hypot(e.offsetX-drag.x,e.offsetY-drag.y)<5) pick(e.offsetX,e.offsetY);
  drag = null;
};
canvas.onpointercancel = () => {drag=null;};
canvas.addEventListener('wheel',e=>{
  if (e.deltaY>0 && scale===minimum) return;
  e.preventDefault();
  zoom(e.deltaY<0?1.55:1/1.55,e.offsetX,e.offsetY);
},{passive:false});
canvas.onkeydown = e => {
  const k = e.key;
  if (k==='+' || k==='=') zoom(2);
  else if (k==='-') zoom(.5);
  else if (k==='Home') world();
  else if (k==='ArrowLeft') cx -= 60/scale;
  else if (k==='ArrowRight') cx += 60/scale;
  else if (k==='ArrowUp') cy -= 60/scale;
  else if (k==='ArrowDown') cy += 60/scale;
  else return;
  e.preventDefault();
  draw();
};
$('#world').onclick = world;
$('#plus').onclick = () => zoom(2);
$('#minus').onclick = () => zoom(.5);
new ResizeObserver(()=>{
  const fit = !scale || scale===minimum;
  width = canvas.clientWidth; height = canvas.clientHeight;
  const dpr = Math.min(2,window.devicePixelRatio || 1);
  canvas.width = width*dpr; canvas.height = height*dpr;
  ctx.setTransform(dpr,0,0,dpr,0,0);
  minimum = Math.min(width/16100,height/8100);
  if (fit) world();
  else if (selected) select(selected);
  else draw();
}).observe(canvas);
document.fonts.ready.then(draw);
document.addEventListener('visibilitychange',refresh);
window.addEventListener('online',refresh);
setInterval(refresh,60000);
refresh();
