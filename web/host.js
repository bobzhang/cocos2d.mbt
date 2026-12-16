// Browser host runtime for cocos2d.mbt `wasm-gc` builds.
//
// Provides full parity with the `js` backend:
//   - Linear memory imported into Wasm (`cocos_host.memory`) before instantiation
//     so top-level initializers running in the Wasm start section can allocate
//     textures, audio buffers, or query viewport safely
//   - Zero-per-vertex binary transfers via WebAssembly.Memory TypedArray views
//     (automatically refreshed whenever `memory.grow` detaches the buffer)
//   - Opaque `externref` handles for WebGL2, Audio, and decoded Images (no
//     permanent host ID registries), with WeakRef DOM/window listeners and
//     FinalizationRegistry cleanup when dropped
//   - WebGL2 renderer (stencil masks, alpha-threshold discard, context-loss
//     pipeline & texture restoration, geometric VBO/IBO growth)
//   - DOM pointer/wheel/physical-key/blur input
//   - Offscreen 2D Canvas `system_font` atlas rendering
//   - `requestAnimationFrame`, `fetch_text`, and `console.log`
//   - WebAudio (lazy AudioContext, multi-event gesture unlock, async
//     suspend/resume reconciliation, safe createBuffer & decodeAudioData)
//   - Integer-ID callback dispatch via registered WasmGC FuncRef trampolines

const COMPILE_OPTIONS = {
  builtins: ["js-string"],
  importedStringConstants: "_",
};

function makeWeakRef(obj) {
  if (typeof WeakRef === "function") return new WeakRef(obj);
  return { deref: () => obj };
}

/**
 * Create a self-contained `cocos_host` import object and pre-bound
 * `WebAssembly.Memory`. Useful both in the browser (`runWasm`) and in
 * headless Node tests.
 */
export function createHost(initialMemory) {
  let memory = initialMemory || new WebAssembly.Memory({ initial: 1 });
  let cachedBuf = null;
  let u8View = null;
  let u32View = null;
  let f32View = null;
  let f64View = null;

  function attachMemory(mem) {
    if (!mem || mem === memory) return;
    memory = mem;
    cachedBuf = null;
    u8View = null;
    u32View = null;
    f32View = null;
    f64View = null;
  }

  function refreshViews() {
    if (!memory) {
      throw new Error("cocos_host: WebAssembly.Memory is not attached");
    }
    const buf = memory.buffer;
    if (buf !== cachedBuf) {
      cachedBuf = buf;
      u8View = new Uint8Array(buf);
      u32View = new Uint32Array(buf);
      f32View = new Float32Array(buf);
      f64View = new Float64Array(buf);
    }
  }

  // Registered WasmGC FuncRef trampolines (set once by `register_trampolines`).
  const cbs = {
    onFrame: null,
    onTextOk: null,
    onTextErr: null,
    onImageOk: null,
    onImageErr: null,
    onPointer: null,
    onWheel: null,
    onKey: null,
    onBlur: null,
    onInputFinalized: null,
    onSoundOk: null,
    onSoundErr: null,
    onVoiceEnded: null,
    onAudioFinalized: null,
  };

  // Automatic cleanup when MoonBit drops a `WebGpu` or `WebAudio` handle.
  // Held values intentionally never hold a strong reference back to the
  // registered handle object.
  const glFinalizer =
    typeof FinalizationRegistry === "function"
      ? new FinalizationRegistry((g) => {
          for (const fn of g.cleanups) {
            try {
              fn();
            } catch (_) {}
          }
          g.cleanups.length = 0;
          if (!g.lost) {
            for (let i = 0; i < g.textures.length; i++) {
              if (g.textures[i]) {
                try {
                  g.gl.deleteTexture(g.textures[i]);
                } catch (_) {}
              }
            }
          }
          g.textures.length = 0;
          g.sources.length = 0;
          g.pendingFontMetrics = null;
        })
      : null;

  const audioFinalizer =
    typeof FinalizationRegistry === "function"
      ? new FinalizationRegistry((state) => {
          if (state.detachUnlock) state.detachUnlock();
          for (const rec of state.voices.values()) {
            rec.src.onended = null;
            try {
              rec.src.stop();
            } catch (_) {}
            try {
              rec.src.disconnect();
            } catch (_) {}
            try {
              rec.gain.disconnect();
            } catch (_) {}
            if (rec.panner) {
              try {
                rec.panner.disconnect();
              } catch (_) {}
            }
          }
          state.voices.clear();
          state.sounds.clear();
          if (state.ctx && typeof state.ctx.close === "function") {
            try {
              const p = state.ctx.close();
              if (p && typeof p.catch === "function") p.catch(() => {});
            } catch (_) {}
          }
          state.ctx = null;
          state.master = null;
          if (cbs.onAudioFinalized) cbs.onAudioFinalized(state.id);
        })
      : null;

  // ---- WebGL2 ----

  function glCreate(canvasId) {
    if (typeof document === "undefined") return null;
    const canvas = document.getElementById(canvasId);
    if (!canvas) return null;
    const gl = canvas.getContext("webgl2", {
      alpha: false,
      premultipliedAlpha: true,
      antialias: true,
      depth: false,
      stencil: true,
    });
    if (!gl) return null;

    // textures[slot]: WebGLTexture; sources[slot]: what to re-upload after a
    // context loss (copied pixel bytes or a decoded HTMLImageElement/canvas).
    const g = {
      canvas,
      gl,
      lost: false,
      textures: [],
      sources: [],
      cleanups: [],
      viewMat: new Float32Array(9),
      pendingFontMetrics: null,
      vboCap: 0,
      iboCap: 0,
      lastTex: undefined,
      lastFilter: -1,
      lastBlend: -1,
      lastAlphaThreshold: 0.0,
      lastStencilMode: -1,
      lastStencilRef: -1,
    };

    g.upload = (slot, src) => {
      g.lastTex = undefined;
      if (g.textures[slot]) gl.deleteTexture(g.textures[slot]);
      g.textures[slot] = null;
      const t = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, t);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
      try {
        if (src.img) {
          gl.texImage2D(
            gl.TEXTURE_2D,
            0,
            gl.RGBA,
            gl.RGBA,
            gl.UNSIGNED_BYTE,
            src.img,
          );
        } else {
          gl.texImage2D(
            gl.TEXTURE_2D,
            0,
            gl.RGBA,
            src.w,
            src.h,
            0,
            gl.RGBA,
            gl.UNSIGNED_BYTE,
            src.px,
          );
        }
      } catch (e) {
        gl.deleteTexture(t);
        return String(e); // e.g. a cross-origin image without CORS
      } finally {
        gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
      }
      g.textures[slot] = t;
      g.sources[slot] = src;
      return "";
    };

    g.init = () => {
      const compile = (type, src) => {
        const sh = gl.createShader(type);
        gl.shaderSource(sh, src);
        gl.compileShader(sh);
        if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) {
          throw new Error(gl.getShaderInfoLog(sh));
        }
        return sh;
      };
      const vs = compile(
        gl.VERTEX_SHADER,
        `#version 300 es
        uniform mat3 u_view;
        layout(location = 0) in vec2 a_pos;
        layout(location = 1) in vec2 a_uv;
        layout(location = 2) in vec4 a_color;
        out vec2 v_uv;
        out vec4 v_color;
        void main() {
          vec3 p = u_view * vec3(a_pos, 1.0);
          gl_Position = vec4(p.xy, 0.0, 1.0);
          v_uv = a_uv;
          v_color = a_color;
        }`,
      );
      const fs = compile(
        gl.FRAGMENT_SHADER,
        `#version 300 es
        precision mediump float;
        uniform sampler2D u_tex;
        uniform float u_alpha_threshold;
        in vec2 v_uv;
        in vec4 v_color;
        out vec4 o_color;
        void main() {
          vec4 c = texture(u_tex, v_uv) * v_color;
          if (u_alpha_threshold > 0.0 && c.a < u_alpha_threshold) discard;
          o_color = c;
        }`,
      );
      const prog = gl.createProgram();
      gl.attachShader(prog, vs);
      gl.attachShader(prog, fs);
      gl.linkProgram(prog);
      if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) {
        throw new Error(gl.getProgramInfoLog(prog));
      }
      gl.deleteShader(vs);
      gl.deleteShader(fs);
      gl.useProgram(prog);
      gl.bindVertexArray(gl.createVertexArray());
      gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
      gl.enableVertexAttribArray(0);
      gl.vertexAttribPointer(0, 2, gl.FLOAT, false, 20, 0);
      gl.enableVertexAttribArray(1);
      gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 8);
      gl.enableVertexAttribArray(2);
      gl.vertexAttribPointer(2, 4, gl.UNSIGNED_BYTE, true, 20, 16);
      gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
      const sampler = (filter) => {
        const sm = gl.createSampler();
        gl.samplerParameteri(sm, gl.TEXTURE_MIN_FILTER, filter);
        gl.samplerParameteri(sm, gl.TEXTURE_MAG_FILTER, filter);
        gl.samplerParameteri(sm, gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE);
        gl.samplerParameteri(sm, gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE);
        return sm;
      };
      g.samplers = [sampler(gl.LINEAR), sampler(gl.NEAREST)];
      g.white = gl.createTexture();
      gl.bindTexture(gl.TEXTURE_2D, g.white);
      gl.texImage2D(
        gl.TEXTURE_2D,
        0,
        gl.RGBA,
        1,
        1,
        0,
        gl.RGBA,
        gl.UNSIGNED_BYTE,
        new Uint8Array([255, 255, 255, 255]),
      );
      gl.uniform1i(gl.getUniformLocation(prog, "u_tex"), 0);
      g.uView = gl.getUniformLocation(prog, "u_view");
      g.uAlphaThreshold = gl.getUniformLocation(prog, "u_alpha_threshold");
      gl.uniform1f(g.uAlphaThreshold, 0.0);
      gl.disable(gl.STENCIL_TEST);
      gl.colorMask(true, true, true, true);
      gl.stencilMask(0xff);
      gl.clearStencil(0);
      g.vboCap = 0;
      g.iboCap = 0;
      g.lastTex = undefined;
      g.lastFilter = -1;
      g.lastBlend = -1;
      g.lastAlphaThreshold = 0.0;
      g.lastStencilMode = -1;
      g.lastStencilRef = -1;
    };

    const handle = { g };
    const handleRef = makeWeakRef(handle);

    const onContextLost = (e) => {
      const h = handleRef.deref();
      if (!h) {
        if (typeof canvas.removeEventListener === "function") {
          canvas.removeEventListener("webglcontextlost", onContextLost);
        }
        return;
      }
      e.preventDefault();
      h.g.lost = true;
    };
    const onContextRestored = () => {
      const h = handleRef.deref();
      if (!h) {
        if (typeof canvas.removeEventListener === "function") {
          canvas.removeEventListener("webglcontextrestored", onContextRestored);
        }
        return;
      }
      h.g.textures = [];
      h.g.init();
      h.g.lost = false;
      h.g.sources.forEach((src, slot) => {
        if (src) h.g.upload(slot, src);
      });
    };
    canvas.addEventListener("webglcontextlost", onContextLost);
    canvas.addEventListener("webglcontextrestored", onContextRestored);
    g.cleanups.push(() => {
      if (typeof canvas.removeEventListener === "function") {
        canvas.removeEventListener("webglcontextlost", onContextLost);
        canvas.removeEventListener("webglcontextrestored", onContextRestored);
      }
    });

    g.init();
    if (glFinalizer) glFinalizer.register(handle, g);
    return handle;
  }

  function glTextureFromPixels(handle, slot, w, h, ptr, len) {
    if (!handle) return;
    const g = handle.g;
    refreshViews();
    // Copy out of linear memory so staging reuse never corrupts context-loss
    // restoration data.
    const px = u8View.slice(ptr, ptr + len);
    if (g.lost) {
      g.sources[slot] = { w, h, px };
      return;
    }
    g.upload(slot, { w, h, px });
  }

  function loadImage(url, cbId) {
    const img = new Image();
    img.crossOrigin = "anonymous";
    img.onload = () => {
      if (cbs.onImageOk) {
        cbs.onImageOk(cbId, img, img.naturalWidth | 0, img.naturalHeight | 0);
      }
    };
    img.onerror = () => {
      if (cbs.onImageErr) cbs.onImageErr(cbId, "could not load " + url);
    };
    img.src = url;
  }

  function glTextureFromImage(handle, slot, img) {
    if (!handle || !img) return "missing gl context or image";
    const g = handle.g;
    if (g.lost) {
      g.sources[slot] = { img };
      return "";
    }
    return g.upload(slot, { img });
  }

  function glDeleteTexture(handle, slot) {
    if (!handle) return;
    const g = handle.g;
    g.lastTex = undefined;
    if (g.textures[slot] && !g.lost) g.gl.deleteTexture(g.textures[slot]);
    g.textures[slot] = null;
    g.sources[slot] = null;
  }

  function glSyncSize(handle, outPtr) {
    if (!handle) return;
    const g = handle.g;
    const c = g.canvas;
    const dpr = (typeof window !== "undefined" && window.devicePixelRatio) || 1;
    const r = c.getBoundingClientRect();
    const w = Math.max(1, r.width);
    const h = Math.max(1, r.height);
    const pw = Math.max(1, Math.round(w * dpr));
    const ph = Math.max(1, Math.round(h * dpr));
    if (c.width !== pw || c.height !== ph) {
      c.width = pw;
      c.height = ph;
    }
    refreshViews();
    const base = outPtr >>> 3;
    f64View[base] = w;
    f64View[base + 1] = h;
  }

  function glDrawingBufferSize(handle, outPtr) {
    if (!handle) return;
    const g = handle.g;
    refreshViews();
    const base = outPtr >>> 3;
    f64View[base] = g.gl.drawingBufferWidth;
    f64View[base + 1] = g.gl.drawingBufferHeight;
  }

  function glBegin(handle, vPtr, vCount, iPtr, iCount, matPtr) {
    if (!handle) return;
    const g = handle.g;
    if (g.lost) return;
    const gl = g.gl;
    refreshViews();

    const vBytes = vCount * 20;
    const iBytes = iCount * 4;
    if (g.vboCap < vBytes) g.vboCap = Math.max(vBytes, g.vboCap * 2);
    gl.bufferData(gl.ARRAY_BUFFER, g.vboCap, gl.STREAM_DRAW);
    if (vCount > 0) {
      gl.bufferSubData(gl.ARRAY_BUFFER, 0, u8View, vPtr, vBytes);
    }

    if (g.iboCap < iBytes) g.iboCap = Math.max(iBytes, g.iboCap * 2);
    gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, g.iboCap, gl.STREAM_DRAW);
    if (iCount > 0) {
      gl.bufferSubData(gl.ELEMENT_ARRAY_BUFFER, 0, u32View, iPtr >>> 2, iCount);
    }

    const mBase = matPtr >>> 2;
    for (let k = 0; k < 9; k++) {
      g.viewMat[k] = f32View[mBase + k];
    }
    const cr = f32View[mBase + 9];
    const cg = f32View[mBase + 10];
    const cb = f32View[mBase + 11];

    gl.viewport(0, 0, gl.drawingBufferWidth, gl.drawingBufferHeight);
    gl.disable(gl.SCISSOR_TEST);
    gl.disable(gl.STENCIL_TEST);
    gl.colorMask(true, true, true, true);
    gl.stencilMask(0xff);
    gl.clearColor(cr, cg, cb, 1);
    gl.clearStencil(0);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.STENCIL_BUFFER_BIT);
    if (g.lastAlphaThreshold !== 0.0) {
      gl.uniform1f(g.uAlphaThreshold, 0.0);
      g.lastAlphaThreshold = 0.0;
    }
    g.lastStencilMode = 0;
    g.lastStencilRef = 0;
    gl.uniformMatrix3fv(g.uView, false, g.viewMat);
    gl.activeTexture(gl.TEXTURE0);
  }

  function glScissor(handle, on, x, y, w, h) {
    if (!handle) return;
    const g = handle.g;
    if (g.lost) return;
    const gl = g.gl;
    if (on) {
      gl.enable(gl.SCISSOR_TEST);
      gl.scissor(x, y, w, h);
    } else {
      gl.disable(gl.SCISSOR_TEST);
    }
  }

  function glStencil(handle, mode, level, alphaThreshold) {
    if (!handle) return;
    const g = handle.g;
    if (g.lost) return;
    const gl = g.gl;
    const refVal = level < 0 ? 0 : level > 255 ? 255 : level;
    const alpha = mode === 1 || mode === 2 ? alphaThreshold : 0.0;
    if (alpha !== g.lastAlphaThreshold) {
      gl.uniform1f(g.uAlphaThreshold, alpha);
      g.lastAlphaThreshold = alpha;
    }
    if (mode === g.lastStencilMode && refVal === g.lastStencilRef) return;
    g.lastStencilMode = mode;
    g.lastStencilRef = refVal;
    if (mode === 0) {
      gl.disable(gl.STENCIL_TEST);
      gl.colorMask(true, true, true, true);
      gl.stencilMask(0x00);
    } else if (mode === 1) {
      gl.enable(gl.STENCIL_TEST);
      gl.colorMask(false, false, false, false);
      gl.stencilMask(0xff);
      gl.stencilFunc(gl.EQUAL, refVal, 0xff);
      gl.stencilOp(gl.KEEP, gl.KEEP, gl.INCR);
    } else if (mode === 2) {
      gl.enable(gl.STENCIL_TEST);
      gl.colorMask(false, false, false, false);
      gl.stencilMask(0xff);
      gl.stencilFunc(gl.EQUAL, refVal, 0xff);
      gl.stencilOp(gl.KEEP, gl.KEEP, gl.DECR);
    } else {
      gl.enable(gl.STENCIL_TEST);
      gl.colorMask(true, true, true, true);
      gl.stencilMask(0x00);
      gl.stencilFunc(gl.EQUAL, refVal, 0xff);
      gl.stencilOp(gl.KEEP, gl.KEEP, gl.KEEP);
    }
  }

  function glDraw(handle, slot, blend, filter, first, count) {
    if (!handle) return;
    const g = handle.g;
    if (g.lost || count <= 0) return;
    const gl = g.gl;
    const tex = (slot >= 0 && g.textures[slot]) || g.white;
    if (tex !== g.lastTex) {
      gl.bindTexture(gl.TEXTURE_2D, tex);
      g.lastTex = tex;
    }
    if (filter !== g.lastFilter) {
      gl.bindSampler(0, g.samplers[filter]);
      g.lastFilter = filter;
    }
    if (blend !== g.lastBlend) {
      if (blend === 3) {
        gl.disable(gl.BLEND);
      } else {
        gl.enable(gl.BLEND);
        if (blend === 0) gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
        else if (blend === 1) gl.blendFunc(gl.ONE, gl.ONE);
        else gl.blendFunc(gl.DST_COLOR, gl.ONE_MINUS_SRC_ALPHA);
      }
      g.lastBlend = blend;
    }
    gl.drawElements(gl.TRIANGLES, count, gl.UNSIGNED_INT, first * 4);
  }

  // ---- Offscreen / 2D Canvas system_font ----

  function systemFont(handle, slot, cssFont, chars) {
    if (!handle) return 0;
    const g = handle.g;
    const canvas =
      typeof document !== "undefined"
        ? document.createElement("canvas")
        : new OffscreenCanvas(1, 1);
    let ctx = canvas.getContext("2d");
    const setup = () => {
      ctx.font = cssFont;
      ctx.direction = "ltr";
      ctx.textAlign = "left";
      ctx.textBaseline = "alphabetic";
      ctx.fillStyle = "#fff";
    };
    setup();
    const probe = ctx.measureText("Mg");
    const ascent = Math.ceil(
      probe.fontBoundingBoxAscent ?? probe.actualBoundingBoxAscent * 1.2,
    );
    const descent = Math.ceil(
      probe.fontBoundingBoxDescent ?? probe.actualBoundingBoxDescent * 1.5,
    );
    const lineHeight = ascent + descent;
    const bleed = 1;
    const pad = 3;
    const maxTex = g.gl.getParameter(g.gl.MAX_TEXTURE_SIZE) || 2048;
    const maxW = Math.min(2048, maxTex);
    const glyphs = [];
    let x = pad;
    let y = pad;
    let rowH = 0;
    let pageW = 0;
    for (const ch of chars) {
      const m = ctx.measureText(ch);
      const left = Math.ceil(m.actualBoundingBoxLeft) + bleed;
      const right = Math.ceil(m.actualBoundingBoxRight) + bleed;
      const asc = Math.ceil(m.actualBoundingBoxAscent) + bleed;
      const desc = Math.ceil(m.actualBoundingBoxDescent) + bleed;
      const w = Math.max(0, left + right);
      const h = Math.max(0, asc + desc);
      if (x + w + pad > maxW) {
        x = pad;
        y += rowH + pad;
        rowH = 0;
      }
      glyphs.push({
        code: ch.codePointAt(0),
        x,
        y,
        w,
        h,
        left,
        asc,
        adv: m.width,
      });
      x += w + pad;
      rowH = Math.max(rowH, h);
      pageW = Math.max(pageW, x);
    }
    const pageH = y + rowH + pad;
    if (pageH > maxTex) {
      g.pendingFontMetrics = null;
      return 0;
    }
    canvas.width = Math.max(1, pageW);
    canvas.height = Math.max(1, pageH);
    ctx = canvas.getContext("2d");
    setup();
    for (const q of glyphs) {
      ctx.fillText(String.fromCodePoint(q.code), q.x + q.left, q.y + q.asc);
    }
    if (g.lost) {
      g.sources[slot] = { img: canvas };
    } else {
      const err = g.upload(slot, { img: canvas });
      if (err) console.warn("cocos2d.mbt: font atlas upload failed: " + err);
    }
    const out = new Float64Array(4 + glyphs.length * 8);
    out[0] = lineHeight;
    out[1] = ascent;
    out[2] = canvas.width;
    out[3] = canvas.height;
    let o = 4;
    for (const q of glyphs) {
      out[o++] = q.code;
      out[o++] = q.x;
      out[o++] = q.y;
      out[o++] = q.w;
      out[o++] = q.h;
      out[o++] = -q.left;
      out[o++] = ascent - q.asc;
      out[o++] = q.adv;
    }
    g.pendingFontMetrics = out;
    return out.length;
  }

  function copyFontMetrics(handle, outPtr) {
    if (!handle) return;
    const g = handle.g;
    if (!g.pendingFontMetrics) return;
    refreshViews();
    f64View.set(g.pendingFontMetrics, outPtr >>> 3);
    g.pendingFontMetrics = null;
  }

  // ---- DOM Input ----

  function listen(handle, listenerId) {
    if (!handle) return;
    const g = handle.g;
    const c = g.canvas;
    const handleRef = makeWeakRef(handle);
    c.style.touchAction = "none";

    const at = (e) => {
      const r = c.getBoundingClientRect();
      return [e.clientX - r.left, e.clientY - r.top];
    };
    const pressed = new Set();
    let detached = false;

    const detach = () => {
      if (detached) return;
      detached = true;
      pressed.clear();
      if (typeof c.removeEventListener === "function") {
        c.removeEventListener("pointerdown", onPointerDown);
        c.removeEventListener("pointermove", onPointerMove);
        c.removeEventListener("pointerup", onPointerUp);
        c.removeEventListener("pointercancel", onPointerCancel);
        c.removeEventListener("contextmenu", onContextMenu);
        c.removeEventListener("wheel", onWheel);
      }
      if (typeof window !== "undefined" && typeof window.removeEventListener === "function") {
        window.removeEventListener("keydown", onKeyDown);
        window.removeEventListener("keyup", onKeyUp);
        window.removeEventListener("blur", onBlur);
      }
      if (cbs.onInputFinalized) cbs.onInputFinalized(listenerId);
    };

    const alive = () => {
      if (handleRef.deref()) return true;
      detach();
      return false;
    };

    const send = (kind, e) => {
      if (!alive() || !cbs.onPointer) return;
      const [x, y] = at(e);
      cbs.onPointer(listenerId, kind, e.pointerId | 0, x, y);
    };
    const onPointerDown = (e) => {
      if (!alive() || e.button !== 0) return;
      try {
        c.setPointerCapture(e.pointerId);
      } catch (_) {}
      e.preventDefault();
      pressed.add(e.pointerId);
      send(0, e);
    };
    const onPointerMove = (e) => send(pressed.has(e.pointerId) ? 1 : 4, e);
    const onPointerUp = (e) => {
      if (!alive() || !pressed.delete(e.pointerId)) return;
      send(2, e);
    };
    const onPointerCancel = (e) => {
      if (!alive() || !pressed.delete(e.pointerId)) return;
      send(3, e);
    };
    const onContextMenu = (e) => {
      if (!alive()) return;
      e.preventDefault();
    };
    const onWheel = (e) => {
      if (!alive()) return;
      e.preventDefault();
      if (!cbs.onWheel) return;
      const [x, y] = at(e);
      cbs.onWheel(listenerId, e.deltaX, e.deltaY, x, y);
    };
    const typing = (e) => {
      const t = e.target;
      return (
        t &&
        (t.isContentEditable ||
          t.tagName === "INPUT" ||
          t.tagName === "TEXTAREA")
      );
    };
    const gameKeys = new Set([
      "ArrowLeft",
      "ArrowRight",
      "ArrowUp",
      "ArrowDown",
      "Space",
      "Tab",
    ]);
    const onKeyDown = (e) => {
      if (!alive() || typing(e)) return;
      if (gameKeys.has(e.code)) e.preventDefault();
      if (cbs.onKey) {
        cbs.onKey(listenerId, 1, e.repeat ? 1 : 0, e.code, e.key);
      }
    };
    const onKeyUp = (e) => {
      if (!alive()) return;
      if (cbs.onKey) cbs.onKey(listenerId, 0, 0, e.code, e.key);
    };
    const onBlur = () => {
      if (!alive()) return;
      pressed.clear();
      if (cbs.onBlur) cbs.onBlur(listenerId);
    };

    c.addEventListener("pointerdown", onPointerDown);
    c.addEventListener("pointermove", onPointerMove);
    c.addEventListener("pointerup", onPointerUp);
    c.addEventListener("pointercancel", onPointerCancel);
    c.addEventListener("contextmenu", onContextMenu);
    c.addEventListener("wheel", onWheel, { passive: false });
    if (typeof window !== "undefined") {
      window.addEventListener("keydown", onKeyDown);
      window.addEventListener("keyup", onKeyUp);
      window.addEventListener("blur", onBlur);
    }
    g.cleanups.push(detach);
  }

  // ---- rAF, fetch_text, log ----

  function requestFrames(cbId) {
    let last = null;
    const tick = (now) => {
      const dt = last === null ? 0 : (now - last) / 1000;
      last = now;
      if (cbs.onFrame) cbs.onFrame(cbId, dt);
      requestAnimationFrame(tick);
    };
    requestAnimationFrame(tick);
  }

  function fetchText(url, cbId) {
    fetch(url)
      .then((r) =>
        r.ok
          ? r.text()
          : Promise.reject(new Error(r.status + " " + r.statusText)),
      )
      .then(
        (t) => {
          if (cbs.onTextOk) cbs.onTextOk(cbId, t);
        },
        (e) => {
          if (cbs.onTextErr) {
            cbs.onTextErr(cbId, "could not load " + url + ": " + e.message);
          }
        },
      );
  }

  function log(msg) {
    console.log(msg);
  }

  // ---- WebAudio ----

  function audioCreate(audioId) {
    const state = {
      id: audioId | 0,
      ctx: null,
      master: null,
      masterVol: 1.0,
      unlocked: false,
      paused: false,
      suspending: false,
      detachUnlock: null,
      sounds: new Map(), // slot -> { pcm, buffer, pendingBytes, cbId }
      voices: new Map(), // voiceId -> { src, gain, panner }
    };

    const decodePending = (slot, entry) => {
      if (!state.ctx || !entry.pendingBytes) return;
      const raw = entry.pendingBytes;
      entry.pendingBytes = null;
      let settled = false;
      const ok = (buf) => {
        if (settled) return;
        settled = true;
        if (state.sounds.get(slot) !== entry) return;
        entry.buffer = buf;
        const cbId = entry.cbId;
        entry.cbId = 0;
        if (cbId && cbs.onSoundOk) {
          cbs.onSoundOk(
            cbId,
            buf.sampleRate | 0,
            buf.numberOfChannels | 0,
            buf.length | 0,
          );
        }
      };
      const fail = (err) => {
        if (settled) return;
        settled = true;
        if (state.sounds.get(slot) !== entry) return;
        const cbId = entry.cbId;
        entry.cbId = 0;
        if (cbId && cbs.onSoundErr) {
          cbs.onSoundErr(cbId, String(err || "decodeAudioData failed"));
        }
      };
      try {
        const p = state.ctx.decodeAudioData(raw, ok, fail);
        if (p && typeof p.then === "function") p.then(ok, fail);
      } catch (err) {
        fail(err);
      }
    };
    state.decodePending = decodePending;

    const syncPause = () => {
      const ctx = state.ctx;
      if (!ctx) return;
      const wantSuspended = state.paused || !state.unlocked;
      if (wantSuspended) {
        if (ctx.state === "running" && !state.suspending) {
          state.suspending = true;
          try {
            const p = ctx.suspend();
            if (p && typeof p.then === "function") {
              p.then(
                () => {
                  state.suspending = false;
                  if (!state.paused && state.unlocked) syncPause();
                },
                () => {
                  state.suspending = false;
                },
              );
            } else {
              state.suspending = false;
            }
          } catch (_) {
            state.suspending = false;
          }
        }
      } else if (ctx.state !== "running") {
        // Never gate resume() on an earlier pending resume(): without user
        // activation (e.g. touchstart/pointerdown), browsers keep that promise
        // pending until a later activating event (touchend/pointerup/click)
        // calls resume() again.
        try {
          const p = ctx.resume();
          if (p && typeof p.then === "function") {
            p.then(
              () => {
                if (ctx.state === "running" && state.detachUnlock) {
                  state.detachUnlock();
                }
                if (state.paused) syncPause();
              },
              () => {},
            );
          }
        } catch (_) {}
      } else if (state.detachUnlock) {
        state.detachUnlock();
      }
    };
    state.syncPause = syncPause;

    const ensureCtx = () => {
      if (state.ctx) return state.ctx;
      const Ctor =
        typeof window !== "undefined" &&
        (window.AudioContext || window.webkitAudioContext);
      if (!Ctor) return null;
      try {
        const ctx = new Ctor();
        ctx.onstatechange = () => {
          if (ctx.state === "running" && state.detachUnlock) {
            state.detachUnlock();
          }
        };
        const master = ctx.createGain();
        master.gain.value = state.masterVol;
        master.connect(ctx.destination);
        state.ctx = ctx;
        state.master = master;
        for (const [slot, entry] of state.sounds.entries()) {
          if (entry.pendingBytes) decodePending(slot, entry);
        }
        return ctx;
      } catch (_) {
        return null;
      }
    };
    state.ensureCtx = ensureCtx;

    const handle = { state };
    const handleRef = makeWeakRef(handle);

    if (typeof window !== "undefined") {
      const events = [
        "pointerdown",
        "pointerup",
        "touchstart",
        "touchend",
        "mousedown",
        "click",
        "keydown",
      ];
      const detach = () => {
        for (const ev of events) window.removeEventListener(ev, unlock, true);
        state.detachUnlock = null;
      };
      state.detachUnlock = detach;
      const unlock = () => {
        const h = handleRef.deref();
        if (!h) {
          detach();
          return;
        }
        h.state.unlocked = true;
        const ctx = h.state.ensureCtx();
        if (!ctx) return;
        h.state.syncPause();
      };
      for (const ev of events) window.addEventListener(ev, unlock, true);
    }

    if (audioFinalizer) audioFinalizer.register(handle, state);
    return handle;
  }

  function audioCreateSound(handle, slot, ptr, count, rate, channels) {
    if (!handle) return;
    const state = handle.state;
    refreshViews();
    const base = ptr >>> 2;
    const samples = f32View.slice(base, base + count);
    const pcm = {
      samples,
      rate: rate | 0,
      channels: channels | 0,
    };
    state.sounds.set(slot, {
      pcm,
      buffer: null,
      pendingBytes: null,
      cbId: 0,
    });
  }

  function audioLoadSound(handle, slot, url, cbId) {
    if (!handle) return;
    const state = handle.state;
    const entry = { pcm: null, buffer: null, pendingBytes: null, cbId };
    state.sounds.set(slot, entry);
    fetch(url)
      .then((res) => {
        if (!res.ok) throw new Error(`HTTP ${res.status} loading ${url}`);
        return res.arrayBuffer();
      })
      .then((arrBuf) => {
        if (state.sounds.get(slot) !== entry) return;
        entry.pendingBytes = arrBuf;
        if (state.ctx) state.decodePending(slot, entry);
      })
      .catch((err) => {
        if (state.sounds.get(slot) !== entry) return;
        const id = entry.cbId;
        entry.cbId = 0;
        if (id && cbs.onSoundErr) cbs.onSoundErr(id, String(err));
      });
  }

  function audioDestroySound(handle, slot) {
    if (!handle) return;
    handle.state.sounds.delete(slot);
  }

  function audioCanPlay(handle) {
    if (!handle) return 0;
    const state = handle.state;
    if (!state.unlocked || state.paused || !state.ctx) return 0;
    return state.ctx.state === "running" ? 1 : 0;
  }

  function audioPlay(
    handle,
    soundSlot,
    voiceId,
    volume,
    pitch,
    pan,
    looping,
    cbId,
  ) {
    if (!handle) return 0;
    const state = handle.state;
    if (
      !state.unlocked ||
      state.paused ||
      !state.ctx ||
      state.ctx.state !== "running"
    ) {
      return 0;
    }
    const entry = state.sounds.get(soundSlot);
    if (!entry) return 0;
    const ctx = state.ctx;
    if (!entry.buffer) {
      if (!entry.pcm) return 0;
      const { samples, rate, channels } = entry.pcm;
      const frames = (samples.length / channels) | 0;
      if (frames <= 0 || channels <= 0 || rate <= 0) return 0;
      let buf;
      try {
        buf = ctx.createBuffer(channels, frames, rate);
      } catch (_) {
        return 0;
      }
      if (channels === 1) {
        buf.copyToChannel(samples, 0);
      } else {
        for (let c = 0; c < channels; c++) {
          const ch = buf.getChannelData(c);
          for (let f = 0; f < frames; f++) ch[f] = samples[f * channels + c];
        }
      }
      entry.buffer = buf;
      entry.pcm = null;
    }
    const src = ctx.createBufferSource();
    src.buffer = entry.buffer;
    src.loop = !!looping;
    src.playbackRate.value = pitch;
    const gain = ctx.createGain();
    gain.gain.value = volume;
    src.connect(gain);
    let panner = null;
    if (typeof ctx.createStereoPanner === "function") {
      panner = ctx.createStereoPanner();
      panner.pan.value = pan;
      gain.connect(panner);
      panner.connect(state.master);
    } else {
      gain.connect(state.master);
    }
    const rec = { src, gain, panner };
    state.voices.set(voiceId, rec);
    src.onended = () => {
      if (state.voices.get(voiceId) === rec) {
        state.voices.delete(voiceId);
        if (cbs.onVoiceEnded) cbs.onVoiceEnded(cbId, voiceId);
      }
    };
    try {
      src.start(0);
    } catch (_) {
      state.voices.delete(voiceId);
      return 0;
    }
    return 1;
  }

  function audioStop(handle, voiceId) {
    if (!handle) return;
    const state = handle.state;
    const rec = state.voices.get(voiceId);
    if (!rec) return;
    state.voices.delete(voiceId);
    rec.src.onended = null;
    try {
      rec.src.stop();
    } catch (_) {}
    try {
      rec.src.disconnect();
    } catch (_) {}
    try {
      rec.gain.disconnect();
    } catch (_) {}
    if (rec.panner) {
      try {
        rec.panner.disconnect();
      } catch (_) {}
    }
  }

  function audioSetVolume(handle, voiceId, volume) {
    if (!handle) return;
    const rec = handle.state.voices.get(voiceId);
    if (rec) rec.gain.gain.value = volume;
  }

  function audioStopAll(handle) {
    if (!handle) return;
    const state = handle.state;
    for (const rec of state.voices.values()) {
      rec.src.onended = null;
      try {
        rec.src.stop();
      } catch (_) {}
      try {
        rec.src.disconnect();
      } catch (_) {}
      try {
        rec.gain.disconnect();
      } catch (_) {}
      if (rec.panner) {
        try {
          rec.panner.disconnect();
        } catch (_) {}
      }
    }
    state.voices.clear();
  }

  function audioSetMasterVolume(handle, volume) {
    if (!handle) return;
    const state = handle.state;
    state.masterVol = volume;
    if (state.master) state.master.gain.value = volume;
  }

  function audioPauseAll(handle) {
    if (!handle) return;
    const state = handle.state;
    state.paused = true;
    state.syncPause();
  }

  function audioResumeAll(handle) {
    if (!handle) return;
    const state = handle.state;
    state.paused = false;
    state.syncPause();
  }

  // ---- Fallback spectest stdout buffer (for MoonBit println without js-string) ----
  let printBuf = "";
  function printChar(ch) {
    if (ch === 10) {
      console.log(printBuf);
      printBuf = "";
    } else {
      printBuf += String.fromCharCode(ch);
    }
  }

  const imports = {
    console: {
      log: (s) => console.log(s),
    },
    spectest: {
      print_char: printChar,
    },
    cocos_host: {
      memory,
      register_trampolines: (
        onFrame,
        onTextOk,
        onTextErr,
        onImageOk,
        onImageErr,
        onPointer,
        onWheel,
        onKey,
        onBlur,
        onInputFinalized,
        onSoundOk,
        onSoundErr,
        onVoiceEnded,
        onAudioFinalized,
      ) => {
        cbs.onFrame = onFrame;
        cbs.onTextOk = onTextOk;
        cbs.onTextErr = onTextErr;
        cbs.onImageOk = onImageOk;
        cbs.onImageErr = onImageErr;
        cbs.onPointer = onPointer;
        cbs.onWheel = onWheel;
        cbs.onKey = onKey;
        cbs.onBlur = onBlur;
        cbs.onInputFinalized = onInputFinalized;
        cbs.onSoundOk = onSoundOk;
        cbs.onSoundErr = onSoundErr;
        cbs.onVoiceEnded = onVoiceEnded;
        cbs.onAudioFinalized = onAudioFinalized;
      },
      gl_create: glCreate,
      gl_texture_from_pixels: glTextureFromPixels,
      load_image: loadImage,
      gl_texture_from_image: glTextureFromImage,
      gl_delete_texture: glDeleteTexture,
      gl_sync_size: glSyncSize,
      gl_drawing_buffer_size: glDrawingBufferSize,
      gl_begin: glBegin,
      gl_scissor: glScissor,
      gl_stencil: glStencil,
      gl_draw: glDraw,
      system_font: systemFont,
      copy_font_metrics: copyFontMetrics,
      listen,
      request_frames: requestFrames,
      fetch_text: fetchText,
      log,
      audio_create: audioCreate,
      audio_create_sound: audioCreateSound,
      audio_load_sound: audioLoadSound,
      audio_destroy_sound: audioDestroySound,
      audio_can_play: audioCanPlay,
      audio_play: audioPlay,
      audio_stop: audioStop,
      audio_set_volume: audioSetVolume,
      audio_stop_all: audioStopAll,
      audio_set_master_volume: audioSetMasterVolume,
      audio_pause_all: audioPauseAll,
      audio_resume_all: audioResumeAll,
    },
  };

  return { imports, memory, attachMemory };
}

/**
 * Fetch, instantiate, and start a cocos2d.mbt `wasm-gc` module in the browser.
 */
export async function runWasm(wasmUrl) {
  const host = createHost();
  const res = await fetch(wasmUrl);
  if (!res.ok) {
    throw new Error(`HTTP ${res.status} loading ${wasmUrl}`);
  }
  const mime = (res.headers.get("content-type") || "")
    .split(";")[0]
    .trim()
    .toLowerCase();
  let result;
  if (
    typeof WebAssembly.instantiateStreaming === "function" &&
    mime === "application/wasm"
  ) {
    const fallbackRes = res.clone();
    try {
      result = await WebAssembly.instantiateStreaming(
        res,
        host.imports,
        COMPILE_OPTIONS,
      );
    } catch (_) {
      const bytes = await fallbackRes.arrayBuffer();
      result = await WebAssembly.instantiate(
        bytes,
        host.imports,
        COMPILE_OPTIONS,
      );
    }
  } else {
    const bytes = await res.arrayBuffer();
    result = await WebAssembly.instantiate(
      bytes,
      host.imports,
      COMPILE_OPTIONS,
    );
  }
  const { instance } = result;
  if (instance.exports.memory) {
    host.attachMemory(instance.exports.memory);
  }
  if (typeof instance.exports._start === "function") {
    instance.exports._start();
  }
  return { instance, host };
}
