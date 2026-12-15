import * as T from 'three'
import { landscape } from './scene.js'

const el = (id) => document.getElementById(id)
const data = JSON.parse(el('data').textContent)
const { focus, line } = data
const size = 40075016.686 / 16384 / Math.cosh(Math.PI * (1 - focus[1] / 8192))
const clamp = T.MathUtils.clamp
const tiles = []
const canvas = el('world'),
  scene = new T.Scene()
const camera = new T.PerspectiveCamera(63, 1, 0.22, 3500)
const sun = new T.DirectionalLight(),
  ambient = new T.HemisphereLight()
const compass = el('map'),
  mini = compass.getContext('2d')
const keys = new Set()
let dirty = true,
  yaw = 0,
  pitch = 0,
  alt = 0,
  ride = false,
  paused = false,
  sunset = false,
  distance = 0,
  drag
const path = line.map(([u, v]) => new T.Vector3((u - focus[0]) * size, 0, (v - focus[1]) * size))
const track = path.length ? new T.CatmullRomCurve3(path) : null
if (track && data.cells) track.arcLengthDivisions = Math.max(400, path.length * 2)
const length = track?.getLength()
const pos = camera.position
const find = (x, z) => tiles.find((t) => x >= t.X && x < t.X + size && z >= t.Z && z < t.Z + size)
function move(x, z) {
  if (find(x, z)) {
    pos.x = x
    pos.z = z
  }
}
function mode(on) {
  dirty = true
  ride = on && !!track
  el('progress').hidden = !ride
  paused = false
  el('ride').classList.toggle('active', ride)
  el('fly').classList.toggle('active', !ride)
  el('guide').textContent = ride
    ? 'Space to pause  ·  Drag to look around'
    : 'WASD to fly  ·  Drag to look  ·  Q / E altitude'
}
function reset() {
  mode(false)
  pos.set(0, 0, 0)
  yaw = -0.35
  pitch = 0.56
  alt = 96
  move(-Math.sin(yaw) * 145, Math.cos(yaw) * 145)
}
function light() {
  el('light').textContent = sunset ? 'Daylight' : 'Sunset'
  scene.background = new T.Color(sunset ? 0xffd4ac : 0xc2e3ef)
  scene.fog = new T.FogExp2(scene.background, 0.00147)
  ambient.color.set(sunset ? 0xf9e4da : 0xf5fbff)
  ambient.groundColor.set(sunset ? 0xc7a3a4 : 0xd9d3bb)
  ambient.intensity = sunset ? 1.54 : 1.88
  sun.color.set(sunset ? 0xffb66e : 0xfff0ce)
  sun.intensity = sunset ? 2.45 : 2.05
}
function controls() {
  el('ride').hidden = el('rideHelp').hidden = !track
  el('progress').oninput = (e) => {
    distance = (length * e.target.value) / 1000
    dirty = true
  }
  el('ride').onclick = () => {
    if (ride) {
      if (distance === length) distance = 0
      paused = !paused
    } else {
      mode(true)
      distance = 0
      yaw = pitch = 0
    }
  }
  el('fly').onclick = () => {
    if (ride) {
      yaw = -camera.rotation.y
      pitch = -camera.rotation.x
      alt = 4
    }
    mode(false)
  }
  el('home').onclick = reset
  el('light').onclick = () => {
    sunset = !sunset
    light()
  }
  el('help').onclick = () => el('info').showModal()
  el('close').onclick = () => el('info').close()
  addEventListener('keydown', (e) => {
    if (el('info').open || e.metaKey || e.ctrlKey || e.altKey) return
    if (e.code === 'Space' && ride) {
      e.preventDefault()
      if (!e.repeat) paused = !paused
    }
    if (e.code === 'KeyR') reset()
    keys.add(e.code)
  })
  addEventListener('keyup', (e) => keys.delete(e.code))
  addEventListener('blur', () => keys.clear())
  canvas.onpointerdown = (e) => {
    drag = [e.clientX, e.clientY]
    canvas.setPointerCapture(e.pointerId)
  }
  canvas.onlostpointercapture = () => (drag = null)
  canvas.onpointermove = (e) => {
    if (!drag) return
    yaw += (e.clientX - drag[0]) * 0.004
    pitch = clamp(pitch + (e.clientY - drag[1]) * 0.004, -1.35, 1.56)
    drag = [e.clientX, e.clientY]
  }
  canvas.onwheel = (e) => {
    if (ride) return
    const step = -clamp(e.deltaY, -120, 120) * (0.045 + alt * 0.001)
    move(pos.x + step * Math.sin(yaw), pos.z - step * Math.cos(yaw))
    alt = clamp(alt - step * Math.sin(pitch), 1.65, 550)
  }
  compass.onclick = (e) => {
    const r = compass.getBoundingClientRect()
    const x = pos.x + ((e.clientX - r.left - r.width / 2) * 900) / r.width
    const z = pos.z + ((e.clientY - r.top - r.height / 2) * 900) / r.height
    if (find(x, z)) {
      el('fly').click()
      move(x, z)
      alt = Math.max(alt, 38)
    }
  }
}
function navigation(angle) {
  mini.fillStyle = '#213535'
  mini.fillRect(0, 0, 360, 360)
  mini.save()
  mini.translate(180, 180)
  mini.scale(0.4, 0.4)
  mini.translate(-pos.x, -pos.z)
  for (const t of tiles) {
    mini.drawImage(t.plan, t.X, t.Z, size, size)
    mini.strokeStyle = '#f7f3e4'
    mini.lineWidth = 7
    mini.beginPath()
    for (const [road, w] of t.roads) {
      if (w < 4) continue
      mini.moveTo(...road[0])
      for (const p of road) mini.lineTo(...p)
    }
    mini.stroke()
  }
  if (track) {
    mini.strokeStyle = '#126a64'
    mini.lineWidth = 13
    mini.beginPath()
    for (const p of path) mini.lineTo(p.x, p.z)
    mini.stroke()
  }
  mini.restore()
  mini.save()
  mini.translate(180, 180)
  mini.rotate(angle)
  mini.strokeStyle = '#102729'
  mini.fillStyle = '#daff79'
  mini.lineWidth = 6
  mini.beginPath()
  mini.moveTo(0, -26)
  mini.lineTo(18, 18)
  mini.lineTo(0, 11)
  mini.lineTo(-18, 18)
  mini.closePath()
  mini.stroke()
  mini.fill()
  mini.restore()
  mini.fillStyle = '#122828'
  mini.beginPath()
  mini.arc(30, 30, 22, 0, Math.PI * 2)
  mini.fill()
  mini.fillStyle = 'white'
  mini.font = 'bold 22px system-ui'
  mini.fillText('N', 22, 38)
  const deg = ((Math.round((angle * 180) / Math.PI) % 360) + 360) % 360
  el('metrics').textContent = ride
    ? (paused ? 'Paused' : '22 km/h') + ' · ' + Math.round(distance) + ' m'
    : Math.round(alt) + ' m ↑  ·  ' + deg + '°'
}
function update(dt) {
  let angle = yaw
  if (ride) {
    if (!paused) distance = Math.min(length, distance + dt * 6.11)
    if (distance === length) paused = true
    el('progress').value = (distance / length) * 1000
    const p = track.getPointAt(distance / length)
    const v = track.getTangentAt(distance / length)
    move(p.x, p.z)
    angle += Math.atan2(v.x, -v.z)
    alt = 1.68
    if (!drag) {
      yaw *= Math.exp(-dt * 2)
      pitch *= Math.exp(-dt * 2)
    }
    el('guide').textContent = paused
      ? distance === length
        ? 'End of track  ·  Reset to fly'
        : 'Space to resume'
      : 'Space to pause  ·  Drag to look around'
  } else {
    const key = (a, b) => Number(keys.has(a) || keys.has(b))
    const speed = (key('ShiftLeft', 'ShiftRight') ? 3 : 1) * dt * clamp(alt * 0.55, 8, 75)
    const f = speed * (key('KeyW', 'ArrowUp') - key('KeyS', 'ArrowDown'))
    const s = speed * (key('KeyD', 'ArrowRight') - key('KeyA', 'ArrowLeft'))
    move(pos.x + f * Math.sin(yaw) + s * Math.cos(yaw), pos.z - f * Math.cos(yaw) + s * Math.sin(yaw))
    alt = clamp(alt + speed * (key('KeyE') - key('KeyQ')), 1.65, 550)
  }
  pos.y = find(pos.x, pos.z).ground(pos.x, pos.z) + alt + (ride ? 0.17 : 0)
  camera.rotation.set(-pitch, -angle, 0, 'YXZ')
  const radius = clamp(alt * 2.35, 82, 550)
  sun.target.position.set(
    pos.x + Math.sin(angle) * radius * 0.56,
    pos.y - alt,
    pos.z - Math.cos(angle) * radius * 0.56,
  )
  sun.position.copy(sun.target.position).add(new T.Vector3(-420, sunset ? 190 : 660, 310))
  Object.assign(sun.shadow.camera, { left: -radius, right: radius, top: radius, bottom: -radius })
  sun.shadow.camera.updateProjectionMatrix()
  // Skip whole distant batches beyond effectively opaque fog.
  for (const mesh of scene.children)
    if (mesh.isMesh && mesh.castShadow) {
      const sphere = mesh.geometry.boundingSphere
      mesh.visible = sphere.center.distanceTo(pos) - sphere.radius < 1450
    }
  navigation(angle)
}
async function start() {
  const renderer = new T.WebGLRenderer({ canvas, antialias: true, powerPreference: 'low-power' })
  renderer.shadowMap.enabled = true
  renderer.shadowMap.type = T.PCFShadowMap
  const resize = () => {
    renderer.setPixelRatio(Math.min(1.6, devicePixelRatio))
    renderer.setSize(innerWidth, innerHeight)
    camera.aspect = innerWidth / innerHeight
    camera.updateProjectionMatrix()
  }
  resize()
  addEventListener('resize', resize)
  scene.add(sun, sun.target, ambient)
  sun.castShadow = true
  sun.shadow.mapSize.set(2048, 2048)
  sun.shadow.camera.far = 1800
  sun.shadow.normalBias = 0.09
  sun.shadow.bias = -0.00015
  el('title').textContent = data.title
  document.title = data.title + ' · openballern'
  const credits = new Set()
  async function load(index) {
    const raw = data.tiles[index]
    const stream = new Blob([Uint8Array.from(atob(raw), (c) => c.charCodeAt(0))])
      .stream()
      .pipeThrough(new DecompressionStream('deflate'))
    const record = await new Response(stream).json()
    credits.add(record.tile.credit)
    const group = new T.Group()
    const tile = await landscape(group, record, focus, size)
    const meshes = group.children.slice()
    scene.add(...meshes)
    tiles.push({ ...tile, meshes, index })
  }
  // Keep the compressed corridor in the file. Only the current neighborhood
  // needs decoded canvases, meshes and GPU buffers, even after a long seek.
  let center
  async function around(x, z) {
    const a = Math.floor(focus[0] + x / size)
    const b = Math.floor(focus[1] + z / size)
    if (center === a + ',' + b) return
    const wanted = new Set()
    data.cells.forEach(([u, v], i) => {
      if (Math.abs(u - a) <= 1 && Math.abs(v - b) <= 1) wanted.add(i)
    })
    for (let i = tiles.length - 1; i >= 0; i--) {
      const t = tiles[i]
      if (wanted.delete(t.index)) continue
      const materials = new Set()
      for (const mesh of t.meshes) {
        scene.remove(mesh)
        mesh.geometry.dispose()
        materials.add(mesh.material)
      }
      for (const mat of materials) {
        mat.map?.dispose()
        mat.dispose()
      }
      tiles.splice(i, 1)
    }
    for (const i of wanted) await load(i)
    center = a + ',' + b
  }
  if (data.cells) await around(0, 0)
  else for (let i = 0; i < data.tiles.length; i++) await load(i)
  el('credits').textContent = [...credits, data.credits].join('\n')
  controls()
  reset()
  light()
  let previous = 0,
    last = ''
  async function frame(now) {
    const dt = Math.min(0.1, (now - previous) / 1000)
    previous = now
    if (!el('info').open) {
      const state = [pos.x, pos.z, alt, yaw, pitch, ride, paused, sunset, innerWidth, innerHeight].join()
      if (dirty || state !== last || keys.size || (ride && !paused)) {
        dirty = false
        last = state
        if (data.cells) {
          const target = ride ? track.getPointAt(distance / length) : pos
          await around(target.x, target.z)
          // A slider drag or reset can change the target while decoding.
          if (dirty) {
            requestAnimationFrame(tick)
            return
          }
        }
        update(dt)
        renderer.render(scene, camera)
      }
    }
    requestAnimationFrame(tick)
  }
  const tick = (now) => frame(now).catch(failed)
  requestAnimationFrame(tick)
  el('loading').style.display = 'none'
}
function failed(e) {
  el('loading').style.display = 'grid'
  el('loading').textContent = 'Could not open this map. Use a current WebGL 2 browser. ' + e.message
  console.error(e)
}
start().catch(failed)
