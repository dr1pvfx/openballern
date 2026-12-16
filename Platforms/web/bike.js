import { Controller } from "./trainer.js";

// FTMS Indoor Bike Data. Like BikePackets.indoorReading on Mac
// and iPad, accept split packets and timestamp each measurement separately.
export function indoorBike(view) {
  if (view.byteLength < 2) return {};
  const flags = view.getUint16(0, true);
  let offset = 2 + (flags & 1 ? 0 : 2) + (flags & 2 ? 2 : 0);
  const fields = {};
  if (flags & 4) {
    if (offset+2 > view.byteLength) return {};
    const rpm = view.getUint16(offset, true);
    if (rpm < 600) fields.rpm = rpm / 2;
    offset += 2;
  }
  if (flags & 8) offset += 2;
  if (flags & 16) offset += 3;
  if (flags & 32) offset += 2;
  if (flags & 64) {
    if (offset+2 > view.byteLength) return {};
    const power = view.getInt16(offset, true);
    if (Math.abs(power) < 5000) fields.watts = Math.max(0, power);
    offset += 2;
  }
  if (flags & 128) offset += 2;
  if (flags & 256) offset += 5;
  if ((flags & 512) && offset < view.byteLength) {
    const bpm = view.getUint8(offset);
    if (bpm > 0 && bpm < 255) fields.bpm = bpm;
  }
  return fields;
}

export function heartReading(view) {
  if (view.byteLength<2) return null;
  const flags=view.getUint8(0);
  if ((flags&6)===4 || ((flags&1) && view.byteLength<3)) return null;
  const bpm=flags&1 ? view.getUint16(1,true) : view.getUint8(1);
  return bpm>=1 && bpm<=254 ? bpm : null;
}

export class Bike {
  constructor(change) {
    this.change = change;
    this.fields = {};
    this.receive = event => {
      if (event.target !== this.channel) return;
      const data = indoorBike(event.target.value);
      for (const [key, value] of Object.entries(data)) this.fields[key] = { value, at: performance.now() };
      this.change();
    };
    this.lost = () => this.disconnect();
    this.heartLost = () => {this.dropHeart(); this.change();};
    this.pulse = event=>{
      if (event.target!==this.heartChannel) return;
      this.heart={value:heartReading(event.target.value),at:performance.now()};
      this.change();
    };
  }
  sample(now = performance.now()) {
    const read = key => {
      const field = this.fields[key];
      return field && now - field.at < 3000 ? field.value : null;
    };
    const watts = read("watts"), rpm = read("rpm");
    const bpm=this.heart && now-this.heart.at<3000 ? this.heart.value : null;
    return watts === null || rpm === null ? null : { watts, rpm, bpm:bpm ?? read("bpm") };
  }
  async connect() {
    const device = await navigator.bluetooth.requestDevice({ filters: [{ services: [0x1826] }] });
    this.device = device;
    device.addEventListener("gattserverdisconnected", this.lost);
    try {
      const server = await device.gatt.connect();
      const service = await server.getPrimaryService(0x1826);
      const channel = await service.getCharacteristic(0x2ad2);
      if (device !== this.device) throw Error("Bike disconnected");
      this.service = service;
      this.channel = channel;
      channel.addEventListener("characteristicvaluechanged", this.receive);
      await channel.startNotifications();
    } catch (error) {
      this.disconnect();
      throw error;
    }
  }
  async pairHeart() {
    const bike=this.device;
    const device=await navigator.bluetooth.requestDevice({filters:[{services:[0x180d]}]});
    if (device===bike || !bike || bike!==this.device) throw Error();
    this.strap=device;
    device.addEventListener("gattserverdisconnected",this.heartLost);
    try {
      const server=await device.gatt.connect();
      const service=await server.getPrimaryService(0x180d);
      const channel=await service.getCharacteristic(0x2a37);
      if (device!==this.strap) {device.gatt.disconnect();return;}
      this.heartChannel=channel;
      channel.addEventListener("characteristicvaluechanged",this.pulse);
      await channel.startNotifications();
    } catch (error) { this.dropHeart();throw error; }
  }
  dropHeart() {
    this.heartChannel?.removeEventListener("characteristicvaluechanged",this.pulse);
    this.strap?.removeEventListener("gattserverdisconnected",this.heartLost);
    this.strap?.gatt.disconnect();
    this.heartChannel=this.strap=this.heart=null;
  }
  async control() {
    if (!this.sample() || this.activating || (this.controller && !this.controller.closed)) return;
    const service=this.service;
    const token=this.activating={};
    try {
      const point=await service.getCharacteristic(0x2ad9);
      const status=await service.getCharacteristic(0x2ada);
      if (this.activating!==token || !this.sample()) return;
      if (!point.properties?.indicate || !point.properties.write || !status.properties?.notify ||
          !point.writeValueWithResponse) throw Error();
      const session=new Controller(point,status,()=>this.disconnect());
      this.controller=session;
      await session.start();
    } finally { if (this.activating===token) this.activating=null; }
  }
  release() {
    this.activating=null;
    this.controller?.release();
  }
  disconnect() {
    this.dropHeart();
    this.controller?.close();
    this.controller=this.activating=this.service=null;
    this.channel?.removeEventListener("characteristicvaluechanged", this.receive);
    this.device?.removeEventListener("gattserverdisconnected", this.lost);
    this.device?.gatt.disconnect();
    this.channel = this.device = null;
    this.fields = {};
    this.change();
  }
}
