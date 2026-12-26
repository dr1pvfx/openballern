import { grandPrix } from "./grandprix.js";

// Lap length in km, ascent in m and the same elevation harmonics as RideRoute.swift.
export const worlds = [
  ["azure", "Azure Coast", 8, 116, "A sunny coastal road passes a lighthouse", [[24, 2, -.3], [-7, 4, .6 + Math.PI/2], [-3.5, 7, .2], [1.15, 14, 2.45]]],
  ["alpine", "Alpine Divide", 24, 402, "A high pass curves around a wall of snow", [[142, 1, -1.25], [54, 2, 1.74], [21, 5, 2.26], [6.5, 13, -1.15], [2.3, 25, .23]]],
  ["canyon", "Copper Canyon", 16, 293, "A desert road bends between rust-colored cliffs", [[53, 2, -.65], [21, 4, 2.58], [8.3, 9, -1.65], [3.2, 19, 1.8]]],
  ["blossom", "Blossom Valley", 6, 52, "Petals scatter across a tree-lined valley road", [[9.8, 2, 1.2], [4.5, 4, -1.7], [1.1, 9, 1.1]]],
  ["fjord", "Glacier Fjord", 12, 184, "A straight shoreline road beneath glacier cliffs", [[21, 3, 1.9], [10.5, 6, -1.3], [3.8, 11, .2], [1.75, 17, 2.1]]],
  ["dunes", "Suncrest Dunes", 4, 21, "A hot air balloon above a palm-lined desert road", [[4, 2, -1.7], [1.7, 4, 1.4], [.65, 7, 1.47]]],
  ["ember", "Ember Ridge", 20, 435, "A winding road through red volcanic hills", [[82, 2, -1.8], [43, 3, .07], [10.4, 8, 2.5], [3.8, 17, 1.1]]],
  ["midnight", "Midnight Circuit", 10, 45, "Neon road markings lead into a city at night", [[4.5, 3, -.6], [2.1, 6, 2.64], [1.2, 12, -2.16]]]
];

// Companion lists every rideable course. Each course has its own ID and uses
// the preview image of its world. The landing gallery keeps one view per world.
export const virtualCourses = [
  ...worlds.map(([id, name, km, up]) => [id, name, km, up, id]),
  ["neonstraight", "Neon Straight", 5, 0, "midnight"],
  ["polarstraight", "Polar Straight", 10, 0, "fjord"],
  ["coaststraight", "Coast Straight", 20, 0, "azure"],
  ["desertstraight", "Desert Straight", 40, 0, "dunes"],
  ["petalpath", "Petal Path", 3, 0, "blossom"],
  ["snowline", "Snowline", 8, 0, "alpine"],
  ["lavaflow", "Lava Flow", 15, 0, "ember"],
  ["copperflats", "Copper Flats", 25, 0, "canyon"],
  ["neonsprint", "Neon Sprint", 2, 6, "midnight"],
  ["cinderkick", "Cinder Kick", 5, 91, "ember"],
  ["oasisrollers", "Oasis Rollers", 7, 45, "dunes"],
  ["orchardhills", "Orchard Hills", 9, 109, "blossom"],
  ["mesasteps", "Mesa Steps", 10, 170, "canyon"],
  ["glacierrise", "Glacier Rise", 11, 88, "fjord"],
  ["beaconroad", "Beacon Road", 13, 82, "azure"],
  ["summitpass", "Summit Pass", 17, 501, "alpine"],
  ["glenmore", "Glenmore Velodrome", 0.4, 0, "glenmore"],
  ...grandPrix
];

export function courseLabel([, name, km, up]) {
  if (km === undefined) return name; // Imported GPX
  if (up === null) return `${name} · ${km.toFixed(3)} km`;
  const distance = km < 1 ? `${Math.round(km * 1000)} m` : `${km} km`;
  return `${name} · ${distance} / ${up === 0 ? "Flat 0%" : up + " m"}`;
}
