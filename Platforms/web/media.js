// LiveKit is loaded on demand, from the pinned local build. Opting into
// nearby playback alone never asks for a microphone or camera.
const get=id=>document.getElementById(id);
let sdk;
async function loadSDK() {
  if (!sdk) sdk=import("./livekit.js").then(()=>globalThis.LivekitClient);
  return sdk;
}
export function media() {
  const panel=get("media"), toggle=get("listen"), status=get("media-status");
  const controls=get("broadcast"), video=get("video"), talk=get("talk");
  let generation=0, enabled=false, lastState=0, requested=0, room=null, ready=false;
  let nearby=new Set();
  const levels=new Map();
  let context;
  function adjust(entry) {
    const {id,element}=entry;
    if (element.tagName!=="AUDIO") return;
    const {volume=0,pan=0}=levels.get(id)||{};
    // Route the remote stream through one stereo graph. Keep the attached
    // element as the fallback for browsers with restricted Web Audio.
    if (!entry.source && context?.state==="running" && element.srcObject) {
      try {
        entry.source=context.createMediaStreamSource(element.srcObject);
        entry.balance=context.createStereoPanner();
        entry.level=context.createGain();
        entry.level.gain.value=0;
        entry.source.connect(entry.balance).connect(entry.level).connect(context.destination);
      } catch {
        entry.source?.disconnect();
        entry.source=null;
      }
    }
    const stereo=entry.source && context?.state==="running";
    element.volume=stereo ? 0 : volume;
    if (stereo) {
      entry.level.gain.setTargetAtTime(volume,context.currentTime,.025);
      entry.balance.pan.setTargetAtTime(pan,context.currentTime,.05);
    }
  }
  const attached=new Map(), local=new Map(), pending=new Map();

  function remove(track) {
    const entry=attached.get(track);
    entry?.source?.disconnect();
    entry?.balance?.disconnect();
    entry?.level?.disconnect();
    entry?.element.remove();
    for (const element of track.detach()) element.remove();
    attached.delete(track);
  }
  function restrict() {
    if (!room || !ready) return;
    room.localParticipant.setTrackSubscriptionPermissions(false,
      Array.from(nearby,participantIdentity=>({participantIdentity,allowAll:true})));
    for (const [track,{id}] of attached) if (!nearby.has(id)) remove(track);
    for (const [id,peer] of room.remoteParticipants) {
      for (const publication of peer.trackPublications.values()) publication.setSubscribed(nearby.has(id));
    }
  }
  function stop(kind) {
    pending.delete(kind);
    const track=local.get(kind);
    if (track) {
      local.delete(kind);
      track.stop();
      room?.localParticipant.unpublishTrack(track).catch(()=>{});
    }
    get(kind).setAttribute("aria-pressed","false");
  }
  function leave(reason="") {
    generation++;
    enabled=ready=false;
    requested=0;
    stop("talk"); stop("video");
    if (room) {
      const current=room;
      room=null;
      current.localParticipant.setTrackSubscriptionPermissions(false,[]);
      current.disconnect().catch(()=>{});
    }
    for (const track of attached.keys()) remove(track);
    context?.close().catch(()=>{});
    context=null;
    nearby.clear();
    levels.clear();
    controls.hidden=true;
    toggle.textContent="Join nearby media";
    status.onclick=null;
    status.textContent=reason;
  }
  async function capture(kind) {
    if (!ready || local.has(kind) || pending.has(kind)) return;
    const token={};
    pending.set(kind,token);
    try {
      const api=await loadSDK();
      if (pending.get(kind)!==token) return;
      const track=await (kind==="talk" ? api.createLocalAudioTrack() :
        api.createLocalVideoTrack({resolution:{width:320,height:180,frameRate:15}}));
      if (pending.get(kind)!==token) { track.stop(); return; }
      restrict();
      local.set(kind,track);
      get(kind).setAttribute("aria-pressed","true");
      const publisher=room.localParticipant;
      await publisher.publishTrack(track);
      if (local.get(kind)!==track) {
        track.stop();
        await publisher.unpublishTrack(track);
      }
    } catch {
      if (pending.get(kind)===token) {
        stop(kind);
        status.textContent="Capture unavailable. Check device permissions.";
      }
    }
  }
  talk.onpointerdown=e=>{talk.setPointerCapture(e.pointerId); capture("talk");};
  talk.onlostpointercapture=()=>stop("talk");
  window.addEventListener("keydown",e=>{
    if (ready && !e.repeat && e.code==="KeyT" && !e.target.matches("input,select,textarea")) capture("talk");
  });
  window.addEventListener("keyup",e=>{ if (e.code==="KeyT") stop("talk"); });
  window.addEventListener("blur",()=>stop("talk"));
  video.onclick=()=>pending.has("video") ? stop("video") : capture("video");
  toggle.onclick=()=>{
    if (enabled) { leave(); return; }
    try {
      context=new AudioContext();
      context.resume().catch(()=>{});
    } catch { context=null; }
    enabled=true;
    status.textContent="Connecting…";
    toggle.textContent="Leave media";
  };
  get("media-off").onclick=()=>leave();
  document.addEventListener("visibilitychange",()=>{ if (document.hidden) leave(); });
  setInterval(()=>{if (enabled && performance.now()-lastState>3000) leave("Media stopped. Ride updates lost.");},500);

  return {
    talkEnabled:()=>ready,
    controllerTalk(down){if (down) capture("talk"); else stop("talk");},
    leave(){leave();panel.hidden=true;},
    state(data,riders) {
      lastState=performance.now();
      panel.hidden=!data.voiceAvailable;
      if (panel.hidden && enabled) leave();
      levels.clear();
      for (const rider of riders) if (rider.voiceID && Number.isFinite(rider.range) && rider.range<50)
        levels.set(rider.voiceID,{volume:Math.min(1,Math.max(0,(50-rider.range)/40)),pan:rider.pan});
      for (const entry of attached.values()) adjust(entry);
      const next=new Set(levels.keys());
      if (next.size!==nearby.size || [...next].some(id=>!nearby.has(id))) {
        nearby=next;
        restrict();
      }
    },
    tick(paused) {
      if (paused && enabled) leave("Resume riding before joining media.");
      if (!enabled) return {};
      const now=performance.now();
      const ask=!room && (!requested || now-requested>5000);
      if (ask) requested=now;
      return {voice:true,voiceToken:ask};
    },
    async ticket(data) {
      if (!enabled || !requested || room || !(data.url.startsWith("wss://") ||
        (location.hostname==="127.0.0.1" && /^ws:\/\/127\.0\.0\.1:\d+$/.test(data.url)))) return;
      const token=++generation;
      try {
        const {Room,RoomEvent}=await loadSDK();
        if (generation!==token) return;
        const client=room=new Room();
        client.on(RoomEvent.TrackPublished,()=>{ if (client===room) restrict(); });
        client.on(RoomEvent.TrackSubscribed,(track,publication,peer)=>{
          if (client!==room || !nearby.has(peer.identity)) { publication.setSubscribed(false); return; }
          const element=track.attach();
          element.playsInline=true;
          const entry={id:peer.identity,element};
          adjust(entry);
          get("neighbors").append(element);
          attached.set(track,entry);
        });
        client.on(RoomEvent.TrackUnsubscribed,remove);
        client.on(RoomEvent.Disconnected,()=>{if (client===room) leave("Media disconnected.");});
        client.on(RoomEvent.Reconnecting,()=>{if (client===room) leave("Rejoin media after reconnecting.");});
        await client.connect(data.url,data.token,{autoSubscribe:false});
        if (generation!==token) { await client.disconnect(); return; }
        ready=true;
        restrict();
        status.textContent="Listening within 50 m. Hold T to talk.";
        controls.hidden=false;
        if (!client.canPlaybackAudio) {
          status.textContent="Tap to enable sound.";
          status.onclick=()=>client.startAudio();
        }
      } catch {
        if (generation===token) leave("Could not join nearby media.");
      }
    }
  };
}
