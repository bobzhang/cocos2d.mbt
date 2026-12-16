# WasmGC Browser Backend Design Notes (`ws/wasmgc`)

## Overview

`cocos2d.mbt` now runs in the browser on both MoonBit's **`js`** and **`wasm-gc`** targets with full feature parity and zero changes to demo or engine code:

- **Target-independent browser layer (`web/`, gated to `[ "js", "wasm-gc" ]`)**: `app.mbt`, `audio.mbt`, `font.mbt`, `frames.mbt`, `gpu.mbt`, `input.mbt`, `pack.mbt`, `pack_wbtest.mbt` are shared unchanged across both browser backends.
- **JS inline FFI (`web/`, gated to `[ "js" ]`)**: `ffi.mbt`, `audio_ffi.mbt`, `font_ffi.mbt`, `input_ffi.mbt`, `audio_wbtest.mbt`.
- **WasmGC FFI (`web/`, gated to `[ "wasm-gc" ]`)**:
  - `mem_wasmgc.mbt` — linear-memory staging buffer, page growth, and binary packers.
  - `callbacks_wasmgc.mbt` — integer-ID callback tables and `FuncRef` trampoline registration/dispatch.
  - `ffi_wasmgc.mbt` — WebGL2, image loading, rAF, `fetch_text`, and `log` host imports.
  - `font_wasmgc.mbt` — Offscreen/2D Canvas `system_font` atlas host imports + linear-memory metrics copy.
  - `input_wasmgc.mbt` — DOM input host import.
  - `audio_wasmgc.mbt` — WebAudio host imports + eager callback cancellation.
  - `wasmgc_wbtest.mbt` — WasmGC whitebox tests for linear memory growth, binary packing, and callback lifecycle.
- **Browser host JS runtime (`web/host.js`)**: zero-dependency ES module exporting `createHost()` and `runWasm(wasmUrl)` implementing the `"cocos_host"` import namespace.
- **`app/moon.pkg`**: `#cfg(any(target="js", target="wasm-gc"))` imports `dii/cocos2d/web` and compiles `app_js.mbt`, `assets_js.mbt`, `audio_js.mbt` for both `"js"` and `"wasm-gc"`.
- **All 9 demos (`examples/*/moon.pkg`, `examples/*/index.html`)**: `supported_targets = "js+wasm-gc+native"` with `"wasm-gc"` link options; each `index.html` loads JS by default and loads `../../web/host.js` + `/_build/wasm-gc/debug/build/examples/<name>/<name>.wasm` when `?wasm` is present in `location.search`.

---

## Toolchain & Interop Choices (`moon 0.1.20261207` / `moonc v1.0.0-rc2`)

Every executable demo's `moon.pkg` configures the `wasm-gc` linker with:

```moonbit
"wasm-gc": {
  "export-memory-name": "memory",
  "use-js-builtin-string": true,
}
```

### 1. Zero-Copy Strings via WebAssembly JS String Builtins
With `"use-js-builtin-string": true`, MoonBit compiles `String` directly to WasmGC `(ref extern)` using the `wasm:js-string` proposal and imported string constants (`importedStringConstants: "_"`). Passing canvas IDs, URLs, CSS font strings, keyboard `code`/`key` strings, and fetched text files across the WasmGC ↔ JS boundary requires **zero UTF-8/UTF-16 encoding or linear-memory copying**.

Supported in Chrome 130+, Firefox 134+, Safari 18.2+, and Node 23+.

Note on `moon test --target wasm-gc`: whitebox tests in library package `web/` run under `moonrun` without `"use-js-builtin-string"`. Because `web/wasmgc_wbtest.mbt` exercises linear-memory packing and callback tables directly without calling host imports, `moonc` dead-code-eliminates unused `"cocos_host"` imports during test builds so all 232 `wasm-gc` tests run cleanly in `moonrun`.

### 2. Binary Transfer via Linear Memory (Zero Per-Vertex FFI Calls)
MoonBit's `wasm-gc` runtime keeps all GC values (`FixedArray`, `Bytes`, structs) on the WasmGC heap and leaves linear memory (`$moonbit.memory`, exported as `"memory"`) completely free (byte literals use passive data segments with `array.new_data`).

`web/mem_wasmgc.mbt` owns linear memory layout and growth via inline `extern "wasm"` WAT instructions (`memory.size`, `memory.grow`, `i32.store8`, `i32.store`, `f32.store`, `f64.load`):

| Offset | Alignment | Purpose |
|---|---|---|
| `0..16` (`OUT_SCRATCH_PTR`) | 8-byte | 2×`f64` out-parameters for `gl_sync_size` (CSS viewport) and `gl_drawing_buffer_size`. |
| `256..` (`STAGING_BASE`) | 8-byte | Dynamic staging buffer grown on demand in 64 KiB pages (`mem_ensure`). |

All bulk binary payloads cross in **one FFI call**:
- **Per-frame render upload (`pack_frame_to_mem` → `gl_begin`)**:
  - `mat_ptr` (48 bytes): 9×`f32` column-major view matrix + 3×`f32` clear RGB.
  - `v_ptr` (`v_count * 20` bytes): interleaved vertices (`x, y, u, v` as `f32` + packed premultiplied RGBA8 as `i32`).
  - `i_ptr` (`i_count * 4` bytes): packed `u32` triangle indices.
  - `web/host.js` uploads directly to WebGL2 via `gl.bufferSubData(gl.ARRAY_BUFFER, 0, u8View, vPtr, vBytes)` and `gl.bufferSubData(gl.ELEMENT_ARRAY_BUFFER, 0, u32View, iPtr >>> 2, iCount)` with no intermediate JS CPU staging copy.
- **RGBA8 textures (`pack_bytes_to_mem` → `gl_texture_from_pixels`)**: packs 4 bytes at a time via `i32.store` (plus trailing `i32.store8`); `host.js` slices an independent `Uint8Array` copy so `g.sources[slot]` survives both staging reuse and WebGL context loss.
- **Float32 PCM audio (`pack_f32s_to_mem` → `audio_create_sound`)**: packs `FixedArray[Float]` directly as `f32`; `host.js` slices an independent `Float32Array` copy for lazy `AudioBuffer` creation on first play after user-gesture unlock.
- **System font metrics (`system_font` + `copy_font_metrics`)**: two-step protocol so MoonBit always owns memory growth:
  1. `host_system_font` renders the 2D canvas atlas, uploads it to WebGL2, caches the `Float64Array` metrics in `g.pendingFontMetrics`, and returns `count`.
  2. MoonBit calls `mem_staging(count * 8)` (growing memory if needed), calls `host_copy_font_metrics(g, ptr)` to bulk-copy via `f64View.set(...)` and null out `g.pendingFontMetrics`, then reads the `Double`s into `FixedArray[Double]`.

**Handling `memory.grow` cleanly**: Whenever `memory.grow` executes in Wasm, WebAssembly detaches the previous `memory.buffer` `ArrayBuffer`. `web/host.js` caches `(cachedBuf, u8View, u32View, f32View, f64View)` and checks `memory.buffer !== cachedBuf` before every linear-memory access — zero allocations in steady state, and automatic re-wrapping on growth.

### 3. Callbacks via Integer IDs + Self-Registered `FuncRef` Trampolines
WasmGC closures cannot be called directly from JS, and `moonc link-core -exported_functions` only exports functions from the `-main` executable package (not library packages like `web/`).

Instead, `web/callbacks_wasmgc.mbt` registers closed `FuncRef` trampolines once lazily (`ensure_trampolines()` → `cocos_host.register_trampolines(...)`). Under the WasmGC JS API, typed function references passed to JS are directly callable functions, so **no demo `main.mbt` needs any boilerplate exports**.

All closures live in typed `CbTable[T]` maps keyed by monotonic 32-bit integer IDs (preventing ABA collisions from stale/late callbacks):

| Callback Kind | Lifetime | Cleanup / Leak Prevention |
|---|---|---|
| `frame_cbs` (`requestAnimationFrame`) | Persistent | Dispatched via `get(id)`. |
| `input_cbs` (`listen`) | Persistent per canvas | Single ID covers pointer, wheel, key, and blur handlers. |
| `text_cbs` (`fetch_text`) | One-shot pair `(done, failed)` | `take(id)` removes both closures before invoking whichever settles. |
| `image_cbs` (`load_image`) | One-shot pair `(done, failed)` | `take(id)` removes both closures; `host.js` passes a transient `imgId` deleted in a `finally` block so destroyed handles never leak DOM `Image` objects. |
| `sound_load_cbs` (`audio_load_sound`) | One-shot pair `(on_ready, on_error)` | Tracked by `(state, slot)` in `pending_sound_loads`; eagerly cancelled and freed on `destroy_sound` or slot overwrite even if network/decode never finishes. |
| `voice_ended_cbs` (`audio_play`) | One-shot `on_ended` | Tracked by `(state, voice_id)` in `active_voice_cbs`; eagerly cancelled and freed on failed start, `stop`, or `stop_all` (scoped to `state` only). |

---

## Feature Parity with `js` Backend

`web/host.js` mirrors `web/ffi.mbt`, `web/input_ffi.mbt`, `web/font_ffi.mbt`, and `web/audio_ffi.mbt`:
- **WebGL2**: `stencil: true`, `u_alpha_threshold` fragment discard, 4 blend modes (`Normal`, `Additive`, `Multiply`, `Opaque`), `Linear`/`Nearest` samplers, cached pipeline state, geometric VBO/IBO growth, and full `webglcontextlost`/`webglcontextrestored` pipeline rebuild + texture re-upload.
- **DOM input**: primary-button pointer down/move/up/cancel + unpressed hover, `touchAction = "none"`, passive-false wheel, physical key codes (`KeyboardEvent.code`), text-input focus guard, key-up pass-through, and window blur reset.
- **System font**: 2D canvas glyph measurement with 1-px bleed margin, 3-px shelf padding, `ltr` direction guard, `MAX_TEXTURE_SIZE` downscale retry, and context-loss preservation.
- **WebAudio**: lazy `AudioContext`, multi-event capture-phase unlock (`pointerdown`, `pointerup`, `touchstart`, `touchend`, `mousedown`, `click`, `keydown`), async `suspend`/`resume` reconciliation (`syncPause`), guarded `createBuffer` & dual callback/Promise `decodeAudioData`, stereo panning, master/per-voice gain, and pause/resume.
- **Streaming instantiation fallback**: `runWasm` uses `WebAssembly.instantiateStreaming` when the server sends `application/wasm`, and falls back to `res.arrayBuffer()` + `WebAssembly.instantiate` for static file servers (such as `python3 -m http.server`) that serve `.wasm` as `application/octet-stream`.

---

## Running in the Browser

```sh
moon build --target wasm-gc
python3 -m http.server 8000
# Open http://localhost:8000/examples/web_demo/index.html?wasm
```

Omit `?wasm` to run the default `js` build (`moon build --target js`).

---

## Verification & Known Gaps

- **Automated verification**:
  - `moon check` (`-d`), `moon test`, and `moon build` pass on all 3 targets (`js`, `wasm-gc`, `native` `--release`), building all 9 demos cleanly with 0 warnings.
  - `web/wasmgc_wbtest.mbt` verifies linear-memory growth across pages, interleaved 20-byte vertex / u32 index / view+clear / RGBA8 / Float32 PCM / f64 metrics packing, and one-shot / cancellation callback lifecycle in `moonrun`.
  - A headless Node 25 E2E harness instantiated all 9 compiled `.wasm` demos through `web/host.js` with mocked WebGL2, 2D Canvas, DOM events, `fetch`, `Image`, and `AudioContext`, verifying shader compilation, draw calls, VBO/IBO uploads, stencil masks (`widgets`), dynamic linear-memory growth (`fireworks`, `star_catcher`, `tile_world`, `widgets`), audio unlock/playback (`fireworks`), and `webglcontextlost` → `webglcontextrestored` recovery.
- **Known gaps / browser requirements**:
  - Requires a browser with WasmGC + JS String Builtins support (Chrome 130+, Firefox 134+, Safari 18.2+). Older browsers without `builtins: ["js-string"]` should use the default `js` build.
  - Visual/audible spot-checking in a live browser window (GPU pixel output and speaker audio) is manual; headless verification covers all WasmGC ↔ JS interop paths, memory layout, and GL/Audio API calls.
