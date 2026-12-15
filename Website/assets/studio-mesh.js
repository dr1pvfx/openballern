// BikeFit coordinates in metres, +Y up, -Z forward. Keep one vertex buffer
// for the frame and rider, another for the moving cranks and legs.
export const add = (a, b) => a.map((v, i) => v + b[i]);
export const mul = (a, n) => a.map((v) => v * n);
export const mix = (a, b, t) => add(mul(a, 1 - t), mul(b, t));
export const cross = ([x, y, z], [a, b, c]) => [y * c - z * b, z * a - x * c, x * b - y * a];
export const unit = (a) => mul(a, 1 / (Math.hypot(...a) || 1));
export const tau = 2 * Math.PI;
const stride = 8;

export function mesh(target, atlas) {
  let data = target || new Float32Array(65536),
    size = 0;
  let row = 0;
  function vertex(point, rgb, u = -1, v = 0, pivot = [0, 0]) {
    if (size + stride > data.length) {
      const larger = new Float32Array(data.length * 2);
      larger.set(data);
      data = larger;
    }
    data.set(point, size);
    data[size + 3] = rgb;
    data[size + 4] = u;
    data[size + 5] = v;
    data[size + 6] = pivot[0];
    data[size + 7] = pivot[1];
    size += stride;
  }
  function triangle(a, b, c, color, pivot) {
    const rgb = parseInt(color.slice(1), 16);
    for (const p of [a, b, c]) vertex(p, rgb, -1, 0, pivot);
  }
  function quad(a, b, c, d, color, pivot) {
    const rgb = parseInt(color.slice(1), 16);
    for (const p of [a, b, c, a, c, d]) vertex(p, rgb, -1, 0, pivot);
  }
  function tube(a, b, r, color, end = r, n = 12, pivot) {
    const dir = unit(add(b, mul(a, -1)));
    const x = unit(cross(dir, Math.abs(dir[0]) > 0.9 ? [0, 1, 0] : [1, 0, 0]));
    const y = cross(dir, x);
    let p, q;
    for (let i = 0; i <= n; i++) {
      const t = (tau * i) / n;
      const axis = add(mul(x, Math.cos(t)), mul(y, Math.sin(t)));
      const s = add(a, mul(axis, r)),
        e = add(b, mul(axis, end));
      if (i) {
        quad(p, q, e, s, color, pivot);
        triangle(a, p, s, color, pivot);
        triangle(b, q, e, color, pivot);
      }
      p = s;
      q = e;
    }
  }
  function oval(center, radii, color, n = 16) {
    function point(i, j) {
      const t = (tau * i) / n,
        h = (tau * j) / n - Math.PI / 2;
      return add(center, [
        Math.cos(t) * Math.cos(h) * radii[0],
        Math.sin(h) * radii[1],
        Math.sin(t) * Math.cos(h) * radii[2]
      ]);
    }
    for (let j = 0; j < n / 2; j++)
      for (let i = 0; i < n; i++) quad(point(i, j), point(i + 1, j), point(i + 1, j + 1), point(i, j + 1), color);
  }
  // One strip per label. Artwork is a local, monochrome 32x32 mask.
  function print(center, right, up, text, color, mask = false, pivot) {
    if (!text || row >= atlas.canvas.height / 64) return;
    const y = row++ * 64;
    atlas.fillStyle = color;
    if (mask) {
      const bits = atob(text.slice(5));
      for (let i = 0; i < 1024; i++)
        if (bits.charCodeAt(i >> 3) & (128 >> (i % 8))) atlas.fillRect((i % 32) * 16, y + (i >> 5) * 2, 16, 2);
    } else {
      atlas.font = "900 54px sans-serif";
      atlas.textAlign = "center";
      atlas.fillText(text, 256, y + 51, 502);
    }
    for (const [u, v] of [
      [0, 0],
      [1, 0],
      [1, 1],
      [0, 0],
      [1, 1],
      [0, 1]
    ]) {
      const p = add(center, add(mul(right, u - 0.5), mul(up, 0.5 - v)));
      vertex(p, 0, u, (y + v * 63 + 0.5) / atlas.canvas.height, pivot);
    }
  }
  return { tube, oval, quad, print, buffer: () => data.subarray(0, size) };
}

export function renderer(canvas) {
  const gl = canvas.getContext("webgl2", { antialias: true, alpha: true });
  if (!gl) return null;
  const program = gl.createProgram();
  function shader(type, source) {
    const shader = gl.createShader(type);
    gl.shaderSource(shader, "#version 300 es\n" + source);
    gl.compileShader(shader);
    gl.attachShader(program, shader);
    gl.deleteShader(shader);
  }
  shader(
    gl.VERTEX_SHADER,
    `
    layout(location=0) in vec3 point;
    layout(location=1) in float rgb;
    layout(location=2) in vec2 uv;
    layout(location=3) in vec2 wheel;
    uniform vec3 target, eye, right, up;
    uniform vec2 scale;
    uniform float phase;
    out vec3 position, color;
    out vec2 tex;
    void main() {
      vec3 p = point;
      if (wheel.x > 0.) {
        float s = sin(phase), c = cos(phase);
        p.yz = wheel.xy + mat2(c,-s,s,c)*(p.yz-wheel.xy);
      }
      p -= target;
      position = vec3(dot(right,p),dot(up,p),dot(eye,p));
      int k = int(rgb);
      color = vec3(k>>16,(k>>8)&255,k&255)/255.;
      tex = uv;
      gl_Position = vec4(position.xy*scale,-position.z*.32,1.);
    }`
  );
  shader(
    gl.FRAGMENT_SHADER,
    `
    precision highp float;
    in vec3 position, color;
    in vec2 tex;
    uniform sampler2D labels;
    out vec4 pixel;
    void main() {
      vec3 n = normalize(cross(dFdx(position),dFdy(position)));
      float light = max(0.,dot(n,normalize(vec3(-.4,.85,.55))));
      float shine = pow(max(0.,dot(n,normalize(vec3(-.25,.5,1.)))),24.);
      pixel = vec4(color*(.66+.48*light)+.12*shine+.075*(1.-n.z),1.);
      if (tex.x >= 0.) {
        pixel = texture(labels,tex);
        if (pixel.a < .4) discard;
      }
    }`
  );
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) return null;
  gl.useProgram(program);
  gl.enable(gl.DEPTH_TEST);
  gl.depthFunc(gl.LEQUAL);
  const uniform = (key) => gl.getUniformLocation(program, key);
  const uniforms = Object.fromEntries(
    ["scale", "target", "eye", "right", "up", "phase"].map((key) => [key, uniform(key)])
  );
  const buffers = [gl.createBuffer(), gl.createBuffer()],
    counts = [0, 0];
  const texture = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, texture);
  gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
  function upload(i, data, atlas) {
    gl.bindBuffer(gl.ARRAY_BUFFER, buffers[i]);
    gl.bufferData(gl.ARRAY_BUFFER, data, i ? gl.DYNAMIC_DRAW : gl.STATIC_DRAW);
    counts[i] = data.length / stride;
    if (atlas) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, atlas);
  }
  function draw(target, height, yaw, tilt, phase) {
    const right = [Math.cos(yaw), 0, -Math.sin(yaw)];
    const eye = [Math.sin(yaw) * Math.cos(tilt), Math.sin(tilt), Math.cos(yaw) * Math.cos(tilt)];
    gl.uniform3fv(uniforms.target, target);
    gl.uniform3fv(uniforms.eye, eye);
    gl.uniform3fv(uniforms.right, right);
    gl.uniform3fv(uniforms.up, cross(eye, right));
    gl.uniform2f(uniforms.scale, ((2 / height) * canvas.height) / canvas.width, 2 / height);
    gl.uniform1f(uniforms.phase, phase * 3);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    buffers.forEach((buffer, i) => {
      gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
      [3, 1, 2, 2].forEach((size, index) => {
        gl.enableVertexAttribArray(index);
        gl.vertexAttribPointer(index, size, gl.FLOAT, false, stride * 4, [0, 3, 4, 6][index] * 4);
      });
      gl.drawArrays(gl.TRIANGLES, 0, counts[i]);
    });
  }
  function dispose() {
    buffers.forEach((buffer) => gl.deleteBuffer(buffer));
    gl.deleteTexture(texture);
    gl.deleteProgram(program);
  }
  return { upload, draw, dispose };
}
