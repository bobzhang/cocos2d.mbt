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
- **`app/moon.pkg`**: `#cfg(any(target="js", target="wasm-gc"))` imports `bobzhang/cocos2d/web` and compiles `app_js.mbt`, `assets_js.mbt`, `audio_js.mbt` for both `"js"` and `"wasm-gc"`.
- **All 9 demos (`examples/*/moon.pkg`, `examples/*/index.html`)**: `supported_targets = "js+wasm-gc+native"` with `"wasm-gc"` link options; each `index.html` loads JS by default and loads `../../web/host.js` + `/_build/wasm-gc/debug/build/examples/<name>/<name>.wasm` when `?wasm` is present in `location.search`.

---

## Toolchain & Interop Choices (`moon 0.1.20261207` / `moonc v1.0.0-rc2`)

Every executable demo's `moon.pkg` configures the `wasm-gc` linker with:

```moonbit
"wasm-gc": {
  "import-memory": { "module": "cocos_host", "name": "memory" },
  "use-js-builtin-string": true,
}
```

### 1. Zero-Copy Strings via WebAssembly JS String Builtins
With `"use-js-builtin-string": true`, MoonBit compiles `String` directly to WasmGC `(ref extern)` using the `wasm:js-string` proposal and imported string constants (`importedStringConstants: "_"`). Passing canvas IDs, URLs, CSS font strings, keyboard `code`/`key` strings, and fetched text files across the WasmGC ↔ JS boundary requires **zero UTF-8/UTF-16 encoding or linear-memory copying**.

Supported in Chrome 130+, Firefox 134+, Safari 18.2+, and Node 23+.

Note on `moon test --target wasm-gc`: whitebox tests in library package `web/` run under `moonrun` without `"use-js-builtin-string"`. Because `web/wasmgc_wbtest.mbt` exercises linear-memory packing and callback tables directly without calling host imports, `moonc` dead-code-eliminates unused `"cocos_host"` imports during test builds so all 232 `wasm-gc` tests run cleanly in `moonrun`.

### 2. Binary Transfer via Imported Linear Memory (Zero Per-Vertex FFI Calls)
MoonBit's `wasm-gc` runtime keeps all GC values (`FixedArray`, `Bytes`, structs) on the WasmGC heap and leaves linear memory (`$moonbit.memory`) completely free (byte literals use passive data segments with `array.new_data`).

Executable demos import linear memory from `"cocos_host" "memory"` (`import-memory` in `moon.pkg`), which `createHost()` pre-allocates (`new WebAssembly.Memory({ initial: 1 })`) and attaches **before** `WebAssembly.instantiate`. That guarantees linear memory is already live during the Wasm `start` section when MoonBit top-level `let` initializers run (e.g. creating textures or PCM buffers at module load time). `runWasm` also calls `attachMemory(instance.exports.memory)` if a module exports its own memory instead. Library tests under `moon test --target wasm-gc` use `moonrun`'s default internal linear memory without needing `import-memory`.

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

### 3. Opaque `externref` Handles & Integer-ID Callbacks + Self-Registered `FuncRef` Trampolines
`Gl`, `JsImage`, and `RawAudioState` are `#external` opaque `externref` handles passed directly across the WasmGC ↔ JS boundary — there are no permanent `glContexts`, `audioStates`, or `pendingImages` Maps in `web/host.js`. `gl_is_null` is a zero-FFI inline WAT `ref.is_null` check. DOM/window event listeners (`webglcontextlost`, `webglcontextrestored`, pointer/wheel/key/blur, and WebAudio unlock listeners) hold `WeakRef`s to the handle object, and `FinalizationRegistry` callbacks automatically detach listeners, delete WebGL textures / close `AudioContext`, and invoke MoonBit cleanup trampolines (`on_input_finalized`, `on_audio_finalized`) if a `WebGpu` or `WebAudio` instance is discarded.

WasmGC closures cannot be called directly from JS, and `moonc link-core -exported_functions` only exports functions from the `-main` executable package (not library packages like `web/`).

Instead, `web/callbacks_wasmgc.mbt` registers closed `FuncRef` trampolines once lazily (`ensure_trampolines()` → `cocos_host.register_trampolines(...)`). Under the WasmGC JS API, typed function references passed to JS are directly callable functions, so **no demo `main.mbt` needs any boilerplate exports**.

All closures live in typed `CbTable[T]` maps keyed by monotonic 32-bit integer IDs (preventing ABA collisions from stale/late callbacks):

| Callback Kind | Lifetime | Cleanup / Leak Prevention |
|---|---|---|
| `frame_cbs` (`requestAnimationFrame`) | Persistent | Dispatched via `get(id)`. |
| `input_cbs` (`listen`) | Persistent per canvas | Single ID covers pointer, wheel, key, and blur handlers; removed via `on_input_finalized` when `WebGpu` is GC'd. |
| `text_cbs` (`fetch_text`) | One-shot pair `(done, failed)` | `take(id)` removes both closures before invoking whichever settles. |
| `image_cbs` (`load_image`) | One-shot pair `(done, failed)` | `take(id)` removes both closures; `HTMLImageElement` passes directly as `externref` with no host map. |
| `sound_load_cbs` (`audio_load_sound`) | One-shot pair `(on_ready, on_error)` | Tracked by `(state, slot)` in `pending_sound_loads`; eagerly cancelled and freed on `destroy_sound`, slot overwrite, or `on_audio_finalized`. |
| `voice_ended_cbs` (`audio_play`) | One-shot `on_ended` | Tracked by `(state, voice_id)` in `active_voice_cbs`; eagerly cancelled and freed on failed start, `stop`, `stop_all`, or `on_audio_finalized` (scoped to `state` only). |

---

## Feature Parity with `js` Backend

`web/host.js` mirrors `web/ffi.mbt`, `web/input_ffi.mbt`, `web/font_ffi.mbt`, and `web/audio_ffi.mbt`:
- **WebGL2**: `stencil: true`, `u_alpha_threshold` fragment discard, 4 blend modes (`Normal`, `Additive`, `Multiply`, `Opaque`), `Linear`/`Nearest` samplers, cached pipeline state, geometric VBO/IBO growth, and full `webglcontextlost`/`webglcontextrestored` pipeline rebuild + texture re-upload.
- **DOM input**: primary-button pointer down/move/up/cancel + unpressed hover, `touchAction = "none"`, passive-false wheel, physical key codes (`KeyboardEvent.code`), text-input focus guard, key-up pass-through, and window blur reset.
- **System font**: 2D canvas glyph measurement with 1-px bleed margin, 3-px shelf padding, `ltr` direction guard, `MAX_TEXTURE_SIZE` downscale retry, and context-loss preservation.
- **WebAudio**: lazy `AudioContext`, multi-event capture-phase unlock (`pointerdown`, `pointerup`, `touchstart`, `touchend`, `mousedown`, `click`, `keydown`), async `suspend`/`resume` reconciliation (`syncPause`), guarded `createBuffer` & dual callback/Promise `decodeAudioData`, stereo panning, master/per-voice gain, and pause/resume.
- **Streaming compilation fallback**: `runWasm` normalizes `Content-Type` (`split(";")[0].trim().toLowerCase() === "application/wasm"`), clones the response before calling `WebAssembly.compileStreaming`, falls back cleanly to `fallbackRes.arrayBuffer()` + `WebAssembly.compile` if streaming compilation rejects (e.g. `application/wasm; charset=utf-8`), and calls `WebAssembly.instantiate(mod, host.imports)` exactly once so a Wasm start-section trap is never retried against the same host.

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
