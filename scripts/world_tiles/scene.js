import * as T from 'three'

const palette = {
  brick: [0xb87858, 0xb96c4c, 0x99533d, 0xcd9871, 0xdda779, 0xe6d7bd],
  plaster: [0xe8dbc4, 0xe7d2af, 0xe2dfd3, 0xf2e5d1, 0xd1bb93, 0xbb785a],
  industrial: [0xb8bfc0, 0x98a4a7, 0xccc6bc],
  concrete: [0xccc2ae, 0xe1dfd5, 0xc3b7a3],
  mixed: [0xc17759, 0xead8b8, 0xe2dac9, 0xa65840, 0xbc8668, 0xc6ab8b],
}
const leaf = [0x557735, 0x75963e, 0x63833b, 0x4c732e, 0x84a34d, 0x437044, 0x6a8e44]
const roofs = [0xa55137, 0x665958, 0x784138, 0x555660, 0x8c4c38]
const clamp = T.MathUtils.clamp
const pick = (arr, r) => arr[Math.floor(arr.length * r)]
const color = new T.Color()
const tau = Math.PI * 2

// One indexed, vertex-coloured mesh per spatial block. Geometry is static after load.
class Blocks {
  constructor() {
    this.parts = new Map()
  }
  at(x, z) {
    const key = Math.floor(x / 180) + ',' + Math.floor(z / 180)
    if (!this.parts.has(key)) this.parts.set(key, { p: [], c: [], i: [] })
    this.part = this.parts.get(key)
  }
  face(points, rgb, shade = 1, indices = null) {
    const { p, c, i } = this.part,
      offset = p.length / 3
    color.set(rgb).multiplyScalar(shade)
    for (const point of points) {
      p.push(...point)
      c.push(color.r, color.g, color.b)
    }
    if (indices) for (const n of indices) i.push(offset + n)
    else for (let j = 2; j < points.length; j++) i.push(offset, offset + j - 1, offset + j)
  }
  pole(x, y, z, h, r, r2, rgb) {
    const points = []
    for (let i = 0; i < 5; i++) {
      const a = (i * tau) / 4,
        u = Math.cos(a),
        v = Math.sin(a)
      points.push([x + r * u, y, z + r * v], [x + r2 * u, y + h, z + r2 * v])
      if (i) this.face([points[2 * i - 2], points[2 * i - 1], points[2 * i + 1], points[2 * i]], rgb)
    }
  }
  flush(scene) {
    const mat = new T.MeshStandardMaterial({
      side: T.DoubleSide,
      vertexColors: true,
      flatShading: true,
      roughness: 1,
    })
    for (const { p, c, i } of this.parts.values()) {
      if (!i.length) continue
      const g = new T.BufferGeometry()
      g.setAttribute('position', new T.Float32BufferAttribute(p, 3))
      g.setAttribute('color', new T.Float32BufferAttribute(c, 3))
      g.setIndex(i)
      const mesh = new T.Mesh(g, mat)
      mesh.castShadow = mesh.receiveShadow = true
      g.computeBoundingSphere()
      scene.add(mesh)
    }
    this.parts.clear()
  }
}

export function height(heights, u, v) {
  const a = clamp(u * 64, 0, 64),
    b = clamp(v * 64, 0, 64)
  const i = Math.min(63, Math.floor(a)),
    j = Math.min(63, Math.floor(b)),
    k = 65 * j + i
  const s = a - i,
    t = b - j
  // Match the exact diagonal of the rendered terrain.
  return s + t <= 1
    ? heights[k] * (1 - s - t) + heights[k + 1] * s + heights[k + 65] * t
    : heights[k + 66] * (s + t - 1) + heights[k + 65] * (1 - s) + heights[k + 1] * (1 - t)
}

async function surface(scene, tile, details, X, Z, size) {
  const canvas = document.createElement('canvas'),
    ctx = canvas.getContext('2d')
  const n = (canvas.width = canvas.height = 1024)
  ctx.fillStyle = '#9fad73'
  ctx.fillRect(0, 0, n, n)
  if (details.ground) {
    const im = new Image()
    im.src = 'data:image/jpeg;base64,' + details.ground
    await im.decode()
    ctx.drawImage(im, 0, 0, n, n)
    const pixels = ctx.getImageData(0, 0, n, n),
      a = pixels.data
    // Keep garden boundaries and driveways, reduce baked-in shadows and roof ghosts.
    for (let i = 0; i < a.length; i += 4) {
      const green = a[i + 1] > a[i] * 1.04 && a[i + 1] > a[i + 2] * 1.09
      const l = Math.round((a[i] + a[i + 1] + a[i + 2]) / 75) * 9
      a[i] = (green ? 92 : 118) + l
      a[i + 1] = (green ? 117 : 115) + l
      a[i + 2] = (green ? 58 : 99) + l
    }
    ctx.putImageData(pixels, 0, 0)
  }
  const cover = { grass: '#9bb865', forest: '#69854b', park: '#86ac5b', farm: '#cbb877', water: '#5496a1' }
  for (const kind of Object.keys(cover)) {
    ctx.globalAlpha = details.ground && kind !== 'water' ? 0.4 : 1
    ctx.fillStyle = cover[kind]
    for (const obj of tile.objects)
      if (obj.kind === kind) {
        ctx.beginPath()
        for (const [u, v] of obj.points) ctx.lineTo(u * n, v * n)
        ctx.fill()
      }
  }
  ctx.globalAlpha = 1
  for (const [u, v, h, w] of details.trees || []) {
    const r = ((w || 6) * 0.8 * n) / size
    const gradient = ctx.createRadialGradient(u * n, v * n, 0, u * n, v * n, r)
    gradient.addColorStop(0, '#1c322568')
    gradient.addColorStop(1, '#24362200')
    ctx.fillStyle = gradient
    ctx.fillRect(u * n - r, v * n - r, 2 * r, 2 * r)
  }
  const texture = new T.CanvasTexture(canvas)
  texture.colorSpace = T.SRGBColorSpace
  texture.anisotropy = 4
  const mesh = new T.PlaneGeometry(size, size, 64, 64)
  mesh.rotateX(-Math.PI / 2)
  tile.heights.forEach((v, i) => mesh.attributes.position.setY(i, v))
  mesh.computeVertexNormals()
  const land = new T.Mesh(mesh, new T.MeshLambertMaterial({ map: texture }))
  land.position.set(X + size / 2, 0, Z + size / 2)
  land.receiveShadow = true
  scene.add(land)
  return canvas
}

export async function landscape(scene, record, origin, size) {
  const { tile, details: d } = record
  const X = (tile.x - origin[0]) * size,
    Z = (tile.y - origin[1]) * size
  const ground = (x, z) => height(tile.heights, (x - X) / size, (z - Z) / size)
  const plan = await surface(scene, tile, d, X, Z, size)
  const blocks = new Blocks()
  let seed = (tile.x * 16384 + tile.y) | 0
  function random() {
    seed = (Math.imul(seed, 1664525) + 1013904223) | 0
    return (seed >>> 0) / 4294967296
  }
  const ways = [...(d.ways || [])]
  const trees = [...(d.trees || [])]
  for (const { kind, points } of tile.objects) {
    if (kind === 'river' || (!d.ways?.length && ['road', 'cycleway', 'path'].includes(kind)))
      ways.push([kind, kind === 'road' ? 5.7 : 2, points])
    if (kind === 'tree' && !d.trees?.length) trees.push([...points[0], 0, 0])
    if (kind === 'forest' && !d.trees?.length) {
      // Low-cost fallback for coarse map sources with no individual crowns.
      const area = new Path2D()
      for (const [u, v] of points) area.lineTo(u * size, v * size)
      const xs = points.map((p) => p[0]),
        zs = points.map((p) => p[1])
      const ctx = plan.getContext('2d')
      const left = Math.min(...xs),
        top = Math.min(...zs),
        w = Math.max(...xs) - left,
        h = Math.max(...zs) - top
      for (let j = 0; j < (w * h * size * size) / 145 && trees.length < 5000; j++) {
        const u = left + random() * w,
          v = top + random() * h
        if (ctx.isPointInPath(area, u * size, v * size)) trees.push([u, v, 0, 0])
      }
    }
  }
  const roads = []
  for (const [kind, width, path, sidewalk] of ways) {
    const barrier = ['wall', 'hedge', 'fence'].includes(kind)
    const major = ['primary', 'secondary', 'trunk', 'motorway', 'tertiary'].includes(kind)
    const walk = ['steps', 'cycleway', 'path', 'footway', 'pedestrian'].includes(kind)
    const river = kind === 'river'
    const rgb = river ? 0x5698a3 : walk ? 0xc0ad94 : kind === 'service' ? 0x99978c : 0x696b6b
    const p = path.map(([u, v]) => [X + size * u, Z + size * v])
    if (!barrier && !river && !walk) roads.push([p, width])
    for (let i = 1; i < p.length; i++) {
      const [x, z] = p[i - 1],
        [xx, zz] = p[i]
      const length = Math.hypot(xx - x, zz - z)
      if (length < 0.01) continue
      const dx = (xx - x) / length,
        dz = (zz - z) / length
      blocks.at(x, z)
      const point = (s, w, h) => {
        const a = x + s * dx - dz * w,
          b = z + s * dz + dx * w
        return [a, ground(a, b) + h, b]
      }
      function band(a, b, w1, w2, h1, h2, c) {
        blocks.face([point(a, w1, h1), point(a, w2, h2), point(b, w2, h2), point(b, w1, h1)], c)
      }
      if (barrier) {
        const h = kind === 'hedge' ? 1.5 : 1.05,
          c = kind === 'hedge' ? 0x50703a : 0x978370
        band(0, length, 0, 0, 0, h, c)
        if (kind === 'hedge') band(0, length, -0.4, 0.4, h, h, c)
        continue
      }
      const r = width / 2,
        y = river ? 0.04 : walk ? 0.09 : kind === 'service' ? 0.13 : major ? 0.21 : 0.17
      const n = Math.ceil(length / 4)
      for (let j = 0; j < n; j++) {
        const a = (j * length) / n,
          b = ((j + 1) * length) / n
        band(a - (j === 0 ? 0.12 : 0), b + (j === n - 1 ? 0.12 : 0), -r, r, y, y, rgb)
        if (!walk && !river && kind !== 'service') {
          for (const s of [-1, 1]) {
            if (sidewalk === 'both' || sidewalk === (s === 1 ? 'right' : 'left')) {
              band(a, b, s * r, s * r, y - 0.01, y + 0.105, 0x948e81)
              band(a, b, s * r, s * (r + 0.18), y + 0.105, y + 0.105, 0xddd4bd)
              band(a, b, s * (r + 0.18), s * (r + 1.88), y + 0.1, y + 0.1, 0xcac0ad)
              band(a, b, s * (r + 1.88), s * (r + 1.88), y + 0.1, 0, 0x958870)
            } else band(a, b, s * r, s * (r + 0.25), y - 0.01, y - 0.01, 0xb7b4a8)
          }
        }
      }
      if (major)
        for (let j = 0; j < length; j += 8)
          band(j, Math.min(j + 3, length), -0.07, 0.07, y + 0.035, y + 0.035, 0xf1eddc)
      if (!river) {
        const cap = []
        for (let j = 0; j < 12; j++)
          cap.push(point(r * Math.sin((tau * j) / 12), r * Math.cos((tau * j) / 12), y - 0.013))
        blocks.face(cap, rgb)
      }
    }
  }
  blocks.flush(scene)

  function house([outline, roof, walls, tint, paint, detailed = true]) {
    const u = outline.reduce((s, p) => s + p[0], 0) / outline.length / 1e5
    const v = outline.reduce((s, p) => s + p[1], 0) / outline.length / 1e5
    const look = d.look?.[Number(u >= 0.5) + 2 * Number(v >= 0.5)]
    const base = height(tile.heights, u, v)
    blocks.at(X + u * size, Z + v * size)
    const facade = paint || pick(palette[look] || palette.mixed, random())
    const top = tint || pick(roofs, random()),
      roofColor = new T.Color(top)
    roofColor.lerp(new T.Color(0x9d7e6a), 0.12)
    for (const [polys, isRoof] of [
      [roof, true],
      [walls, false],
    ]) {
      for (const poly of polys) {
        const rings = poly.map((ring) =>
          ring.map(([a, b, h]) => [
            X + (a * size) / 1e5,
            base + (h <= 5 && !isRoof ? -1 : h / 100),
            Z + (b * size) / 1e5,
          ]),
        )
        const ring = rings[0],
          a = ring[0]
        const b = ring.reduce(
          (best, p) =>
            Math.hypot(p[0] - a[0], p[2] - a[2]) > Math.hypot(best[0] - a[0], best[2] - a[2]) ? p : best,
          a,
        )
        const len = Math.hypot(b[0] - a[0], b[2] - a[2])
        if (len < 0.02) continue
        const dx = (b[0] - a[0]) / len,
          dz = (b[2] - a[2]) / len
        const flat = rings.map((r) =>
          r.map(([x, y, z]) =>
            isRoof ? new T.Vector2(x, z) : new T.Vector2((x - a[0]) * dx + (z - a[2]) * dz, y),
          ),
        )
        const indices = T.ShapeUtils.triangulateShape(flat[0], flat.slice(1)).flat()
        blocks.face(rings.flat(), isRoof ? roofColor : facade, 0.94 + 0.12 * random(), indices)
        if (!detailed || isRoof || len < 2.6) continue
        const upper = ring.filter((p) => p[1] > base + 1.9).map((p) => p[1] - base)
        if (!upper.length) continue
        const floors = Math.floor((Math.min(...upper) + 0.4) / 2.85)
        const bays = Math.min(20, Math.floor(len / 2.6))
        // Small projected panels on the exterior. Winding in CityGML can vary.
        const side = Math.sign((a[0] - X - u * size) * -dz + (a[2] - Z - v * size) * dx) || 1
        const pane = (s, h, offset = 0.055) => [
          a[0] + s * dx - side * offset * dz,
          base + h,
          a[2] + s * dz + side * offset * dx,
        ]
        const door = len > 5 && len < 18 && random() < 0.42 ? Math.floor(bays * random()) : -1
        for (let row = 0; row < Math.min(14, floors); row++)
          for (let col = 0; col < bays; col++) {
            const s = ((col + 0.5) * len) / bays,
              h = 0.85 + row * 2.85
            const w = 0.54 + random() * 0.23
            if (row === 0 && col === door) {
              blocks.face(
                [pane(s - 0.59, -0.3), pane(s + 0.59, -0.3), pane(s + 0.59, 2.25), pane(s - 0.59, 2.25)],
                0x594738,
              )
              blocks.face(
                [
                  pane(s - 0.35, 1, 0.08),
                  pane(s + 0.35, 1, 0.08),
                  pane(s + 0.35, 2, 0.08),
                  pane(s - 0.35, 2, 0.08),
                ],
                0x879a9d,
              )
              continue
            }
            if (row < 3) {
              blocks.face(
                [
                  pane(s - w - 0.09, h - 0.1, 0.027),
                  pane(s + w + 0.09, h - 0.1, 0.027),
                  pane(s + w + 0.09, h + 1.4, 0.027),
                  pane(s - w - 0.09, h + 1.4, 0.027),
                ],
                0xe4dbce,
              )
            }
            blocks.face(
              [pane(s - w, h), pane(s + w, h), pane(s + w, h + 1.32), pane(s - w, h + 1.32)],
              pick([0x475861, 0x66808a, 0x40525e, 0x7d969c], random()),
            )
          }
      }
    }
  }
  if (d.solids?.length) d.solids.forEach(house)
  else
    for (const obj of tile.objects)
      if (obj.kind === 'building') {
        const outline = obj.points.map(([u, v]) => [u * 1e5, v * 1e5, 0])
        const roof = outline.map(([u, v]) => [u, v, obj.height * 100])
        const walls = outline.map((p, i) => {
          const j = (i + 1) % outline.length
          return [[p, outline[j], roof[j], roof[i]]]
        })
        house([outline, [[roof]], walls, obj.color])
      }
  blocks.flush(scene)

  for (const [u, v, h, w] of trees) {
    const x = X + u * size,
      z = Z + v * size,
      y = ground(x, z)
    blocks.at(x, z)
    const tall = h || 6 + random() * 10,
      r = w ? w * 0.57 : tall * (0.24 + random() * 0.14)
    const c = pick(leaf, random()),
      thin = random() < 0.12
    if (tall > 3.5) blocks.pole(x, y - 0.15, z, tall * 0.65, 0.1 + tall * 0.012, 0.065, 0x644d38)
    const lean = (random() - 0.5) * r * 0.6,
      n = 5 + Math.floor(3 * random()),
      theta = random() * tau
    const crown = [],
      indices = []
    let prev = -1
    for (const [f, rad] of thin
      ? [
          [0.26, 0.2],
          [0.33, 0.75],
          [0.69, 0.44],
          [1, 0],
        ]
      : [
          [0.28, 0],
          [0.42, 0.83],
          [0.7, 1],
          [0.91, 0.64],
          [1, 0],
        ]) {
      const row = crown.length
      for (let j = 0; j < (rad ? n : 1); j++) {
        const a = theta + (j * tau) / n + f,
          b = rad * r * (0.85 + 0.28 * random())
        crown.push([
          x + b * Math.cos(a) + lean * f,
          y + tall * ((tall <= 3.5 ? (f - 0.35) * 1.5 : f) + (rad ? random() * 0.055 : 0)),
          z + b * Math.sin(a),
        ])
      }
      if (prev >= 0)
        for (let j = 0; j < n; j++) {
          const k = (j + 1) % n
          if (!rad) indices.push(prev + j, row, prev + k)
          else if (row - prev === 1) indices.push(prev, row + j, row + k)
          else indices.push(prev + j, row + j, row + k, prev + j, row + k, prev + k)
        }
      prev = row
    }
    blocks.face(crown, c, 0.8 + random() * 0.37, indices)
  }
  for (const [kind, u, v] of d.points || [])
    if (kind === 'street_lamp') {
      const x = X + u * size,
        z = Z + v * size,
        y = ground(x, z)
      blocks.at(x, z)
      blocks.pole(x, y, z, 5.5, 0.095, 0.07, 0x495657)
      blocks.pole(x, y + 5.45, z, 0.3, 0.22, 0.35, 0xffecc0)
    }
  blocks.flush(scene)
  return { X, Z, ground, roads, plan }
}
