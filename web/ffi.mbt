// Thin JavaScript glue. All engine logic stays in MoonBit; these functions
// only talk to WebGL2 and the DOM.

///|
#external
priv type Gl

///|
extern "js" fn gl_create(canvas_id : String) -> Gl =
  #|(canvasId) => {
  #|  const canvas = document.getElementById(canvasId);
  #|  if (!canvas) return null;
  #|  const gl = canvas.getContext("webgl2", {
  #|    alpha: false, premultipliedAlpha: true, antialias: true, depth: false, stencil: true,
  #|  });
  #|  if (!gl) return null;
  #|  // textures[slot]: WebGLTexture; sources[slot]: what to re-upload after a
  #|  // context loss (pixel bytes or a decoded image).
  #|  const g = { canvas, gl, lost: false, textures: [], sources: [] };
  #|  g.upload = (slot, src) => {
  #|    g.lastTex = undefined;
  #|    if (g.textures[slot]) gl.deleteTexture(g.textures[slot]);
  #|    g.textures[slot] = null;
  #|    const t = gl.createTexture();
  #|    gl.bindTexture(gl.TEXTURE_2D, t);
  #|    gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
  #|    try {
  #|      if (src.img) gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, src.img);
  #|      else gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, src.w, src.h, 0, gl.RGBA, gl.UNSIGNED_BYTE, src.px);
  #|    } catch (e) {
  #|      gl.deleteTexture(t);
  #|      return String(e); // e.g. a cross-origin image without CORS
  #|    } finally {
  #|      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
  #|    }
  #|    g.textures[slot] = t;
  #|    g.sources[slot] = src;
  #|    return "";
  #|  };
  #|  // (Re)creates every GPU object except user textures. Runs at start and
  #|  // after the browser restores a lost context.
  #|  g.init = () => {
  #|    const compile = (type, src) => {
  #|      const sh = gl.createShader(type);
  #|      gl.shaderSource(sh, src);
  #|      gl.compileShader(sh);
  #|      if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(sh));
  #|      return sh;
  #|    };
  #|    const vs = compile(gl.VERTEX_SHADER, `#version 300 es
  #|      uniform mat3 u_view;
  #|      layout(location = 0) in vec2 a_pos;
  #|      layout(location = 1) in vec2 a_uv;
  #|      layout(location = 2) in vec4 a_color;
  #|      out vec2 v_uv;
  #|      out vec4 v_color;
  #|      void main() {
  #|        vec3 p = u_view * vec3(a_pos, 1.0);
  #|        gl_Position = vec4(p.xy, 0.0, 1.0);
  #|        v_uv = a_uv;
  #|        v_color = a_color;
  #|      }`);
  #|    const fs = compile(gl.FRAGMENT_SHADER, `#version 300 es
  #|      precision mediump float;
  #|      uniform sampler2D u_tex;
  #|      uniform float u_alpha_threshold;
  #|      in vec2 v_uv;
  #|      in vec4 v_color;
  #|      out vec4 o_color;
  #|      void main() {
  #|        vec4 c = texture(u_tex, v_uv) * v_color;
  #|        if (u_alpha_threshold > 0.0 && c.a < u_alpha_threshold) discard;
  #|        o_color = c;
  #|      }`);
  #|    const prog = gl.createProgram();
  #|    gl.attachShader(prog, vs);
  #|    gl.attachShader(prog, fs);
  #|    gl.linkProgram(prog);
  #|    if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
  #|    gl.deleteShader(vs);
  #|    gl.deleteShader(fs);
  #|    gl.useProgram(prog);
  #|    gl.bindVertexArray(gl.createVertexArray());
  #|    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  #|    gl.enableVertexAttribArray(0);
  #|    gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 20, 0);
  #|    gl.enableVertexAttribArray(1);
  #|    gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 8);
  #|    gl.enableVertexAttribArray(2);
  #|    gl.vertexAttribPointer(2, 4, gl.UNSIGNED_BYTE, true, 20, 16);
  #|    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
  #|    const sampler = (filter) => {
  #|      const sm = gl.createSampler();
  #|      gl.samplerParameteri(sm, gl.TEXTURE_MIN_FILTER, filter);
  #|      gl.samplerParameteri(sm, gl.TEXTURE_MAG_FILTER, filter);
  #|      gl.samplerParameteri(sm, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
  #|      gl.samplerParameteri(sm, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
  #|      return sm;
  #|    };
  #|    g.samplers = [sampler(gl.LINEAR), sampler(gl.NEAREST)];
  #|    g.white = gl.createTexture();
  #|    gl.bindTexture(gl.TEXTURE_2D, g.white);
  #|    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, 1, 1, 0, gl.RGBA, gl.UNSIGNED_BYTE,
  #|      new Uint8Array([255, 255, 255, 255]));
  #|    gl.uniform1i(gl.getUniformLocation(prog, "u_tex"), 0);
  #|    g.uView = gl.getUniformLocation(prog, "u_view");
  #|    g.uAlphaThreshold = gl.getUniformLocation(prog, "u_alpha_threshold");
  #|    gl.uniform1f(g.uAlphaThreshold, 0.0);
  #|    gl.disable(gl.STENCIL_TEST);
  #|    gl.colorMask(true, true, true, true);
  #|    gl.stencilMask(0xff);
  #|    gl.clearStencil(0);
  #|    g.vboCap = 0; g.iboCap = 0;
  #|    g.lastTex = undefined; g.lastFilter = -1; g.lastBlend = -1;
  #|    g.lastAlphaThreshold = 0.0; g.lastStencilMode = -1; g.lastStencilRef = -1;
  #|  };
  #|  // CPU-side staging, reused across frames.
  #|  g.vbytes = new ArrayBuffer(0);
  #|  g.f32 = new Float32Array(g.vbytes);
  #|  g.i32 = new Int32Array(g.vbytes);
  #|  g.u32idx = new Uint32Array(0);
  #|  g.viewMat = new Float32Array(9);
  #|  canvas.addEventListener("webglcontextlost", (e) => { e.preventDefault(); g.lost = true; });
  #|  canvas.addEventListener("webglcontextrestored", () => {
  #|    // Every GPU object is gone: rebuild the pipeline, re-upload textures.
  #|    g.textures = [];
  #|    g.init();
  #|    g.lost = false;
  #|    g.sources.forEach((src, slot) => { if (src) g.upload(slot, src); });
  #|  });
  #|  g.init();
  #|  return g;
  #|}

///|
extern "js" fn gl_is_null(g : Gl) -> Bool =
  #|(g) => g == null

///|
/// Upload RGBA8 pixels (straight alpha; premultiplied by the driver).
extern "js" fn gl_texture_from_pixels(
  g : Gl,
  slot : Int32,
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> Unit =
  #|(g, slot, w, h, px) => {
  #|  if (g.lost) { g.sources[slot] = { w, h, px }; return; } // uploaded on restore
  #|  g.upload(slot, { w, h, px });
  #|}

///|
#external
priv type JsImage

///|
/// Fetch and decode an image, then call `done(image, width, height)` or
/// `failed(message)`. Nothing touches the GPU yet.
extern "js" fn js_load_image(
  url : String,
  done : (JsImage, Int32, Int32) -> Unit,
  failed : (String) -> Unit,
) -> Unit =
  #|(url, done, failed) => {
  #|  const img = new Image();
  #|  img.crossOrigin = "anonymous"; // needs CORS headers for other origins
  #|  img.onload = () => done(img, img.naturalWidth, img.naturalHeight);
  #|  img.onerror = () => failed("could not load " + url);
  #|  img.src = url;
  #|}

///|
/// Returns an error message, or `""` on success.
extern "js" fn gl_texture_from_image(
  g : Gl,
  slot : Int32,
  img : JsImage,
) -> String =
  #|(g, slot, img) => {
  #|  if (g.lost) { g.sources[slot] = { img }; return ""; } // uploaded on restore
  #|  return g.upload(slot, { img });
  #|}

///|
extern "js" fn gl_delete_texture(g : Gl, slot : Int32) -> Unit =
  #|(g, slot) => {
  #|  g.lastTex = undefined;
  #|  if (g.textures[slot] && !g.lost) g.gl.deleteTexture(g.textures[slot]);
  #|  g.textures[slot] = null;
  #|  g.sources[slot] = null;
  #|}

///|
/// Match the drawing buffer to the canvas's CSS size × devicePixelRatio, then
/// return the CSS size as `[width, height]`.
extern "js" fn gl_sync_size(g : Gl) -> FixedArray[Double] =
  #|(g) => {
  #|  const c = g.canvas, dpr = window.devicePixelRatio || 1;
  #|  const r = c.getBoundingClientRect();
  #|  // Never report 0: a hidden canvas would make the camera divide by zero.
  #|  const w = Math.max(1, r.width), h = Math.max(1, r.height);
  #|  const pw = Math.max(1, Math.round(w * dpr)), ph = Math.max(1, Math.round(h * dpr));
  #|  if (c.width !== pw || c.height !== ph) { c.width = pw; c.height = ph; }
  #|  return [w, h];
  #|}

///|
/// Start a frame: upload vertex and index data, set the view, clear.
/// `floats` holds x, y, u, v per vertex; `colors` one packed RGBA8 each.
extern "js" fn gl_begin(
  g : Gl,
  floats : FixedArray[Double],
  colors : FixedArray[Int32],
  indices : FixedArray[Int32],
  view : FixedArray[Double],
  clear : FixedArray[Double],
) -> Unit =
  #|(g, floats, colors, indices, view, clear) => {
  #|  const gl = g.gl;
  #|  if (g.lost) return;
  #|  const n = colors.length, m = indices.length;
  #|  if (g.vbytes.byteLength < n * 20) {
  #|    g.vbytes = new ArrayBuffer(Math.max(n * 20, g.vbytes.byteLength * 2));
  #|    g.f32 = new Float32Array(g.vbytes);
  #|    g.i32 = new Int32Array(g.vbytes);
  #|  }
  #|  const f32 = g.f32, i32 = g.i32;
  #|  for (let i = 0; i < n; i++) {
  #|    const o = i * 5, s = i * 4;
  #|    f32[o] = floats[s]; f32[o + 1] = floats[s + 1]; f32[o + 2] = floats[s + 2]; f32[o + 3] = floats[s + 3];
  #|    i32[o + 4] = colors[i];
  #|  }
  #|  if (g.u32idx.length < m) g.u32idx = new Uint32Array(Math.max(m, g.u32idx.length * 2));
  #|  const idx = g.u32idx;
  #|  for (let i = 0; i < m; i++) idx[i] = indices[i];
  #|  // Grow GPU buffers geometrically; otherwise orphan and refill in place.
  #|  if (g.vboCap < n * 20) g.vboCap = Math.max(n * 20, g.vboCap * 2);
  #|  gl.bufferData(gl.ARRAY_BUFFER, g.vboCap, gl.STREAM_DRAW);
  #|  if (n > 0) gl.bufferSubData(gl.ARRAY_BUFFER, 0, new Uint8Array(g.vbytes), 0, n * 20);
  #|  if (g.iboCap < m * 4) g.iboCap = Math.max(m * 4, g.iboCap * 2);
  #|  gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, g.iboCap, gl.STREAM_DRAW);
  #|  if (m > 0) gl.bufferSubData(gl.ELEMENT_ARRAY_BUFFER, 0, idx, 0, m);
  #|  gl.viewport(0, 0, gl.drawingBufferWidth, gl.drawingBufferHeight);
  #|  gl.disable(gl.SCISSOR_TEST);
  #|  gl.disable(gl.STENCIL_TEST);
  #|  gl.colorMask(true, true, true, true);
  #|  gl.stencilMask(0xff);
  #|  gl.clearColor(clear[0], clear[1], clear[2], 1);
  #|  gl.clearStencil(0);
  #|  gl.clear(gl.COLOR_BUFFER_BIT | gl.STENCIL_BUFFER_BIT);
  #|  if (g.lastAlphaThreshold !== 0.0) {
  #|    gl.uniform1f(g.uAlphaThreshold, 0.0);
  #|    g.lastAlphaThreshold = 0.0;
  #|  }
  #|  g.lastStencilMode = 0; g.lastStencilRef = 0;
  #|  g.viewMat.set(view);
  #|  gl.uniformMatrix3fv(g.uView, false, g.viewMat);
  #|  gl.activeTexture(gl.TEXTURE0);
  #|}

///|
extern "js" fn gl_drawing_buffer_size(g : Gl) -> FixedArray[Double] =
  #|(g) => [g.gl.drawingBufferWidth, g.gl.drawingBufferHeight]

///|
/// Scissor in drawing-buffer pixels (origin bottom-left); `on = false`
/// disables it.
extern "js" fn gl_scissor(
  g : Gl,
  on : Bool,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Unit =
  #|(g, on, x, y, w, h) => {
  #|  const gl = g.gl;
  #|  if (g.lost) return;
  #|  if (on) { gl.enable(gl.SCISSOR_TEST); gl.scissor(x, y, w, h); } else gl.disable(gl.SCISSOR_TEST);
  #|}

///|
/// Configure stencil testing / mask writing.
/// mode: 0 off, 1 write (INCR where == level), 2 erase (DECR where == level),
/// 3 test (draw where == level).
extern "js" fn gl_stencil(
  g : Gl,
  mode : Int32,
  level : Int32,
  alpha_threshold : Double,
) -> Unit =
  #|(g, mode, level, alphaThreshold) => {
  #|  const gl = g.gl;
  #|  if (g.lost) return;
  #|  const refVal = level < 0 ? 0 : (level > 255 ? 255 : level);
  #|  const alpha = (mode === 1 || mode === 2) ? alphaThreshold : 0.0;
  #|  if (alpha !== g.lastAlphaThreshold) {
  #|    gl.uniform1f(g.uAlphaThreshold, alpha);
  #|    g.lastAlphaThreshold = alpha;
  #|  }
  #|  if (mode === g.lastStencilMode && refVal === g.lastStencilRef) return;
  #|  g.lastStencilMode = mode;
  #|  g.lastStencilRef = refVal;
  #|  if (mode === 0) {
  #|    gl.disable(gl.STENCIL_TEST);
  #|    gl.colorMask(true, true, true, true);
  #|    gl.stencilMask(0x00);
  #|  } else if (mode === 1) {
  #|    gl.enable(gl.STENCIL_TEST);
  #|    gl.colorMask(false, false, false, false);
  #|    gl.stencilMask(0xff);
  #|    gl.stencilFunc(gl.EQUAL, refVal, 0xff);
  #|    gl.stencilOp(gl.KEEP, gl.KEEP, gl.INCR);
  #|  } else if (mode === 2) {
  #|    gl.enable(gl.STENCIL_TEST);
  #|    gl.colorMask(false, false, false, false);
  #|    gl.stencilMask(0xff);
  #|    gl.stencilFunc(gl.EQUAL, refVal, 0xff);
  #|    gl.stencilOp(gl.KEEP, gl.KEEP, gl.DECR);
  #|  } else {
  #|    gl.enable(gl.STENCIL_TEST);
  #|    gl.colorMask(true, true, true, true);
  #|    gl.stencilMask(0x00);
  #|    gl.stencilFunc(gl.EQUAL, refVal, 0xff);
  #|    gl.stencilOp(gl.KEEP, gl.KEEP, gl.KEEP);
  #|  }
  #|}

///|
/// `slot < 0` draws with a 1×1 white texture (vertex colors only).
/// blend: 0 normal, 1 additive, 2 multiply, 3 opaque. filter: 0 linear, 1 nearest.
extern "js" fn gl_draw(
  g : Gl,
  slot : Int32,
  blend : Int32,
  filter : Int32,
  first : Int32,
  count : Int32,
) -> Unit =
  #|(g, slot, blend, filter, first, count) => {
  #|  const gl = g.gl;
  #|  if (g.lost || count <= 0) return;
  #|  const tex = (slot >= 0 && g.textures[slot]) || g.white;
  #|  if (tex !== g.lastTex) { gl.bindTexture(gl.TEXTURE_2D, tex); g.lastTex = tex; }
  #|  if (filter !== g.lastFilter) { gl.bindSampler(0, g.samplers[filter]); g.lastFilter = filter; }
  #|  if (blend !== g.lastBlend) {
  #|    if (blend === 3) gl.disable(gl.BLEND);
  #|    else {
  #|      gl.enable(gl.BLEND);
  #|      if (blend === 0) gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  #|      else if (blend === 1) gl.blendFunc(gl.ONE, gl.ONE);
  #|      else gl.blendFunc(gl.DST_COLOR, gl.ONE_MINUS_SRC_ALPHA);
  #|    }
  #|    g.lastBlend = blend;
  #|  }
  #|  gl.drawElements(gl.TRIANGLES, count, gl.UNSIGNED_INT, first * 4);
  #|}

///|
extern "js" fn js_request_frames(on_frame : (Double) -> Unit) -> Unit =
  #|(onFrame) => {
  #|  let last = null;
  #|  const tick = (now) => {
  #|    const dt = last === null ? 0 : (now - last) / 1000;
  #|    last = now;
  #|    onFrame(dt);
  #|    requestAnimationFrame(tick);
  #|  };
  #|  requestAnimationFrame(tick);
  #|}

///|
extern "js" fn js_log(msg : String) -> Unit =
  #|(msg) => console.log(msg)

///|
extern "js" fn js_fetch_text(
  url : String,
  done : (String) -> Unit,
  failed : (String) -> Unit,
) -> Unit =
  #|(url, done, failed) => {
  #|  fetch(url)
  #|    .then((r) => r.ok ? r.text() : Promise.reject(new Error(r.status + " " + r.statusText)))
  #|    .then((t) => done(t), (e) => failed("could not load " + url + ": " + e.message));
  #|}
