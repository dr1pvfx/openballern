import * as T from 'three'
import { landscape, height } from './scene.js'

const el = (id) => document.getElementById(id)
const data = JSON.parse(el('data').textContent)
el('data').remove()
let tiles = data.tiles
const maps = { pro: { tiles } }
if (data.qwen) {
  maps.qwen = { tiles: data.qwen }
  // The builder stores identical photo data only once, in matching tile order.
  for (const [i, tile] of data.qwen.entries()) {
    if (tile.sharedGround) tile.ground = tiles[i].ground
  }
  el('brand').textContent = 'ATLAS'
  el('comparison').hidden = false
}
const { line, focus, size } = data,
  end = line.at(-1),
  length = end[3],
  duration = end[2]
const clamp = T.MathUtils.clamp,
  mix = T.MathUtils.lerp,
  V = T.Vector3,
  tau = 2 * Math.PI
const fmt = (s) => [Math.floor(s / 60), Math.floor(s % 60)].map((n) => String(n).padStart(2, '0')).join(':')
const km = (m) => (m / 1000).toFixed(2)
let dist = 0,
  time = 0,
  playing = false,
  view = 'follow',
  prior = 'follow',
  zoom = 1,
  azimuth = 0,
  pitch = 0
let dirty = true,
  last = 0,
  sunset = false,
  drag,
  notice,
  graphics
const seek = el('seek'),
  world = el('world'),
  aerial = el('aerial'),
  profile = el('profile'),
  mini = el('mini')
el('title').textContent = document.title = data.title
el('credits').textContent = data.credits.join('\n\n')
el('notes').textContent =
  line.length +
  ' recorded points · ' +
  km(length) +
  ' km from GPS · ' +
  fmt(duration) +
  '. Time, location and speed between samples are interpolated. The recorded elevation profile can differ from the terrain model.'
el('total').textContent = '/ ' + km(length) + ' km'
el('duration').textContent = ' / ' + fmt(duration)
seek.max = Math.ceil(length * 10) / 10
// Integrate recorded cadence once, allowing random access even when coasting.
let turns = 0
for (const [i, row] of line.entries()) {
  if (i) {
    const before = line[i - 1]
    const dt = row[2] - before[2],
      ds = row[3] - before[3]
    turns +=
      Number.isFinite(before[5]) && Number.isFinite(row[5])
        ? ds < 0.05
          ? 0
          : ((before[5] + row[5]) * dt) / 120
        : ds / 5.8
  }
  row.push(turns)
}
const departure = line[line.findIndex((p) => p[3] > 0) - 1][2]
const chapters = el('chapters')
const visited = new Set()
for (const row of line) {
  if (!row[6] || visited.has(row[6])) continue
  visited.add(row[6])
  chapters.add(new Option(km(row[3]) + ' km · ' + row[6], row[3]))
}
chapters.onchange = () => {
  jump(Number(chapters.value))
  chapters.selectedIndex = 0
  chapters.blur()
}
const date = new Date(data.start * 1000).toLocaleDateString('en-GB', {
  day: 'numeric',
  month: 'short',
  year: 'numeric',
})
const elevations = line.map((p) => p[4]).filter(Number.isFinite)
const lo = Math.min(...elevations, 1e4),
  hi = Math.max(...elevations, -1e4)
if (!elevations.length) el('altBox').hidden = true
function hint(s) {
  clearTimeout(notice)
  el('hint').textContent = s
  el('hint').hidden = false
  notice = setTimeout(() => (el('hint').hidden = true), 3600)
}
// Binary search both clocks so that seeking never depends on earlier frames.
function sample(value, col = 3) {
  let i = 0,
    j = line.length - 1
  if (value <= 0) return line[0]
  if (value >= end[col]) return end
  while (j - i > 1) {
    let k = (i + j) >> 1
    if (line[k][col] <= value) i = k
    else j = k
  }
  const a = line[i],
    b = line[j],
    u = (value - a[col]) / (b[col] - a[col])
  return a.map((n, k) =>
    typeof n === 'number' && typeof b[k] === 'number' ? mix(n, b[k], u) : u < 0.5 ? n : b[k],
  )
}
const ground = (x, z) => {
  const t = tiles.find((t) => x >= t.X && x < t.X + size && z >= t.Z && z < t.Z + size)
  return t?.grid ? height(t.grid, (x - t.X) / size, (z - t.Z) / size) : 0
}
function pos(s) {
  const [x, z] = sample(s)
  return new V(x, ground(x, z) + 0.28, z)
}
function heading(s, span = 12) {
  const a = sample(s - span),
    b = sample(s + span)
  return Math.atan2(b[0] - a[0], b[1] - a[1])
}
function update(s, t) {
  dist = clamp(s, 0, length)
  time = t ?? sample(dist)[2]
  seek.value = dist
  dirty = true
}
function play(on) {
  if (on && dist >= length - 0.05) update(0, 0)
  playing = on
  el('playIcon').setAttribute('d', on ? 'M5 4H10V20H5ZM14 4H19V20H14Z' : 'M6 3L22 12 6 21Z')
  el('play').setAttribute('aria-label', on ? 'Pause' : 'Play')
  last = performance.now()
}
function ctx(canvas) {
  const d = Math.min(2, devicePixelRatio)
  const w = canvas.clientWidth,
    h = canvas.clientHeight
  if (canvas.width !== Math.round(w * d) || canvas.height !== Math.round(h * d)) {
    canvas.width = Math.round(w * d)
    canvas.height = Math.round(h * d)
  }
  const c = canvas.getContext('2d')
  c.setTransform(d, 0, 0, d, 0, 0)
  c.clearRect(0, 0, w, h)
  return { w, h, c }
}
function graph() {
  const { w, h, c } = ctx(profile)
  const x = (dist / length) * w
  const g = c.createLinearGradient(0, 0, w, 0)
  g.addColorStop(dist / length, '#86f3cf')
  g.addColorStop(dist / length, '#aabfc6')
  c.beginPath()
  for (const p of line)
    c.lineTo(
      (p[3] / length) * w,
      h - 9 - (p[4] == null ? 0.3 : (p[4] - lo) / Math.max(1, hi - lo)) * (h - 17),
    )
  c.lineWidth = 1.6
  c.strokeStyle = g
  c.stroke()
  c.lineTo(w, h - 6)
  c.lineTo(0, h - 6)
  c.closePath()
  c.globalAlpha = 0.23
  c.fillStyle = g
  c.fill()
  c.globalAlpha = 1
  c.fillStyle = '#748087'
  c.fillRect(0, h - 6, w, 3)
  c.fillStyle = '#ff5a2a'
  c.fillRect(0, h - 6, x, 3)
  c.fillStyle = '#fff'
  c.fillRect(clamp(x - 1, 0, w - 2), 2, 2, h - 4)
  c.beginPath()
  c.arc(clamp(x, 5, w - 5), h - 6, 5, 0, tau)
  c.fill()
}
let photoTransform
function photo(canvas, here) {
  const { w, h, c } = ctx(canvas)
  const big = canvas === aerial,
    scale = big ? Math.min(w, h) / Math.min(1050, 680 * zoom) : w / 530
  const ox = w / 2 - here[0] * scale,
    oy = h * (big ? 0.42 : 0.5) - here[1] * scale
  if (big) photoTransform = { ox, oy, scale }
  c.fillStyle = '#273e3c'
  c.fillRect(0, 0, w, h)
  for (const t of tiles) {
    const x = t.X * scale + ox,
      y = t.Z * scale + oy,
      d = size * scale
    if (x > w || y > h || x + d < 0 || y + d < 0 || !t.image) continue
    c.drawImage(t.image, x, y, d + 0.5, d + 0.5)
  }
  c.fillStyle = '#0c24342b'
  c.fillRect(0, 0, w, h)
  c.lineJoin = c.lineCap = 'round'
  c.beginPath()
  for (const point of line) c.lineTo(point[0] * scale + ox, point[1] * scale + oy)
  c.lineWidth = big ? 8 : 5.5
  c.strokeStyle = 'white'
  c.stroke()
  c.lineWidth = big ? 5 : 3.2
  c.strokeStyle = '#ff5021'
  c.stroke()
  c.save()
  c.translate(w / 2, h * (big ? 0.42 : 0.5))
  c.rotate(-heading(dist))
  c.beginPath()
  c.moveTo(0, 15)
  c.lineTo(10, -10)
  c.lineTo(0, -6)
  c.lineTo(-10, -10)
  c.closePath()
  c.fillStyle = '#ff5524'
  c.strokeStyle = '#fff'
  c.lineWidth = 3
  c.stroke()
  c.fill()
  c.restore()
}
function hud() {
  const row = sample(time, 2)
  const from = sample(time - 2, 2),
    to = sample(time + 2, 2)
  el('road').textContent = row[6] || sample(dist - 25)[6] || sample(dist + 25)[6] || data.title
  el('now').textContent = fmt(time)
  el('km').textContent = km(dist)
  el('pace').textContent = (((to[3] - from[3]) * 3.6) / (to[2] - from[2])).toFixed(1)
  el('alt').textContent = Math.round(row[4])
  el('sub').textContent =
    date + '   ·   ' + new Date((data.start + time) * 1000).toLocaleTimeString('en-GB', { hour12: false })
  if (time < departure) el('sub').textContent += ' · GPS moves in ' + Math.ceil(departure - time) + 's'
  seek.setAttribute('aria-valuetext', km(dist) + ' kilometres, ' + fmt(time))
  graph()
  photo(mini, row)
  if (view === 'photo') photo(aerial, row)
}
// Local +Z is the direction of travel. Dimensions are in metres.
function cyclist() {
  const model = new T.Group(),
    joints = [],
    wheels = []
  function mesh(geo, color) {
    const m = new T.Mesh(geo, new T.MeshStandardMaterial({ color, flatShading: true, roughness: 0.72 }))
    m.castShadow = true
    model.add(m)
    return m
  }
  function ball(p, scale, col) {
    const m = mesh(new T.IcosahedronGeometry(1, 1), col)
    m.position.set(...p)
    m.scale.set(...scale)
    return m
  }
  const up = new V(0, 1, 0)
  function place(m, a, b) {
    const start = new V(...a),
      d = new V(...b).sub(start)
    m.position.copy(start).addScaledVector(d, 0.5)
    m.scale.y = d.length()
    m.quaternion.setFromUnitVectors(up, d.normalize())
  }
  function bar(a, b, r, color, r2 = r) {
    const m = mesh(new T.CylinderGeometry(r2, r, 1, 8), color)
    place(m, a, b)
    return m
  }
  const ink = 0x192331,
    red = 0xff4c19,
    skin = 0xc58b66,
    white = 0xfaf8ed,
    bike = 0x1ba6a2
  const rear = [0, 0.345, -0.53],
    front = [0, 0.345, 0.53],
    crank = [0, 0.295, -0.08],
    seat = [0, 0.88, -0.25],
    stem = [0, 0.85, 0.39]
  for (const p of [front, rear]) {
    const wheel = mesh(new T.TorusGeometry(0.322, 0.023, 7, 30), ink)
    wheel.rotation.y = Math.PI / 2
    wheel.position.set(...p)
    const spokes = new T.Group()
    model.add(spokes)
    spokes.position.set(...p)
    for (let i = 0; i < 6; i++) {
      const y = 0.32 * Math.sin((i * tau) / 12),
        z = 0.32 * Math.cos((i * tau) / 12)
      spokes.add(bar([0, y, z], [0, -y, -z], 0.0035, 0x596373))
    }
    wheels.push(spokes)
  }
  for (const [a, b] of [
    [rear, seat],
    [rear, crank],
    [seat, crank],
    [crank, stem],
    [stem, seat],
    [stem, front],
  ])
    bar(a, b, 0.021, bike)
  bar([-0.235, 0.88, 0.45], [0.235, 0.88, 0.45], 0.018, ink)
  ball(seat, [0.09, 0.035, 0.16], ink)
  ball([0, 1, -0.21], [0.165, 0.135, 0.17], ink)
  bar([0, 1.04, -0.2], [0, 1.145, -0.125], 0.146, ink, 0.139)
  bar([0, 1.11, -0.15], [0, 1.44, 0.15], 0.145, red, 0.205)
  bar([0, 1.31, 0.03], [0, 1.34, 0.056], 0.19, white)
  bar([0, 1.44, 0.15], [0, 1.55, 0.27], 0.075, skin)
  ball([0, 1.61, 0.3], [0.112, 0.144, 0.122], skin)
  ball([0, 1.68, 0.288], [0.141, 0.112, 0.184], white)
  for (const i of [-1, 1]) {
    ball([0.06 * i, 1.742, 0.272], [0.016, 0.031, 0.13], ink)
    const shoulder = [i * 0.19, 1.418, 0.154],
      elbow = [i * 0.25, 1.105, 0.223],
      hand = [i * 0.21, 0.876, 0.47]
    ball(shoulder, [0.078, 0.078, 0.078], red)
    bar(shoulder, elbow, 0.074, skin, 0.043)
    bar(shoulder, [i * 0.228, 1.25, 0.192], 0.079, red, 0.07)
    bar(elbow, hand, 0.047, skin, 0.031)
    ball(hand, [0.045, 0.049, 0.07], ink)
    const hip = [0.104 * i, 1, -0.193]
    const thigh = bar(hip, crank, 0.109, ink, 0.069),
      shin = bar(hip, crank, 0.063, skin, 0.038),
      sock = bar(hip, crank, 0.047, white, 0.04)
    const shoe = ball(crank, [0.055, 0.052, 0.133], white)
    joints.push((angle) => {
      const foot = [0.108 * i, 0.384 + i * 0.168 * Math.sin(angle), -0.155 + i * 0.168 * Math.cos(angle)]
      const dy = hip[1] - foot[1],
        dz = foot[2] - hip[2],
        d = Math.hypot(dy, dz),
        offset = Math.sqrt(Math.max(0.001, 0.435 ** 2 - (d * d) / 4)) / d
      const knee = [0.122 * i, (hip[1] + foot[1]) / 2 + dz * offset, (hip[2] + foot[2]) / 2 + dy * offset]
      place(thigh, hip, knee)
      place(shin, knee, foot)
      place(
        sock,
        foot.map((v, n) => mix(v, knee[n], 0.39)),
        foot,
      )
      shoe.position.set(foot[0], foot[1] - 0.036, foot[2] + 0.057)
    })
  }
  return {
    model,
    animate(s) {
      const rotation = sample(time, 2)[7] * tau
      for (const f of joints) f(rotation)
      for (const w of wheels) w.rotation.x = s / 0.345
    },
  }
}
function trail() {
  const coords = [],
    faces = []
  for (let i = 0, n = Math.ceil(length / 1.5); i <= n; i++) {
    const s = (length * i) / n,
      a = heading(s, 2.5),
      p = pos(s)
    for (const sign of [-1, 1]) {
      const x = p.x + sign * 0.115 * Math.cos(a),
        z = p.z - sign * 0.115 * Math.sin(a)
      coords.push(x, ground(x, z) + 0.32, z)
    }
    if (i) faces.push(2 * i - 2, 2 * i - 1, 2 * i, 2 * i, 2 * i - 1, 2 * i + 1)
  }
  const geo = new T.BufferGeometry()
  geo.setAttribute('position', new T.Float32BufferAttribute(coords, 3))
  geo.setIndex(faces)
  return new T.Mesh(geo, new T.MeshBasicMaterial({ side: T.DoubleSide, color: 0xff5620 }))
}
function engine() {
  const renderer = new T.WebGLRenderer({
    canvas: world,
    antialias: true,
    powerPreference: 'high-performance',
  })
  renderer.shadowMap.enabled = true
  renderer.shadowMap.type = T.PCFShadowMap
  const scene = new T.Scene(),
    camera = new T.PerspectiveCamera(54, 1, 0.08, 370)
  const sun = new T.DirectionalLight(),
    ambient = new T.HemisphereLight()
  // A small screen-facing locator stays legible above occluding roofs.
  const locator = new T.Group()
  for (const [color, radius, order] of [
    [0xffffff, 1, 1],
    [0xff5220, 0.72, 2],
  ]) {
    const disc = new T.Mesh(
      new T.CircleGeometry(radius, 32),
      new T.MeshBasicMaterial({ color, depthTest: false, depthWrite: false, transparent: true }),
    )
    disc.renderOrder = order
    locator.add(disc)
  }
  scene.add(locator)
  const rider = cyclist()
  scene.add(sun, sun.target, ambient, rider.model)
  scene.fog = new T.Fog(0xceedff, 65, 215)
  sun.castShadow = true
  sun.shadow.mapSize.set(2048, 2048)
  sun.shadow.normalBias = 0.06
  sun.shadow.bias = -0.00029
  sun.shadow.camera.far = 750
  let priorLight
  function draw() {
    const p = pos(dist)
    let lift = 0,
      anchor = dist
    for (const [entry, exit] of data.crossings) {
      const u = 1 - T.MathUtils.smoothstep(Math.max(entry - dist, dist - exit, 0), 6, 44)
      if (u > lift) {
        lift = u
        anchor = Math.max(0, entry - 42)
      }
    }
    const angle = heading(mix(dist, anchor, lift), view === 'drone' ? 34 : 12),
      yaw = angle + azimuth
    const forward = new V(Math.sin(yaw), 0, Math.cos(yaw))
    const drone = view === 'drone',
      street = view === 'street'
    const range = drone ? 87 : mix(street ? 0 : 7.6, 46, lift)
    const elev = drone ? 0.86 : mix(street ? 0 : 0.31, 1.08, lift)
    const tilt = clamp(elev + pitch, 0.025, 1.565)
    const eye = p.clone()
    eye.y += street ? 1.67 : 1.04
    camera.position.copy(eye).addScaledVector(forward, -Math.cos(tilt) * range * zoom)
    camera.position.y += range * zoom * Math.sin(tilt)
    if (!drone && !street) camera.position.addScaledVector(new V(forward.z, 0, -forward.x), 1.08 * (1 - lift))
    const aim = eye.clone().addScaledVector(forward, drone ? 3 : (street ? 14 : 4) * (1 - lift))
    aim.y += street ? pitch * 15 - 0.82 : drone ? 0 : 0.15
    camera.fov = street ? clamp(70 * zoom, 36, 90) : drone ? 53 : 58
    camera.lookAt(aim)
    camera.aspect = innerWidth / innerHeight
    camera.updateProjectionMatrix()
    // Keep the rider above the transport overlay and clear of the control strip.
    camera.setViewOffset(
      innerWidth,
      innerHeight,
      0,
      Math.min(innerHeight * 0.12, 87),
      innerWidth,
      innerHeight,
    )
    locator.visible = drone || lift > 0.6
    locator.position.copy(p)
    locator.quaternion.copy(camera.quaternion)
    locator.scale.setScalar(Math.max(0.15, camera.position.distanceTo(p) * 0.012))
    rider.model.visible = !street
    rider.model.position.copy(p)
    rider.model.position.y += 0.052
    const slope = Math.atan2(pos(dist + 2).y - pos(dist - 2).y, 4)
    rider.model.rotation.set(
      -slope,
      heading(dist, 4),
      Math.sin(heading(dist + 6) - heading(dist - 6)) * 0.19,
      'YXZ',
    )
    rider.animate(dist)
    if (priorLight !== sunset) {
      priorLight = sunset
      scene.background = new T.Color(sunset ? 0xffd5a5 : 0xb4dcf8)
      scene.fog.color.set(sunset ? 0xffdfb8 : 0xc2e2f5)
      ambient.color.set(sunset ? 0xffece9 : 0xe9f3ff)
      ambient.groundColor.set(sunset ? 0xbc99af : 0xe4cdb0)
      ambient.intensity = sunset ? 1.66 : 2
      sun.color.set(sunset ? 0xffaf63 : 0xffedc4)
      sun.intensity = sunset ? 3 : 2.33
    }
    const radius = drone ? 118 : 51
    sun.target.position.copy(p).addScaledVector(forward, drone ? 3 : 20)
    sun.position.copy(sun.target.position).add(new V(-134, sunset ? 78 : 207, 141))
    Object.assign(sun.shadow.camera, { left: -radius, right: radius, top: radius, bottom: -radius })
    sun.shadow.camera.updateProjectionMatrix()
    renderer.render(scene, camera)
  }
  function resize() {
    renderer.setPixelRatio(Math.min(1.55, devicePixelRatio))
    renderer.setSize(innerWidth, innerHeight, false)
  }
  resize()
  return { scene, draw, resize }
}
// Keep the clock and camera independent of the visible map. Prebuilt groups
// let both paused and playing comparisons switch on the next animation frame.
function switchMap(key) {
  const active = maps[key]
  tiles = active.tiles
  for (const map of Object.values(maps)) {
    if (map.group) map.group.visible = map === active
  }
  for (const button of document.querySelectorAll('[data-map]')) {
    button.setAttribute('aria-pressed', String(button.dataset.map === key))
  }
  dirty = true
}
for (const button of document.querySelectorAll('[data-map]')) {
  button.onclick = () => switchMap(button.dataset.map)
}
function switchView(mode) {
  if (!graphics) mode = 'photo'
  if (mode !== 'photo') prior = mode
  view = mode
  zoom = 1
  pitch = azimuth = 0
  world.hidden = view === 'photo'
  aerial.hidden = !world.hidden
  el('miniLabel').textContent = world.hidden ? 'Back to 3D' : 'Aerial'
  el('light').disabled = world.hidden
  for (const b of document.querySelectorAll('[data-view]')) {
    b.setAttribute('aria-pressed', String(b.dataset.view === view))
    b.disabled = !graphics && b.dataset.view !== 'photo'
  }
  dirty = true
}
function jump(s) {
  play(false)
  update(s)
}
for (const b of document.querySelectorAll('[data-view]')) b.onclick = () => switchView(b.dataset.view)
el('play').onclick = () => play(!playing)
el('back').onclick = () => jump(dist - 50)
el('forward').onclick = () => jump(dist + 50)
el('inset').onclick = () => switchView(view === 'photo' ? prior : 'photo')
el('light').onclick = () => {
  sunset = !sunset
  dirty = true
}
el('info').onclick = () => {
  play(false)
  el('guide').showModal()
}
el('close').onclick = () => el('guide').close()
if (!document.fullscreenEnabled) el('full').hidden = true
el('full').onclick = () =>
  document.fullscreenElement ? document.exitFullscreen() : document.documentElement.requestFullscreen()
seek.oninput = () => jump(+seek.value)
seek.onpointerdown = () => play(false)
seek.onpointermove = (e) => {
  const rect = seek.getBoundingClientRect(),
    x = clamp(e.clientX - rect.left, 0, rect.width)
  const s = (length * x) / rect.width,
    row = sample(s),
    tip = el('tip')
  tip.textContent = km(s) + ' km · ' + fmt(row[2])
  tip.style.left = clamp(x, 68, rect.width - 68) + 'px'
  tip.hidden = false
}
seek.onpointerleave = seek.onpointerup = () => (el('tip').hidden = true)
addEventListener('keydown', (e) => {
  if (el('guide').open || e.altKey || e.ctrlKey || e.metaKey || e.target.tagName === 'SELECT') return
  if (e.code === 'KeyM' && !el('maps').hidden) {
    if (!e.repeat) switchMap(tiles === data.tiles ? 'qwen' : 'pro')
  } else if (e.code === 'Space') {
    play(!playing)
  } else if (e.code === 'ArrowRight' || e.code === 'ArrowLeft')
    jump(dist + (e.code === 'ArrowRight' ? 1 : -1) * (e.shiftKey ? 500 : 50))
  else if (e.code === 'Home' || e.code === 'End') jump(e.code === 'Home' ? 0 : length)
  else return
  e.preventDefault()
})
world.onpointerdown = (e) => {
  world.setPointerCapture(e.pointerId)
  drag = { x: e.clientX, y: e.clientY, a: azimuth, p: pitch }
}
world.onpointermove = (e) => {
  if (!drag) return
  azimuth = drag.a + (e.clientX - drag.x) * 0.006
  pitch = clamp(drag.p + (e.clientY - drag.y) * 0.005, -0.55, 1.22)
  dirty = true
}
world.onlostpointercapture = () => (drag = null)
for (const canvas of [world, aerial])
  canvas.addEventListener(
    'wheel',
    (e) => {
      e.preventDefault()
      zoom = clamp(zoom * Math.exp(e.deltaY * 0.0018), 0.43, view === 'photo' ? 1.54 : 2.15)
      dirty = true
    },
    { passive: false },
  )
aerial.onclick = (e) => {
  const { ox, oy, scale } = photoTransform
  const x = (e.clientX - ox) / scale,
    z = (e.clientY - oy) / scale
  let best = Infinity,
    at = 0
  for (let i = 1; i < line.length; i++) {
    const a = line[i - 1],
      b = line[i],
      dx = b[0] - a[0],
      dz = b[1] - a[1]
    const u = clamp(((x - a[0]) * dx + (z - a[1]) * dz) / Math.max(0.0001, dx * dx + dz * dz), 0, 1)
    const d = Math.hypot(x - a[0] - dx * u, z - a[1] - dz * u)
    if (d < best) {
      best = d
      at = mix(a[3], b[3], u)
    }
  }
  jump(at)
}
addEventListener('resize', () => {
  graphics?.resize()
  dirty = true
})
document.addEventListener('visibilitychange', () => {
  if (document.hidden) play(false)
})
function tick(now) {
  if (playing) {
    const next = clamp(time + (now - last) * 0.001 * Number(el('speed').value), 0, duration)
    update(sample(next, 2)[3], next)
    if (next >= duration) play(false)
  }
  last = now
  if (dirty) {
    hud()
    if (view !== 'photo') graphics.draw()
    dirty = false
  }
  requestAnimationFrame(tick)
}
async function start() {
  try {
    graphics = engine()
  } catch {
    graphics = null
  }
  const progress = el('progress')
  progress.max = tiles.length * Object.keys(maps).length
  let count = 0
  for (const map of Object.values(maps)) {
    tiles = map.tiles
    if (graphics) {
      map.group = new T.Group()
      graphics.scene.add(map.group)
    }
    for (const t of tiles) {
      t.X = (t.x - focus[0]) * size
      t.Z = (t.y - focus[1]) * size
      if (t.ground) {
        t.image = new Image()
        t.image.src = 'data:image/jpeg;base64,' + t.ground
        await t.image.decode()
      }
      if (graphics) {
        const bytes = Uint8Array.from(atob(t.body), (c) => c.charCodeAt(0))
        const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream('deflate'))
        const record = await new Response(stream).json()
        record.details.ground = t.ground
        t.grid = record.tile.heights
        await landscape(map.group, record, focus, size)
      }
      delete t.body
      delete t.ground
      progress.value = ++count
      el('status').textContent = 'Building scenery · ' + count + ' / ' + progress.max
      await new Promise((resolve) => setTimeout(resolve, 0))
    }
    if (graphics) map.group.add(trail())
  }
  switchMap('pro')
  el('maps').hidden = !data.qwen
  if (!graphics) {
    el('inset').hidden = true
    el('notes').textContent += ' WebGL 2 is unavailable here. Open the file in Safari or Chrome for 3D.'
  }
  switchView('follow')
  tick(performance.now())
  el('loading').hidden = true
  hint(graphics ? 'Drag to look around  ·  Scroll to zoom' : 'Photo view · Open in Safari or Chrome for 3D')
}
start().catch((e) => {
  el('status').textContent = 'Could not open this replay. ' + e.message
  console.error(e)
})
