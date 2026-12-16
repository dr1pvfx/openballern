// Match ClickProtocol.swift. Keypad frames are complete snapshots. Unknown
// extensions can be skipped, but malformed keypad data must release inputs.
export function decodeClick(data,model="auto") {
  const v1=data[0]===0x37;
  if (v1 ? !["auto","v1"].includes(model) : data[0]!==0x23 || model==="v1") return;
  let i=1;
  function integer() {
    let n=0;
    for (let shift=0;shift<=28;shift+=7) {
      const b=data[i++];
      if (b===undefined || (shift===28 && b>15)) return;
      n+=(b&127)*2**shift;
      if (b<128) return n;
    }
  }
  const fields=[];
  while (i<data.length) {
    const tag=integer(),key=tag>>>3,wire=tag&7;
    const known=key<=(v1?2:1);
    if (!key || (known && (wire || fields[key]!==undefined))) return;
    if (!wire) {
      const value=integer();
      if (value===undefined) return;
      if (known) fields[key]=value;
    } else {
      const size=wire===1?8:wire===5?4:wire===2?integer():undefined;
      if (size===undefined || size>data.length-i) return;
      i+=size;
    }
  }
  const [,a,b]=fields;
  if (v1) {
    if (!fields.length || a>1 || b>1) return;
    return {plus:!a,minus:!b,talk:a===0 && b===0,steer:0};
  }
  if (a===undefined) return;
  return {plus:!(a&4096),minus:!(a&256) || (model!=="left" && !(a&32)),
    talk:!(a&16) && !!(a&0xf000),steer:Number(!(a&4))-Number(!(a&1))};
}

export function clickInput(model,{active,shift,talkEnabled,talk}) {
  let prev={},pending,timer,steer=0,speaking=false,expiry;
  function finish(cancel=false) {
    clearTimeout(timer);
    const step=pending;
    pending=0;
    if (step && !cancel && active()) shift(step);
  }
  function release() {
    finish(true);
    clearTimeout(expiry);
    steer=0;
    if (speaking) talk(false);
    speaking=false;
    // Keep previous raw keys until a real release to prevent stale presses.
  }
  return {
    release,
    get steer(){return steer;},
    receive(data) {
      if (data[0]===255 && data[1]===5) {release();return;}
      if (![0x37,0x23].includes(data[0])) return;
      const next=decodeClick(data,model);
      if (!next) {release();return;}
      const old=prev;
      prev=next;
      if (!active()) {release();return true;}
      if (old.steer!==next.steer) steer=next.steer;
      const v1=data[0]===0x37;
      if (next.talk!==old.talk) {
        const chord=!v1 || !(old.plus||old.minus) || pending;
        if (next.talk && chord && talkEnabled()) {speaking=true;talk(true);}
        else if (speaking) {speaking=false;talk(false);}
      }
      const step=next.plus===next.minus ? 0 : next.plus && !old.plus ? 1 : next.minus && !old.minus ? -1 : 0;
      if (v1 && next.talk) finish(true);
      if (step || !(next.plus||next.minus)) finish();
      if (step && v1 && talkEnabled()) {
        pending=step;
        timer=setTimeout(finish,100);
      } else if (step) shift(step);
      clearTimeout(expiry);
      if (steer || speaking) expiry=setTimeout(release,5000);
      return true;
    }
  };
}

const uuid=n=>"0000000"+n+"-19ca-4651-86e5-fa29dcdd09d1";
export function clickController(bike,callbacks) {
  const get=id=>document.getElementById(id);
  const connect=get("click-connect"),mode=get("click-mode"),status=get("click-status");
  const ptt=get("click-talk"),arrows=get("click-steer");
  let session;
  const release=()=>session?.input.release();
  ptt.onchange=arrows.onchange=release;
  function close(reason) {
    const old=session;
    if (!old) return;
    session=null;
    old.events.abort();
    old.input.release();
    old.device?.gatt.disconnect();
    connect.textContent="Connect Click";
    mode.disabled=ptt.checked=false;
    status.textContent=reason;
  }
  connect.onclick=async()=>{
    if (session) {close("Disconnected");return;}
    const live=session={events:new AbortController(),input:clickInput(mode.value,{
      ...callbacks,talkEnabled:()=>ptt.checked && callbacks.talkEnabled()
    })};
    const options={signal:live.events.signal};
    mode.disabled=true;
    connect.textContent="Cancel";
    status.textContent="Choose a Click controller directly";
    try {
      const device=await navigator.bluetooth.requestDevice({
        filters:[{services:[uuid(1)]},{services:[0xfc82]}],
        optionalServices:[uuid(1),0xfc82,0x1826,0x1818]
      });
      if (live!==session) return;
      if (!/click/i.test(device.name||"") || /kickr|wahoo|zwift hub/i.test(device.name) ||
          [bike.device,bike.strap,bike.cadenceDevice].includes(device)) throw Error();
      live.device=device;
      device.addEventListener("gattserverdisconnected",()=>close("Click disconnected"),options);
      const server=await device.gatt.connect();
      if (live!==session) {if (device!==session?.device) server.disconnect();return;}
      const services=await server.getPrimaryServices();
      if (live!==session) return;
      if (services.some(s=>/^000018(26|18)-/i.test(s.uuid))) throw Error();
      const service=services.find(s=>s.uuid===uuid(1)) || services.find(s=>s.uuid.startsWith("0000fc82-"));
      const command=await service.getCharacteristic(uuid(3));
      for (const id of [2,4]) {
        if (live!==session) return;
        const channel=await service.getCharacteristic(uuid(id));
        if (live!==session) return;
        channel.addEventListener("characteristicvaluechanged",event=>{
          const v=event.target.value, bytes=new Uint8Array(v.buffer,v.byteOffset,v.byteLength);
          if (live.input.receive(bytes)) status.textContent="Click ready";
          else if (bytes[0]===255 && bytes[1]===5) status.textContent="Wake Click or try the right pod";
        },options);
        await channel.startNotifications();
      }
      if (live!==session) return;
      status.textContent="Press a button to test";
      const hello=new TextEncoder().encode(mode.value==="left" ? "RideOn\x02\x03" : "RideOn");
      if (command.properties.writeWithoutResponse) await command.writeValueWithoutResponse(hello);
      else await command.writeValueWithResponse(hello);
      if (live===session) connect.textContent="Disconnect Click";
    } catch (error) {
      if (live===session) close(error.name==="NotFoundError" ? "" : "Could not pair. Select Click directly, separate from the trainer.");
    }
  };
  window.addEventListener("blur",release);
  document.addEventListener("visibilitychange",release);
  window.addEventListener("pagehide",()=>close(""));
  return {release,get steer(){return arrows.checked ? session?.input.steer||0 : 0;}};
}
