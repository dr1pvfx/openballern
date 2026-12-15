// Read-only FTMS Indoor Bike Data. Like BikePackets.indoorReading on Mac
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
  }
  sample(now = performance.now()) {
    const read = key => {
      const field = this.fields[key];
      return field && now - field.at < 3000 ? field.value : null;
    };
    const watts = read("watts"), rpm = read("rpm");
    return watts === null || rpm === null ? null : { watts, rpm, bpm: read("bpm") };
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
      this.channel = channel;
      channel.addEventListener("characteristicvaluechanged", this.receive);
      await channel.startNotifications();
    } catch (error) {
      this.disconnect();
      throw error;
    }
  }
  disconnect() {
    this.channel?.removeEventListener("characteristicvaluechanged", this.receive);
    this.device?.removeEventListener("gattserverdisconnected", this.lost);
    this.device?.gatt.disconnect();
    this.channel = this.device = null;
    this.fields = {};
    this.change();
  }
}
