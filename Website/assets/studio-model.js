import { add, mix, mul, unit, cross, tau } from "./studio-mesh.js";

const dark = "#18202c",
  rubber = "#11141a",
  alloy = "#b9c5cc",
  white = "#faf6ec";
const sides = [-1, 1];
const shift = (p, x = 0, y = 0, z = 0) => add(p, [x, y, z]);
const delta = (a, b) => add(a, mul(b, -1));

// Resolve inherited colours and stock equipment without writing them back
// as custom overrides. Switching a frame must keep automatic parts automatic.
export function setup(catalog, kit) {
  const build = catalog.builds.find((b) => b.id === kit.catalogueBike);
  const bike =
    catalog.bikes.find((b) => b.id === (build?.base || kit.bonusBike || kit.clubBike)) || catalog.bikes[0];
  const parts = { ...build?.parts };
  if (kit.wheels) {
    delete parts.frontWheel;
    delete parts.rearWheel;
  }
  if (kit.pattern === "1991 Cycling") Object.assign(parts, catalog.cyclingJersey);
  const k = { ...catalog.defaults, ...parts };
  for (const [key, value] of Object.entries(kit)) if (value) k[key] = value;
  k.frameColor ||= catalog.finishes[k.frame] || build?.paint || bike.paint;
  k.skinColor ||= catalog.skin[k.skin];
  for (const key of ["jersey", "shorts", "socks", "helmet"]) k[key + "Color"] ||= catalog.finishes[k[key]];
  k.sleeveColor ||= k.jerseyColor;
  return { bike, build, parts, k, catalog };
}

function wheel(m, { bike, k, catalog }, end) {
  const center = bike[end],
    pivot = center.slice(1);
  const rear = end === "rear",
    radius = center[1];
  const rim = catalog.rims.find((r) => r.name === k[end + "Wheel"]);
  const disc = rear && (rim?.disc ?? (k.wheels === "disc" || (!k.wheels && bike.id === "zwiftRide")));
  const blades = rim?.blades ?? (["tri", "disc"].includes(k.wheels) ? 3 : 0);
  const depth = rim?.[end] || { light: 0.024, deep: 0.06, tri: 0.055, disc: 0.055 }[k.wheels] || bike.rimDepth;
  const tyre = k.tyres ? Number(k.tyres.split(" ").at(-1)) / 1000 : bike.tyre;
  const inner = radius - tyre;
  const point = (r, a, x) => shift(center, x, r * Math.cos(a), r * Math.sin(a));
  function ring(from, to, width, color) {
    for (let i = 0; i < 72; i++) {
      const a = (i * tau) / 72,
        b = ((i + 1) * tau) / 72;
      for (const x of [-width, width])
        m.quad(point(from, a, x), point(from, b, x), point(to, b, x), point(to, a, x), color);
      for (const r of [from, to])
        m.quad(point(r, a, -width), point(r, b, -width), point(r, b, width), point(r, a, width), color);
    }
  }
  ring(inner, radius, tyre * 0.46, rubber);
  ring(inner + 0.002, radius - 0.008, tyre * 0.47, k.sidewallColor || (bike.tanWall ? "#c99759" : "#34343a"));
  ring(disc ? 0 : inner - depth, inner, 0.014, k.rimColor || rim?.tint || dark);
  if (k.rimGraphics === "Twin rings") {
    for (const r of [inner - 0.007, inner - depth + 0.005]) ring(r, r + 0.002, 0.015, k.rimDecalColor || alloy);
  }
  if (!disc) {
    const count = blades || { "Classic 32": 32, "Paired 24": 24, "Radial 18": 18, "Carbon 16": 16 }[k.spokes] || 20;
    const width = blades ? 0.026 : k.spokes === "Aero" ? 0.0024 : 0.00145;
    for (let i = 0; i < count; i++) {
      const a = (tau * i) / count;
      m.tube(
        point(0.012, a, blades ? 0 : i % 2 ? 0.035 : -0.035),
        point(inner - depth + 0.003, a, 0),
        width,
        k.spokeColor || (blades ? dark : "#596473"),
        width * 0.8,
        6,
        pivot
      );
    }
  }
  const hub = { "Crownline 72": 0.025, "Nightglass Silent": 0.03, "Ironbark 40": 0.018 }[k.hubs] || 0.021;
  m.tube(point(0, 0, -0.064), point(0, 0, 0.064), hub, k.hubColor || alloy);
  m.print(shift(center, 0, hub + 0.001), [0.08, 0, 0], [0, 0, -0.018], k.hubName, white);
  if (k.tyreName)
    for (const side of sides)
      m.print(
        point(-radius + tyre / 2, 0, side * tyre * 0.48),
        [0, 0, -side * 0.1],
        [0, 0.016, 0],
        k.tyreName,
        white,
        false,
        pivot
      );
  const guard = k.mudguardLook || k.guards;
  if (guard === "Full" || guard === "Clip-on") {
    const arc = guard === "Full" ? 1.5 : 0.6;
    for (let i = 0; i < 24; i++) {
      const a = arc * (i / 12 - 1),
        b = a + arc / 12;
      const edge = (t, x) => point(radius + 0.021, t, x);
      m.quad(edge(a, -0.028), edge(a, 0.028), edge(b, 0.028), edge(b, -0.028), dark);
    }
  }
  m.tube(
    point(inner - depth, 0, 0),
    point(inner - depth - 0.022, 0, 0),
    0.004,
    k.valveColor || alloy,
    0.004,
    6,
    pivot
  );
  if (k.rimGraphics !== "Blank")
    for (const x of sides) {
      const text = k[end + "RimName"] || k.rimName || rim?.word;
      m.print(
        point(inner - depth / 2, 0, x * 0.0155),
        [0, 0, -x * 0.17],
        [0, Math.min(0.035, depth * 0.85), 0],
        text,
        k.rimDecalColor || (k.rimGraphics === "Stealth" ? "#525868" : white),
        false,
        pivot
      );
    }
  if (!k.noBrakeLook && (k.brakes ? k.brakes.startsWith("Disc") : bike.discBrakes)) {
    const r = k.brakes ? Number(k.brakes.slice(-3)) / 2000 : 0.08;
    m.tube(shift(center, -0.046), shift(center, -0.049), r, k.brakeColor || alloy, r, 32);
    m.tube(shift(center, -0.05), shift(center, -0.051), r * 0.68, dark);
  }
}

function frame(m, { bike, k, catalog }) {
  const { crank, seat, head, crown, rear, front, saddle, grip } = bike;
  const paint = k.frameColor,
    accent = k.frameAccent || "#ff6441";
  const size = bike.steel ? 0.016 : 0.029;
  const down = size * 1.24;
  m.tube(crank, seat, size, paint);
  m.tube(crank, crown, down, paint, down * 0.95);
  m.tube(seat, head, size * 0.8, paint, size);
  m.tube(crown, head, size * 1.2, paint);
  const pattern = k.framePattern || { classic: "Rings", aero: "Split", blade: "Dash", chrono: "Stripes" }[k.bike];
  if (pattern && pattern !== "Solid") {
    const count = { Split: 1, Fade: 1, Stripes: 4, Dash: 6, Rings: 2 }[pattern];
    for (let i = 0; i < count; i++) {
      const t = 0.08 + (i * 0.6) / count;
      m.tube(mix(crank, crown, t), mix(crank, crown, t + 0.34 / count), down + 0.0004, accent);
    }
    m.tube(mix(seat, head, 0.74), head, size * 1.01, accent);
  }
  for (const x of sides) {
    const hub = shift(rear, 0.061 * x);
    m.tube(hub, seat, 0.009, paint, 0.014);
    m.tube(hub, crank, 0.012, paint, 0.018);
    m.tube(
      shift(front, 0.053 * x),
      shift(crown, 0.027 * x),
      k.fork === "Suspension" ? 0.026 : 0.012,
      k.forkColor || paint,
      k.fork === "Aero blade" ? 0.033 : 0.02
    );
    const mark = (a, b, r, text, color, height) => {
      const along = mul(unit(delta(b, a)), x);
      m.print(
        shift(mix(a, b, 0.51), x * (r + 0.001)),
        mul(along, 0.37),
        mul(cross([x, 0, 0], along), height),
        text,
        color
      );
    };
    if (k.decalStyle !== "Blank")
      mark(crank, crown, down, k.frameName || bike.wordmark, k.decalColor || white, down * 1.45);
    mark(seat, head, size, k.topTubeName, k.topTubeColor || white, 0.026);
  }
  m.print(
    shift(mix(crown, head, 0.55), 0, 0, -size * 1.3),
    [-0.045, 0, 0],
    [0, 0.045, 0],
    catalog.logos[k.frameLogo] || k.frameLogo,
    k.logoColor || white,
    true
  );
  m.tube(seat, saddle, k.seatpost === "Aero" ? 0.024 : 0.016, k.postColor || dark);
  m.oval(saddle, [0.071, 0.024, 0.135], k.saddleColor || dark);
  const flat = k.bars ? k.bars === "Flat" : bike.flatBar;
  const stem = [0, grip[1] + 0.015, grip[2] + (flat ? 0 : 0.105)];
  m.tube(head, stem, 0.021, k.stemColor || dark);
  const tape = k.tapeColor || dark;
  for (const side of sides) {
    const hand = [side * grip[0], grip[1], grip[2]];
    const bend = [hand[0], stem[1], stem[2]];
    m.tube(stem, bend, 0.016, tape);
    m.tube(bend, hand, 0.017, tape);
    if (!flat) {
      const drop = shift(hand, k.bars === "Gravel flare" ? side * 0.04 : 0, -0.115, 0.02);
      m.tube(hand, drop, 0.017, tape);
      m.tube(drop, shift(drop, 0, 0, 0.113), 0.017, tape);
      m.tube(hand, shift(hand, 0, 0.045, -0.019), 0.02, k.hoodColor || rubber);
      m.tube(hand, shift(hand, 0, -0.08, -0.03), 0.009, k.leverColor || alloy);
    }
    if (k.bars === "TT extensions")
      m.tube(shift(stem, 0.055 * side), shift(stem, 0.055 * side, 0.045, -0.27), 0.014, tape);
  }
  if (k.computer && k.computer !== "None") m.oval(shift(stem, 0, 0.026, -0.04), [0.034, 0.015, 0.05], dark);
  if (["Single", "Double"].includes(k.bottles)) {
    m.tube(shift(crank, 0, 0.11, -0.06), shift(crank, 0, 0.24, -0.21), 0.036, k.bottleColor || white);
    if (k.bottles === "Double")
      m.tube(shift(crank, 0, 0.115, 0.07), shift(crank, 0, 0.315, 0.113), 0.036, k.bottleColor || white);
  }
  if (k.bag && k.bag !== "None") {
    const pos = {
      "Frame bag": shift(mix(seat, head, 0.4), 0, -0.09),
      "Bar bag": shift(stem, 0, -0.065, -0.07),
      Panniers: shift(rear, 0, 0.13),
      "Saddle roll": shift(saddle, 0, -0.06, 0.08)
    }[k.bag];
    m.oval(pos, k.bag === "Panniers" ? [0.19, 0.14, 0.15] : [0.08, 0.062, 0.105], k.bagColor || dark);
  }
  if (!k.wirelessChain)
    for (const side of sides)
      m.tube(shift(crank, 0.07, 0.094 * side), shift(rear, 0.07, 0.045 * side), 0.005, k.chainColor || alloy);
  const single = bike.singleSpeed || k.singleSpeedLook;
  const cassette = single ? 0.034 : k.cassette?.includes("10–4") ? 0.091 : 0.065;
  m.tube(shift(rear, 0.044), shift(rear, 0.067), cassette, k.cassetteColor || alloy, 0.034, 24);
  if (!single) {
    const label = k.derailleurName || k.groupsetName || k.derailleur || k.groupset;
    m.print(shift(rear, 0.094, -0.06, 0.02), [0, 0.085, -0.027], [0, 0.007, 0.023], label, white);
  }
  m.print(
    shift(crank, 0.098, -0.04),
    [0, 0, -0.131],
    [0, 0.031, 0],
    k.crankName || k.groupsetName || k.crankset || k.groupset,
    dark
  );
  if (k.lights?.includes("Front")) m.oval(shift(stem, 0, 0, -0.057), [0.026, 0.03, 0.025], "#fff4aa");
  if (k.lights?.includes("rear") || k.lights === "Rear")
    m.oval(shift(saddle, 0, -0.024, 0.116), [0.024, 0.02, 0.018], "#ff3131");
  if (k.catalogueBike === "ironingBoard")
    m.oval(shift(mix(seat, head, 0.5), 0, 0.041, 0.09), [0.14, 0.017, 0.425], "#f3d8aa");
  if (!single) m.tube(shift(rear, 0.072), shift(rear, 0.075, -0.12, 0.04), 0.019, dark);
}

function accessories(m, { bike, k }) {
  const { rear, crank, crown, saddle } = bike;
  if (k.underglow) {
    const glow = { Mint: "#49ff94", "Hot pink": "#ff4edb", "Ice blue": "#4abaff", Amber: "#ff9b37" }[k.underglow];
    for (const x of sides)
      m.tube(shift(crank, x * 0.026, -0.036), shift(mix(crank, crown, 0.41), x * 0.026, -0.036), 0.009, glow);
    m.oval([0, 0.002, 0], [0.18, 0.002, 0.36], glow);
  }
  if (k.poolNoodle) {
    const start = shift(rear, 0, rear[1] + 0.09, 0.16);
    m.tube(rear, start, 0.009, alloy);
    m.tube(start, shift(start, -1.5), 0.03, "#ff6859");
  }
  if (k.kidTrailer) {
    const cab = [0, 0.45, rear[2] + 0.89];
    m.tube(rear, shift(cab, 0, -0.19), 0.018, alloy);
    m.oval(cab, [0.31, 0.32, 0.41], "#ff992d");
    m.oval(shift(cab, 0, 0.097, -0.071), [0.308, 0.213, 0.38], dark);
    for (const side of sides) {
      const axle = shift(cab, 0.34 * side, -0.23);
      m.tube(axle, shift(axle, 0.043 * side), 0.22, rubber, 0.22, 32);
      m.tube(axle, shift(axle, 0.045 * side), 0.17, alloy, 0.17, 32);
    }
  }
  if (k.windbreakDiameter) {
    const r = Number(k.windbreakDiameter) / 200;
    const opening = shift(saddle, 0, -0.1, 0.926);
    const point = (i) => shift(opening, r * Math.cos((i * tau) / 12), r * Math.sin((i * tau) / 12));
    const tip = shift(opening, 0, 0, 0.74 * r);
    for (let i = 0; i < 12; i++) {
      m.quad(point(i), point(i + 1), tip, tip, i % 3 ? "#e94f52" : white);
      if (i % 2 === 0) m.tube(shift(saddle, 0, -0.07), point(i), 0.002, alloy, 0.002, 6);
    }
  }
}

// A tapered torso with a local frame for the back number and chest print.
function rider(m, { bike, k, catalog }, hip, shoulder, head, width) {
  const skin = k.skinColor,
    jersey = k.jerseyColor,
    accent = k.accentColor || white;
  const along = unit(delta(shoulder, hip)),
    back = cross([1, 0, 0], along);
  const waist = mix(hip, shoulder, 0.14);
  const band = (t, h, color, r = 0.135) =>
    m.tube(mix(waist, shoulder, t), mix(waist, shoulder, t + h), r * width, color, r * width, 24);
  m.oval(hip, [0.16 * width, 0.113, 0.139], k.shortsColor);
  m.tube(hip, waist, 0.123 * width, k.shortsColor, 0.134 * width, 24);
  m.oval(waist, [0.132*width,0.13*width,0.13*width],k.shortsColor);
  band(0, 1, jersey);
  band(0, 0.055, k.hemColor || accent, 0.137);
  const style = k.jerseyPattern || k.pattern;
  if (!["Plain", "solid"].includes(style)) {
    const n = { Prism: 3, Pulse: 5, Raceway: 2, Sunrise: 6, Dots: 8, signal: 4, checkers: 5 }[style] || 1;
    for (let i = 0; i < n; i++)
      band(0.21 + (0.55 * i) / n, 0.32 / n, i % 2 ? accent : k.graphicColor || dark, 0.136);
  }
  for (const sign of sides) {
    const point = (t) => add(mix(waist, shoulder, t), mul(back, sign * 0.138 * width));
    const mark = (t, w, h, label, logo = false) =>
      m.print(point(t), [w * sign, 0, 0], mul(along, h), label, k.printColor || dark, logo);
    if (sign > 0) {
      if (k.pocketStyle !== "None") band(0.058, 0.17, k.pocketColor || jersey, 0.139);
      if (k.printPanel !== "None" && (k.jerseyName || k.jerseyNumber)) {
        const p = (t) => add(mix(waist, shoulder, t), mul(back, 0.1375 * width));
        m.quad(
          shift(p(0.28), -0.11),
          shift(p(0.28), 0.11),
          shift(p(0.92), 0.11),
          shift(p(0.92), -0.11),
          k.printPanel === "Dark" ? dark : white
        );
      }
      mark(0.81, 0.205, 0.055, k.jerseyName);
      mark(0.58, 0.18, 0.109, k.jerseyNumber);
    } else {
      mark(0.72, 0.205, 0.055, k.chestName);
    }
    if (k.printPlacement === "Both" || sign < 0 === (k.printPlacement === "Chest"))
      mark(0.375, 0.07, 0.07, catalog.logos[k.jerseyLogo] || k.jerseyLogo, true);
  }
  if (k.zipStyle !== "Hidden") {
    const zip = (t) => add(mix(waist, shoulder, t), mul(back, -0.138 * width));
    m.tube(
      zip(k.zipStyle === "Quarter" ? 0.75 : k.zipStyle === "Half" ? 0.5 : 0.04),
      zip(1),
      0.005,
      k.zipColor || dark
    );
  }
  if (k.aeroBra) band(0.62, 0.31, k.accentColor || dark, 0.141);
  m.tube(shoulder, head, 0.066, skin);
  m.tube(
    shoulder,
    mix(shoulder, head, k.collarStyle === "High" ? 0.31 : 0.2),
    0.093,
    k.collarColor || jersey,
    0.077
  );
  if (k.cigarette)
    m.tube(
      shift(head, 0.017, -0.055, -0.099),
      shift(head, 0.037, -0.065, -0.19),
      0.005,
      white,
      k.cigarette === "Equipped" ? 0.005 : 0.009
    );
  const hair = k.hairColor || "#4c3021";
  m.oval(head, [k.faceShape === "Round" ? 0.105 : 0.093, 0.125, 0.11], skin, 24);
  m.oval(shift(head, 0, -0.015, -0.106), [0.018, 0.025, k.nose === "Petite" ? 0.012 : 0.021], skin);
  if (k.beard)
    m.oval(shift(head, 0, -0.086, -0.043), [0.078, k.beard === "Long" ? 0.09 : 0.037, 0.056], k.beardColor || hair);
  m.oval(
    shift(head, 0, -0.055, -0.099),
    [k.expression === "Smile" ? 0.035 : 0.024, 0.006, 0.006],
    k.lipColor || "#904734"
  );
  if (k.hair !== "Shaved") {
    m.oval(shift(head, 0, 0.03, 0.044), [0.098, 0.089, 0.092], hair);
    if (["Long", "Braid", "Ponytail", "Bun"].includes(k.hair))
      m.tube(shift(head, 0, 0.04, 0.11), shift(head, 0, k.hair === "Bun" ? 0 : -0.19, 0.17), 0.042, hair, 0.025);
  }
  const cap = shift(head, 0, 0.103, 0.015);
  m.oval(cap, [0.132, 0.085, k.shell === "aero" ? 0.203 : 0.159], k.helmetColor, 24);
  for (const side of sides) {
    if (k.shell !== "mono") m.oval(shift(cap, 0.049 * side, 0.074), [0.015, 0.009, 0.085], k.helmetTrim || dark);
    m.print(
      shift(cap, 0.133 * side),
      [0, 0, -side * 0.074],
      [0, 0.074, 0],
      catalog.logos[k.helmetLogo] || k.helmetLogo,
      white,
      true
    );
    if (k.sideStyle)
      m.tube(
        shift(waist, 0.133 * width * side),
        shift(shoulder, 0.133 * width * side),
        k.sideStyle === "Panels" ? 0.029 : 0.009,
        accent
      );
    const ear = shift(head, 0.09 * side, -0.012);
    m.tube(shift(cap, side * 0.098), shift(head, side * 0.06, -0.1, -0.034), 0.006, k.strapColor || dark);
    if (k.freckles)
      for (let i = 0; i < (k.freckles === "Light" ? 4 : 9); i++)
        m.oval(
          shift(head, side * (0.032 + i * 0.003), -0.028 + Math.sin(i * 7) * 0.006, -0.101 + i * 0.002),
          [0.002, 0.002, 0.002],
          hair,
          6
        );
    m.oval(ear, [0.019, 0.03, 0.02], skin);
    const glasses = k.glasses !== "None";
    const lens = shift(head, 0.043 * side, 0.009, -0.101);
    m.oval(
      lens,
      glasses
        ? [0.055, k.glasses === "Round" ? 0.044 : 0.032, 0.019]
        : [0.011, k.eyeStyle === "Narrow" ? 0.005 : 0.01, 0.006],
      glasses ? k.lensColor || "#227aa2" : k.eyeColor || dark
    );
    if (!glasses)
      m.tube(
        shift(lens, -0.016, 0.025),
        shift(lens, 0.016, 0.025, k.browStyle === "Arched" ? -0.006 : 0),
        k.browStyle === "Thick" ? 0.006 : 0.003,
        hair
      );
    if (glasses) m.tube(ear, shift(lens, 0.045 * side, 0.018), 0.008, k.eyewearColor || dark);
    const arm = shift(shoulder, 0.155 * side * width);
    const hand = [side * bike.grip[0], bike.grip[1] + 0.016, bike.grip[2]];
    const elbow = shift(mix(arm, hand, 0.54), 0.032 * side, -0.059, 0.063);
    m.tube(shoulder, arm, 0.108, jersey, 0.085);
    m.oval(arm, [0.084, 0.086, 0.084], k.sleeveColor);
    m.tube(arm, elbow, 0.067, skin, 0.043);
    m.oval(elbow,[.05,.05,.05],k.sleeveLength === "Long" ? k.sleeveColor : skin,12);
    m.tube(elbow, hand, 0.05, k.sleeveLength === "Long" ? k.sleeveColor : skin, 0.029);
    const cut = { Cap: 0.26, Race: 0.54, Elbow: 0.88, Long: 1 }[k.sleeveLength] || 0.52;
    const cuff = mix(arm, elbow, cut);
    m.tube(arm, cuff, 0.081, k.sleeveColor, 0.069);
    m.tube(mix(arm, cuff, 0.84), cuff, 0.072, k.cuffColor || accent, 0.071);
    if (k.cuffStyle && k.cuffStyle !== "Plain") {
      m.tube(mix(arm, cuff, 0.75), mix(arm, cuff, 0.82), 0.074, accent);
      if (k.cuffStyle === "Tricolor")
        m.tube(mix(arm, cuff, 0.66), mix(arm, cuff, 0.74), 0.076, k.graphicColor || dark);
    }
    m.print(
      shift(mix(arm, cuff, 0.42), side * 0.081),
      [0, 0, -side * 0.072],
      [0, 0.072, 0],
      catalog.logos[k.sleeveLogo] || k.sleeveLogo,
      k.printColor || white,
      true
    );
    m.oval(hand, [0.038, 0.037, 0.054], k.gloveStyle === "Bare" ? skin : k.gloveColor || dark);
  }
}

export function model(m, setup, profile, showRider) {
  const { bike, k } = setup;
  const height = profile?.height || 178;
  const mass = Math.tanh(((profile?.weight || 75) / (height / 100) ** 2 - 23.7) / 13);
  const width =
    (1 + 0.16 * mass) *
    ({ Slim: 0.88, Athletic: 1, Stocky: 1.13, Strong: 1.09, lean: 0.87, broad: 1.13 }[k.physique || k.build] || 1);
  const stature = Math.max(0.85, Math.min(1.15, height / 178));
  const hip = shift(bike.saddle, 0, 0.1, -0.02);
  const shoulder = shift(hip, 0, 0.34 * stature, -0.39 * stature);
  const head = shift(shoulder, 0, 0.148, -0.135);
  wheel(m, setup, "front");
  wheel(m, setup, "rear");
  frame(m, setup);
  accessories(m, setup);
  if (showRider) rider(m, setup, hip, shoulder, head, width);
  return { hip, shoulder, head, width, showRider, bike, k };
}

export function pedal(m, { bike, k, hip, width, showRider }, phase) {
  const { crank, crankLength } = bike;
  m.tube(shift(crank, 0.054), shift(crank, 0.063), 0.097, k.crankColor || dark, 0.097, 36);
  m.tube(shift(crank, 0.064), shift(crank, 0.065), 0.073, alloy, 0.073, 32);
  for (const side of sides) {
    const hub = shift(crank, 0.074 * side);
    const end = shift(hub, 0, side * crankLength * Math.cos(phase), -side * crankLength * Math.sin(phase));
    m.tube(hub, end, 0.02, k.crankColor || dark, 0.014);
    const foot = shift(end, 0.039 * side);
    m.oval(foot, [0.057, 0.011, k.pedals === "Ridgeform Flat" ? 0.059 : 0.044], k.pedalColor || rubber, 10);
    if (!showRider) continue;
    // Solve the two equal leg segments in the plane of the pedal stroke.
    const joint = shift(hip, 0.105 * side);
    const ankle = shift(foot, 0, 0.085, 0.081);
    const leg = delta(ankle, joint);
    const length = Math.hypot(...leg);
    const reach = Math.hypot(hip[1] - crank[1] + crankLength - 0.085, hip[2] - crank[2] - 0.081) + 0.028;
    const bend = Math.sqrt(Math.max(0, reach ** 2 - length ** 2)) / 2;
    const knee = add(mix(joint, ankle, 0.5), mul(unit([0, -leg[2], leg[1]]), bend));
    m.oval(joint,[0.103*width,0.104*width,0.105*width],k.shortsColor,12);
    m.tube(mix(joint,knee,.65), knee, 0.073 * width, k.skinColor, 0.058);
    m.tube(joint, mix(joint, knee, 0.72), 0.104 * width, k.shortsColor, 0.079 * width);
    m.oval(knee, [0.059, 0.061, 0.061], k.skinColor, 10);
    m.tube(knee, ankle, 0.061 * width, k.skinColor, 0.032);
    m.tube(
      ankle,
      mix(ankle, knee, k.aeroSocks ? 0.7 : { Ankle: 0.18, Mid: 0.38, Tall: 0.65 }[k.sockHeight] || 0.42),
      0.037,
      k.socksColor,
      0.057
    );
    for (const z of [0, 0.036])
      m.tube(
        shift(foot, -0.046, 0.072, z),
        shift(foot, 0.046, 0.072, z),
        k.shoeStyle === "Laces" ? 0.003 : 0.009,
        dark
      );
    m.oval(shift(foot, 0, 0.045, 0.04), [0.051, 0.045, 0.136], k.shoeColor || white, 12);
  }
}
