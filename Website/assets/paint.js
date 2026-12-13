// The three stacked layers come from scripts/bike-paint.swift. Only pixels
// affected by frame paint or contrasting decals are opaque in the mask.
const width = 960, height = 560, layer = width * height * 4;
const previews = new WeakMap();

async function image(file) {
  const img = new Image();
  img.src = "/assets/" + file + ".webp";
  await img.decode();
  return img;
}

async function loadMask(id) {
  const mask = await image("paint-" + id);
  const buffer = document.createElement("canvas");
  buffer.width = width;
  buffer.height = height * 3;
  const ctx = buffer.getContext("2d");
  ctx.drawImage(mask, 0, 0);
  const {data} = ctx.getImageData(0, 0, width, height * 3);
  buffer.width = 0;
  const pixels = [];
  for (let i = 0; i < layer; i += 4) {
    if (data[i + 3]) pixels.push(i);
  }
  return {data, pixels};
}

// Cache only the current bike on each canvas. An earlier image decode must
// never overwrite a later colour choice or a return to the stock finish.
export async function paint(canvas, bike, color) {
  let preview = previews.get(canvas);
  if (preview?.id !== bike.id) {
    preview = {id:bike.id, stock:image("bike-" + bike.id).catch(() => null), revision:0};
    previews.set(canvas, preview);
  }
  const revision = ++preview.revision;
  const stale = () => preview !== previews.get(canvas) || revision !== preview.revision;
  const custom = /^#[0-9a-f]{6}$/i.test(color);
  if (custom) preview.mask ??= loadMask(bike.id).catch(() => null);

  const stock = await preview.stock;
  if (stale()) return;
  if (!stock) {
    previews.delete(canvas);
    canvas.getContext("2d").clearRect(0, 0, canvas.width, canvas.height);
    throw new Error("Missing bike image");
  }
  if (canvas.width !== width) canvas.width = width;
  if (canvas.height !== height) canvas.height = height;
  const ctx = canvas.getContext("2d");
  if (!preview.frame || !custom) ctx.drawImage(stock, 0, 0);
  if (!custom) return;
  const mask = await preview.mask;
  if (stale()) return;
  if (!mask) {
    preview.mask = null;
    throw new Error("Missing frame mask");
  }

  const rgb = [1,3,5].map(i => parseInt(color.slice(i, i + 2), 16));
  // Match BikeMesh.contrast's switch from cream to dark lettering.
  const light = 3 * rgb[0] + 6 * rgb[1] + rgb[2] >= 1270;
  const base = light ? 2 * layer : 0;
  const scale = rgb.map(value => (value - (light ? 128 : 0)) / 126);
  preview.frame ??= ctx.getImageData(0, 0, width, height);
  const result = preview.frame.data;
  const {data, pixels} = mask;
  for (const i of pixels) {
    for (let c = 0; c < 3; c++) {
      const k = i + c;
      result[k] = data[base + k] + (data[layer + k] - data[k]) * scale[c];
    }
  }
  ctx.putImageData(preview.frame, 0, 0);
}
