// node scripts/tests/ride-graphics.mjs
// scripts/heavy -- node scripts/tests/ride-graphics.mjs --browser (Playwright + Chrome)
import assert from "node:assert/strict";
import { createRequire } from "node:module";
import { fileURLToPath } from "node:url";
import { automaticUHD, ridePowerPreference, rideQuality, rideResolution } from "../../Platforms/web/scene.js";

function adapter(name, limit = 16384) {
  return {
    MAX_TEXTURE_SIZE: 1,
    getExtension: () => name ? {UNMASKED_RENDERER_WEBGL:2} : null,
    getParameter: key => key === 1 ? limit : name
  };
}
const mac = {platform:"MacIntel", hardwareConcurrency:8};
const pc = {userAgentData:{platform:"Windows"}, hardwareConcurrency:12, deviceMemory:8};
const rtx = adapter("ANGLE (NVIDIA, NVIDIA GeForce RTX 4070 Direct3D11)");
assert.equal(ridePowerPreference(undefined,pc),"high-performance");
assert.equal(ridePowerPreference("standard",pc),"default");
assert.equal(ridePowerPreference("auto",{...mac,maxTouchPoints:5}),"default");
assert.equal(ridePowerPreference("uhd",{platform:"Linux x86_64"}),"high-performance");
assert.ok(automaticUHD(rtx,pc));
assert.ok(automaticUHD(adapter("AMD Radeon RX 6800"),pc));
assert.ok(automaticUHD(adapter("ANGLE Metal Renderer: Apple M2 Pro"),mac));
assert.ok(automaticUHD(adapter("Apple GPU"),mac));
assert.ok(!automaticUHD(adapter("Apple M4"),{...mac,maxTouchPoints:5}));
assert.ok(!automaticUHD(rtx,{platform:"Linux x86_64"}));
assert.ok(!automaticUHD(rtx,{...pc,deviceMemory:4}));
assert.ok(!automaticUHD(rtx,{...pc,hardwareConcurrency:4}));
assert.ok(!automaticUHD(adapter("NVIDIA RTX",4096),pc));
for (const name of [null,"Google SwiftShader","Intel UHD Graphics 620","Microsoft Basic Render Driver"]) {
  assert.ok(!automaticUHD(adapter(name),pc));
}
assert.deepEqual(rideResolution(2560,1440,2,true),[3840,2160]);
assert.deepEqual(rideResolution(2560,1440,2,false),[1920,1080]);
assert.deepEqual(rideResolution(1366,768,1,true),[2732,1536]);
assert.deepEqual(rideResolution(1920,1080,1,true),[3840,2160]);
assert.deepEqual(rideResolution(3840,1080,1,true),[3840,1080]);
assert.deepEqual(rideResolution(1440,2560,2,true),[2160,3840]);
assert.deepEqual(rideResolution(0,0,1,true),[1,1]);

const auto = rideQuality(true,"invalid");
assert.equal(auto.mode,"auto");
assert.ok(auto.uhd);
for (let i=0;i<180;i++) assert.ok(!auto.slow(1/60));
for (let i=0;i<25;i++) assert.ok(!auto.slow(.1));
assert.ok(!auto.slow(0));
for (let i=0;i<29;i++) assert.ok(!auto.slow(.1));
assert.ok(auto.slow(.1));
auto.downgrade();
assert.ok(!auto.uhd);
auto.select("auto");
assert.ok(!auto.slow(10));
for (let i=0;i<4;i++) assert.ok(!auto.slow(.5));
assert.ok(auto.slow(.5));
auto.select("uhd");
assert.ok(auto.uhd);
for (let i=0;i<60;i++) assert.ok(!auto.slow(.1));
assert.ok(!rideQuality(true,"standard").uhd);
assert.ok(rideQuality(false,"uhd").uhd);
assert.ok(!rideQuality(false).uhd);

if (process.argv.includes("--browser")) {
  const { chromium } = createRequire(import.meta.url)("playwright");
  const browser = await chromium.launch({channel:"chrome",args:["--enable-unsafe-swiftshader"]});
  try {
    const page = await browser.newPage();
    page.on("console",msg=>console.log(msg.text()));
    await page.route("**/*",route=>{
      const path = new URL(route.request().url()).pathname;
      if (path === "/") return route.fulfill({contentType:"text/html",body:"<canvas style='width:640px;height:360px'></canvas>"});
      if (!["/scene.js","/routes.js"].includes(path)) return route.abort();
      return route.fulfill({path:fileURLToPath(new URL("../../Platforms/web"+path,import.meta.url))});
    });
    await page.goto("http://ride.test/");
    const metrics = await page.evaluate(async () => {
      const {renderer} = await import("./scene.js");
      const {buildTrack,scooterMesh} = await import("./routes.js");
      const scene = buildTrack([{lat:0,lon:0,ele:0,d:0},{lat:.002,lon:0,ele:0,d:222}],222,"test","Test");
      const canvas = document.querySelector("canvas");
      const gl = canvas.getContext("webgl2",{antialias:true});
      // Exercise the real skeletal path on a small procedural mesh.
      const vertices = scooterMesh(), poses = new Float32Array(32*16);
      for (let i=19;i<vertices.length;i+=20) vertices[i]=4;
      for (let i=0;i<16;i+=5) poses[i]=1;
      const draw = renderer(gl,scene,{vertices,poses,radius:.35,phases:1});
      const car = {gap:5,car:true,lane:-2.3};
      function render(traffic,weather) {
        if (!draw(90,0,0,traffic,weather)) throw Error("Unexpected buffering");
        const pixels = new Uint8Array(canvas.width*canvas.height*4);
        gl.readPixels(0,0,canvas.width,canvas.height,gl.RGBA,gl.UNSIGNED_BYTE,pixels);
        if (gl.getError()) throw Error("WebGL error");
        return pixels;
      }
      const standard = render([car]);
      if (!draw.setUHD(true)) throw Error("UHD failed to start");
      const clear = render([]), traffic = render([car]);
      if (canvas.width !== 1280 || canvas.height !== 720) throw Error("Expected supersampling");
      let cast = 0, soft = 0;
      for (let i=0;i<clear.length;i+=4) {
        // The blue car is darker than the lit asphalt in red, brighter
        // in blue. Its cast shadow lowers all three channels together.
        if (clear[i] < 88 || clear[i] > 95 || traffic[i+2] >= clear[i+2] ||
            traffic[i+2] < 84 || traffic[i+1] < 64) continue;
        const drop = clear[i]-traffic[i];
        if (drop > 28) cast++;
        if (drop > 4 && drop < 27) soft++;
      }
      render([car,{gap:3,lane:1,turns:.5,distance:93}],{sky:"cloudy",intensity:.01,east:0,south:0});
      draw.setUHD(false);
      const reset = render([car]);
      // A rejected depth attachment must leave Standard operable.
      gl.checkFramebufferStatus = () => gl.FRAMEBUFFER_UNSUPPORTED;
      if (draw.setUHD(true)) throw Error("Expected fallback");
      const fallback = render([car]);
      draw.dispose();
      return {cast,soft,restored:standard.every((x,i)=>x===reset[i] && x===fallback[i])};
    });
    console.log(metrics);
    assert.ok(metrics.cast > 50 && metrics.soft > 10);
    assert.ok(metrics.restored);
  } finally { await browser.close(); }
}
