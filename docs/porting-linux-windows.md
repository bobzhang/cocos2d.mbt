# Porting `cocos2d.mbt` Native Backend to Linux and Windows

All 14 core packages (`math`, `arena`, `action`, `render`, `scene`, `input`, `director`, `text`, `atlas`, `particles`, `tilemap`, `audio`, `asset`, `ui`) and all 9 demos are completely platform-independent MoonBit. The MoonBit layer inside `native/` (`ffi.mbt`, `gpu.mbt`, `audio.mbt`, `app.mbt`, `keys.mbt`) and the vendored `native/sokol/*.h` headers (commit `554816957a`) are also platform-independent — `sokol_app` already maps X11 and Win32 keycodes to the same GLFW-compatible values in `native/keys.mbt`.

Only the C/Objective-C stubs, shader source, OS link flags, and packaging scripts are currently macOS-specific.

---

## 1. Exact Inventory of macOS-Specific Code

| File | Scope | macOS-Specific Dependency | Portable Parts Already Reusable |
|---|---|---|---|
| `native/stub.m` | 1,003 lines (`#if defined(__APPLE__)`) | Objective-C `.m` extension (required by `sokol_app.h` on Apple; `moon` appends `cc-flags` *after* the source path, so `-x objective-c` cannot be used on a `.c` file); `#define SOKOL_METAL`; inline MSL `shader_src` + `msl_buffer_n`/`msl_texture_n`/`msl_sampler_n`; `CFBundleCopyResourcesDirectoryURL` in `resolve_path`; ImageIO + CoreGraphics in `cc_load_image`; CoreText + CoreGraphics in `cc_system_font` / `font_from_family`. | Sokol GPU state & pools (`MAX_TEXTURES = 4096`, `pipeline_pool_size = 256`), `make_pipeline` / `get_pipeline` (4 premultiplied blend modes incl. D3D11-safe `SG_BLENDFACTOR_DST_ALPHA`, 32-level stencil write/erase/test pipelines), transient vertex/u32 index buffer staging (`ensure_buffer`, `cc_begin`, `cc_draw`, `cc_scissor`, `cc_stencil`, `cc_end`), `cc_texture`/`cc_delete_texture` premultiplication, `sokol_app` event forwarding & MoonBit `FuncRef` closure trampolines, `cc_read_file`. |
| `native/audio.m` | 635 lines (`#if defined(__APPLE__)`) | `<AudioToolbox/AudioToolbox.h>` + `<CoreFoundation/CoreFoundation.h>`; `AudioQueue` output (`AudioQueueNewOutput`, 3×512 float32 stereo buffers, `audio_queue_cb`, `atexit(audio_shutdown)`); `CFBundleCopyResourcesDirectoryURL` in `audio_resolve_path`; `ExtAudioFile` decoder in `cc_audio_load_file`. | `sound_buf_t` refcounting + main-thread deferred free list, `voice_t` table (`AUDIO_MAX_SOUNDS = 4096`, `AUDIO_MAX_VOICES = 256`), `mix_frames_locked` (44.1 kHz stereo float32 mixer, linear pitch resampling, equal-power panning matching WebAudio, loop wraparound, master volume, pause/resume, `[-1, 1]` clamp), all `cc_audio_*` MoonBit FFI exports. (`pthread_mutex_t` works as-is on Linux; wrap for Win32.) |
| `native/moon.pkg` | Lines 16–25 | `"native-stub": [ "stub.m", "audio.m" ]` unconditionally lists `.m` files. | Target gating (`#cfg(target="native")`, `targets` map for `.mbt` files). |
| `examples/*/moon.pkg` (all 9 demos) | `options.link.native` | `"cc-link-flags": "-framework Cocoa -framework QuartzCore -framework Metal -framework MetalKit -framework CoreText -framework CoreGraphics -framework ImageIO -framework CoreFoundation -framework AudioToolbox"` (duplicated per demo because library link flags do not propagate to executables in `moon`). | `supported_targets = "js+native"`, `pkgtype(kind: "executable")`, imports. |
| `examples/make_macos_app.mbtx` | 100 lines | Builds macOS `_build/macos/<Title>.app` bundles (`Contents/MacOS`, `Contents/Resources`, `Info.plist`). | `titles` map and `is_resource` filter (reusable reference for Linux/Windows packagers). |

### FFI Contract That Must Remain Unchanged

No `.mbt` file in `native/` needs signature changes if the Linux/Windows C stubs export the exact 26 C symbols declared in `native/ffi.mbt` and `native/audio.mbt`:

- **Window & GPU (`native/ffi.mbt`)**: `cc_run`, `cc_ready`, `cc_width`, `cc_height`, `cc_framebuffer_width`, `cc_framebuffer_height`, `cc_quit`, `cc_texture`, `cc_delete_texture`, `cc_begin`, `cc_scissor`, `cc_stencil`, `cc_draw`, `cc_end`.
- **Files, Images, Fonts (`native/ffi.mbt`)**: `cc_read_file`, `cc_load_image`, `cc_system_font`.
- **Audio (`native/audio.mbt`)**: `cc_audio_create_sound`, `cc_audio_load_file`, `cc_audio_destroy_sound`, `cc_audio_play`, `cc_audio_voice_alive`, `cc_audio_stop`, `cc_audio_set_volume`, `cc_audio_stop_all`, `cc_audio_set_master_volume`, `cc_audio_set_paused`.

---

## 2. C Stub Splitting Architecture

Split the two monolithic `.m` files into portable core C files plus thin OS adapters so zero rendering, batching, or mixing logic is duplicated:

```
native/
  sokol/
    sokol_app.h, sokol_gfx.h, sokol_glue.h, sokol_log.h
    sokol_audio.h              # NEW (from floooh/sokol commit 554816957a)
  third_party/
    stb_image.h                # NEW (PNG/JPEG/BMP/TGA/GIF decode on Linux/Windows)
    stb_truetype.h             # NEW (TTF/OTF/TTC glyph rasterization on Linux/Windows)
    dr_wav.h, dr_mp3.h, dr_flac.h  # NEW (or miniaudio.h; see §5)
  shaders/
    sprite.glsl                # NEW (single source of truth for MSL / GLSL / HLSL)
    sprite.glsl.h              # NEW (generated by sokol-shdc, checked into git)
  cc_platform.h                # NEW (internal header declaring platform hooks + mutex)
  gfx_core.c                   # NEW (portable sokol_gfx + sokol_app glue from stub.m)
  audio_core.c                 # NEW (portable mixer + cc_audio_* exports from audio.m)
  platform_macos.m             # NEW (SOKOL_NO_ENTRY + SOKOL_IMPL/METAL + CFBundle + ImageIO + CoreText + ExtAudioFile)
  platform_linux.c             # NEW (SOKOL_NO_ENTRY + SOKOL_IMPL/GLCORE + /proc/self/exe + stb + Fontconfig)
  platform_windows.c           # NEW (SOKOL_NO_ENTRY + SOKOL_IMPL/D3D11 + GetModuleFileNameW + stb + DirectWrite/GDI)
```

> **Required macro order (`SOKOL_NO_ENTRY`)**: Every platform adapter that compiles the sokol implementation (`platform_macos.m`, `platform_linux.c`, `platform_windows.c`) **must** define `#define SOKOL_NO_ENTRY` *before* `#define SOKOL_IMPL` and `#include "sokol/sokol_app.h"` (matching `native/stub.m:11–15`). Without `SOKOL_NO_ENTRY`, `sokol_app.h` emits its own `main()`/`WinMain()` (conflicting with MoonBit's entry point) and turns `sapp_run()` into a no-op stub.

### Internal Platform Hooks (`native/cc_platform.h`)

`gfx_core.c` and `audio_core.c` compile cleanly as standard C11 on macOS, Linux, and Windows by calling four small OS hooks:

```c
// Resolve relative path: CWD first, then OS bundle / exe directory. Caller frees.
char *cc_platform_resolve_path(const char *path);

// Decode image file into straight-alpha RGBA8 MoonBit Bytes; sets wh[0], wh[1].
moonbit_bytes_t cc_platform_load_image(const char *resolved_path, int32_t *wh);

// Rasterize UTF-32 glyphs into a straight-alpha white RGBA8 atlas matching
// NativeGpu::system_font's exact metrics layout.
moonbit_bytes_t cc_platform_system_font(const uint8_t *families, int32_t flen,
                                        double px, int32_t bold,
                                        const int32_t *chars, int32_t count,
                                        double *metrics);

// Decode audio file into interleaved float32 PCM (1 or 2 ch). Caller frees *out_pcm.
int cc_platform_decode_audio(const char *resolved_path, float **out_pcm,
                             int32_t *out_frames, int32_t *out_channels,
                             int32_t *out_rate);
```

And a 15-line lock abstraction for `audio_core.c`:

```c
#if defined(_WIN32)
  #include <windows.h>
  typedef CRITICAL_SECTION cc_mutex_t;
  static inline void cc_mutex_init(cc_mutex_t *m)    { InitializeCriticalSection(m); }
  static inline void cc_mutex_lock(cc_mutex_t *m)    { EnterCriticalSection(m); }
  static inline void cc_mutex_unlock(cc_mutex_t *m)  { LeaveCriticalSection(m); }
#else
  #include <pthread.h>
  typedef pthread_mutex_t cc_mutex_t;
  static inline void cc_mutex_init(cc_mutex_t *m)    { pthread_mutex_init(m, NULL); }
  static inline void cc_mutex_lock(cc_mutex_t *m)    { pthread_mutex_lock(m); }
  static inline void cc_mutex_unlock(cc_mutex_t *m)  { pthread_mutex_unlock(m); }
#endif
```

*(Note: on Win32, `CRITICAL_SECTION` has no static initializer like `PTHREAD_MUTEX_INITIALIZER`; initialize lazily via `InitOnceExecuteOnce` on first `NativeAudio` entry.)*

---

## 3. Cross-Backend Shaders via `sokol-shdc`

Replace the hand-written MSL string in `native/stub.m` (lines 93–121) and manual `sg_shader_desc` in `make_pipelines()` (lines 225–248) with a single `sokol-shdc` source file (`native/shaders/sprite.glsl`):

```glsl
@vs vs
layout(binding=0) uniform vs_params {
    vec4 c0;
    vec4 c1;
    vec4 c2;
};

layout(location=0) in vec2 pos;
layout(location=1) in vec2 uv;
layout(location=2) in vec4 color;

out vec2 v_uv;
out vec4 v_color;

void main() {
    vec3 q = c0.xyz * pos.x + c1.xyz * pos.y + c2.xyz;
    gl_Position = vec4(q.xy, 0.0, 1.0);
    v_uv = uv;
    v_color = color;
}
@end

@fs fs
layout(binding=1) uniform fs_params {
    float alpha_threshold;
    float _pad0;
    float _pad1;
    float _pad2;
};

layout(binding=0) uniform texture2D tex;
layout(binding=0) uniform sampler smp;

in vec2 v_uv;
in vec4 v_color;

out vec4 frag_color;

void main() {
    vec4 c = texture(sampler2D(tex, smp), v_uv) * v_color;
    if (alpha_threshold > 0.0 && c.a < alpha_threshold) {
        discard;
    }
    frag_color = c;
}
@end

@program sprite vs fs
```

### Generating the Header

Run `sokol-shdc` (from `floooh/sokol-tools-bin`) and commit the generated header:

```sh
sokol-shdc \
  --input native/shaders/sprite.glsl \
  --output native/shaders/sprite.glsl.h \
  --slang glsl410:hlsl5:metal_macos \
  --format sokol
```

- `glsl410` covers OpenGL 4.1+ on Linux (Mesa, NVIDIA, AMD, Intel) while staying compatible with `SOKOL_GLCORE`.
- `hlsl5` targets D3D11 (`SOKOL_D3D11`) on Windows.
- `metal_macos` keeps macOS Metal (`SOKOL_METAL`) in lockstep from the same source.

### Wiring into `gfx_core.c`

1. In `make_pipelines()`:
   ```c
   gfx.shader = sg_make_shader(sprite_shader_desc(sg_query_backend()));
   ```
2. In `make_pipeline(...)`: bind attributes via `ATTR_sprite_pos`, `ATTR_sprite_uv`, `ATTR_sprite_color` (keeping the exact 20-byte stride: `FLOAT2` @ 0, `FLOAT2` @ 8, `UBYTE4N` @ 16).
3. In `cc_draw(...)`:
   - `sg_apply_uniforms(UB_vs_params, &(sg_range){gfx.view, sizeof(gfx.view)});` (48 bytes: three `float4` columns).
   - `sg_apply_uniforms(UB_fs_params, &(sg_range){gfx.fs_params, sizeof(gfx.fs_params)});` (16 bytes: `alpha_threshold` + 3 float pads — satisfies HLSL/GLSL std140 16-byte cbuffer alignment).
   - Bind `bind.views[VIEW_tex]` and `bind.samplers[SMP_smp]`.
4. **Blend & stencil pipelines require zero changes**:
   - All 4 premultiplied blend modes already avoid D3D11-invalid alpha factors (`Multiply` uses `SG_BLENDFACTOR_DST_COLOR` for RGB and `SG_BLENDFACTOR_DST_ALPHA` for alpha).
   - Stencil pipelines (`stencil_write[32]`, `stencil_erase[33]`, `stencil_test[33][4]`) and `SAPP_PIXELFORMAT_DEPTH_STENCIL` / `SG_PIXELFORMAT_DEPTH_STENCIL` work identically on `SOKOL_GLCORE`, `SOKOL_D3D11`, and `SOKOL_METAL`.
   - `sg_apply_scissor_rect(x, y, w, h, false)` already uses bottom-left origin (`origin_top_left = false`), matching `@render.scissor_pixels`; sokol automatically flips for Metal/D3D11 and passes through for OpenGL.
   - Verify UV `v = 0` top-of-image convention: `sokol_gfx` uploads texture row 0 as `v = 0` across Metal, D3D11, and GLCore when sampling standard 2D textures; confirm `examples/web_demo` (`moon.png`) and `examples/tile_world` (`tiles.png`) are right-side-up on both GLCore and D3D11.

---

## 4. Images and System Fonts (`stb_image` + `stb_truetype`)

### 4.1 Image Decoding (`cc_platform_load_image`)

Vendor `stb_image.h` (`#define STB_IMAGE_IMPLEMENTATION`, `#define STBI_ONLY_PNG`, `#define STBI_ONLY_JPEG`, `#define STBI_ONLY_BMP`, `#define STBI_ONLY_TGA` to keep binary size small):

1. Open file (on Windows, convert UTF-8 `resolved_path` via `MultiByteToWideChar` and read with `_wfopen` + `stbi_load_from_memory` so non-ASCII paths work).
2. Decode with `stbi_load(..., &w, &h, &comp, 4)` (forces 4-channel straight-alpha RGBA8).
3. Reject `w <= 0 || h <= 0 || w > MAX_TEXTURE_SIDE || h > MAX_TEXTURE_SIDE`.
4. Copy `w * h * 4` bytes into `moonbit_make_bytes(w * h * 4, 0)`, free with `stbi_image_free`, write `wh[0] = w; wh[1] = h;`.
5. No unpremultiply pass is needed (unlike CoreGraphics, `stb_image` outputs straight alpha directly; `make_texture` premultiplies at GPU upload time).

### 4.2 System Fonts (`cc_platform_system_font`)

`NativeGpu::system_font` expects the exact same atlas and metrics buffer layout currently produced by CoreText (`native/stub.m:845–1000`):

- Inputs: NUL-separated `families` byte slice, `px` (pixel height, already scaled by `oversample = 3.0`), `bold` (`0` or `1`), UTF-32 `chars[count]`.
- Layout constants: `bleed = 1`, `pad = 3`, `max_w = 2048`, `MAX_TEXTURE_SIDE = 4096`.
- Output pixels: straight-alpha white RGBA8 `(255, 255, 255, alpha)` of size `page_w * page_h * 4` (or empty `Bytes` with `metrics[2] = metrics[3] = 0` when `page_h > MAX_TEXTURE_SIDE`, causing `NativeGpu::system_font` to retry at smaller oversample).
- Output `metrics` (`4 + 8 * count` doubles):
  - `[0] = line_height` (`ceil(ascent) + ceil(descent)`)
  - `[1] = base` (`ceil(ascent)`)
  - `[2] = page_w`, `[3] = page_h`
  - Per glyph `i` at `metrics + 4 + i * 8`: `[code, gx, gy, gw, gh, x_offset, y_offset, advance]`, where `x_offset = x0 - bleed` and `y_offset = base + y0 - bleed` (in `stb_truetype` y-down bitmap box coordinates `x0, y0, x1, y1` where `y0` is negative above baseline).

#### Font Discovery per OS

- **Linux (`platform_linux.c`)**:
  - **Primary**: Link `libfontconfig` (`-lfontconfig`). Map CSS generics (`"system-ui"` / `"ui-rounded"` / `"sans-serif"` → `"sans-serif"`, `"serif"` → `"serif"`, `"monospace"` → `"monospace"`), set `FC_WEIGHT` (`FC_WEIGHT_BOLD` when `bold`), call `FcFontMatch` for the primary font and `FcFontSort` for fallback fonts (needed so symbols like `→`, `←`, `★`, `♥` in the demos resolve cleanly). Cache loaded `stbtt_fontinfo` + file bytes per font path for the duration of the call.
  - **Zero-dependency fallback** (if building without Fontconfig): probe standard paths (`/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf`, `/usr/share/fonts/TTF/DejaVuSans.ttf`, `/usr/share/fonts/liberation/LiberationSans-Regular.ttf`, `/usr/share/fonts/noto/NotoSans-Regular.ttf`, and Bold/Mono variants).
- **Windows (`platform_windows.c`)**:
  - **Primary (GDI `GetFontData`, zero extra SDKs)**: Map CSS generics (`"system-ui"` / `"sans-serif"` → `"Segoe UI"`, `"serif"` → `"Times New Roman"`, `"monospace"` → `"Consolas"`). Create a `HFONT` with `CreateFontW` (`FW_BOLD` if `bold`), select into a memory DC, call `GetFontData(hdc, 0, 0, ...)` (or `0x66637474` `'ttcf'` for TTC collections, using `stbtt_GetFontOffsetForIndex`) to read raw TrueType bytes straight into `stbtt_InitFont`. For missing glyphs (e.g., `★`, `♥`, `→`), fall back to `"Segoe UI Symbol"` and `"Arial Unicode MS"` / `"Malgun Gothic"`.
  - **Alternative**: DirectWrite (`IDWriteFactory` + `IDWriteFontFallback`) for full OS glyph fallback matching Edge/Chrome.

#### Rasterization with `stb_truetype.h`

```c
float base_scale = stbtt_ScaleForPixelHeight(&primary_font, (float)px);
int ascent_i, descent_i, line_gap_i;
stbtt_GetFontVMetrics(&primary_font, &ascent_i, &descent_i, &line_gap_i);
double ascent  = ceil(ascent_i * base_scale);
double descent = ceil(-descent_i * base_scale);
double line_height = ascent + descent;

// Per codepoint c (resolving fallback font `f` if stbtt_FindGlyphIndex == 0):
// Compute (or cache) the scale from the resolved font `f`, not `primary_font`,
// because fallback fonts often have different design metrics / unitsPerEm.
float gscale = stbtt_ScaleForPixelHeight(f, (float)px);
int adv_i, lsb_i, x0, y0, x1, y1;
stbtt_GetGlyphHMetrics(f, glyph, &adv_i, &lsb_i);
stbtt_GetGlyphBitmapBox(f, glyph, gscale, gscale, &x0, &y0, &x1, &y1);
double advance = adv_i * gscale;
int bw = x1 - x0, bh = y1 - y0;
int gw = bw > 0 ? bw + 2 * bleed : 0;
int gh = bh > 0 ? bh + 2 * bleed : 0;
// Shelf-pack (gw, gh) with pad = 3, max_w = 2048; render into 1-byte buffer via
// stbtt_MakeGlyphBitmap(f, alpha_buf + (gy + bleed) * page_w + (gx + bleed), bw, bh, page_w, gscale, gscale, glyph);
// Expand each alpha byte a into RGBA (255, 255, 255, a) when a > 0, else (0, 0, 0, 0).
```

---

## 5. Audio Backend (Linux & Windows)

`native/audio.m`'s software mixer (`mix_frames_locked`) is already pure C. Only two pieces are macOS-specific: **device output** and **file decoding**.

### Option A (Recommended): `sokol_audio.h` + `dr_libs`

- **Device output**: Vendor `native/sokol/sokol_audio.h` from the same `floooh/sokol` commit (`554816957a`). It provides:
  - **Linux**: ALSA (`-lasound`)
  - **Windows**: WASAPI (`-lole32`)
  - **macOS**: CoreAudio AudioQueue (`-framework AudioToolbox`) — can even unify macOS onto the exact same output path.
- Wire `ensure_queue_locked()` to:
  ```c
  saudio_setup(&(saudio_desc){
      .sample_rate = AUDIO_OUT_RATE,       // 44100
      .num_channels = AUDIO_OUT_CHANNELS,  // 2
      .buffer_frames = AUDIO_BUF_FRAMES,   // 512
      .stream_cb = sokol_audio_cb,
      .logger.func = slog_func,
  });
  ```
  where `sokol_audio_cb(float *buffer, int num_frames, int num_channels)` locks `aud.mu`, calls `mix_frames_locked(buffer, num_frames)`, and unlocks. (Note: `saudio_sample_rate()` may differ from 44100 on some WASAPI/ALSA hardware; query `saudio_sample_rate()` once after `saudio_setup` and compute `vc->step = ((double)b->rate / (double)aud.out_rate) * pitch` dynamically!)
- **File decoding (`cc_platform_decode_audio`)**:
  - **WAV**: vendor `dr_wav.h` (or call pure MoonBit `@audio.parse_wav` from `NativeAudio::load_sound` before hitting C!).
  - **MP3 / FLAC / OGG**: vendor single-header `dr_mp3.h`, `dr_flac.h`, and optionally `stb_vorbis.c` (public domain / MIT-0), dispatching by magic bytes (`RIFF`, `fLaC`, `OggS`, `ID3`/MP3 frame sync) rather than filename extension. Enforce `AUDIO_MAX_DECODE_SAMPLES = 32 * 1024 * 1024` matching `native/audio.m`.

### Option B: `miniaudio.h`

- A single public-domain header (`miniaudio.h`) gives **WASAPI + DirectSound + WinMM** on Windows, **PulseAudio + PipeWire (via Pulse) + ALSA + JACK** on Linux (avoiding raw ALSA exclusive-device issues on PulseAudio/PipeWire desktops), **CoreAudio** on macOS, AND built-in **WAV / MP3 / FLAC** decoders + resampling.
- Trade-off: larger single header (~100k lines, slower C compile time than `sokol_audio.h`, though compiled once per clean build) vs much better out-of-the-box Linux desktop compatibility (PulseAudio/PipeWire via `dlopen` with zero hard `-lasound` dependency).

---

## 6. Per-Platform Details & Link Flags

### 6.1 Linux (`SOKOL_GLCORE`, X11 / XWayland)

- **Windowing / Graphics**: `sokol_app.h` uses X11 + GLX (`#define SOKOL_GLCORE`). On Wayland desktops (GNOME/KDE), XWayland handles X11 windows transparently.
- **Resource path fallback (`cc_platform_resolve_path`)**:
  1. If `path[0] == '/'` or `stat(path, &st) == 0 && S_ISREG(st.st_mode)`, return `strdup(path)`.
  2. Otherwise read `/proc/self/exe` via `readlink`, strip the executable basename, and join `<exe_dir>/<path>` (and `<exe_dir>/resources/<path>`).
- **System dev packages**:
  - Debian/Ubuntu: `sudo apt install libx11-dev libxi-dev libxcursor-dev libgl1-mesa-dev libasound2-dev libfontconfig1-dev`
  - Fedora: `sudo dnf install libX11-devel libXi-devel libXcursor-devel mesa-libGL-devel alsa-lib-devel fontconfig-devel`
  - Arch: `sudo pacman -S libx11 libxi libxcursor mesa alsa-lib fontconfig`
- **Link flags (`cc-link-flags`)**:
  ```
  -lX11 -lXi -lXcursor -lGL -lasound -lfontconfig -ldl -lpthread -lm
  ```
  *(Omit `-lasound` if using `miniaudio.h` with runtime `dlopen`; omit `-lfontconfig` if using fixed font paths.)*
- **Distribution**: Package binary + data files (the `is_resource` filter from `examples/make_macos_app.mbtx`) into a folder, tarball, or AppImage.

### 6.2 Windows (`SOKOL_D3D11`, Win32)

- **Windowing / Graphics**: `sokol_app.h` + `sokol_gfx.h` with `#define SOKOL_D3D11` (ships with every Windows 7+ system, no OpenGL driver quirks).
- **Portability pitfalls to handle**:
  - **Unicode paths**: `cc_read_file`, `cc_load_image`, and `cc_audio_load_file` receive UTF-8 `moonbit_bytes_t`. Convert with `MultiByteToWideChar(CP_UTF8, ...)` and use `_wfopen` / `_wstat` instead of `fopen` / `stat`.
  - **Resource path fallback**: Call `GetModuleFileNameW(NULL, buf, MAX_PATH)`, strip the filename, and resolve `<exe_dir>\<path>`.
  - **Math constants**: Define `#ifndef M_PI` (`#define M_PI 3.14159265358979323846`) before `<math.h>` (MSVC omits `M_PI` unless `_USE_MATH_DEFINES` is set).
  - **Console window**: For release builds, pass `-mwindows` (MinGW/Clang) or `/SUBSYSTEM:WINDOWS /ENTRY:mainCRTStartup` (MSVC) so double-clicking a demo does not pop up an empty console window (keep console subsystem in debug builds so `@app.log` prints to stdout).
- **Link flags (`cc-link-flags`)**:
  - MinGW / `clang` (GNU driver):
    ```
    -lkernel32 -luser32 -lshell32 -ldxgi -ld3d11 -lole32 -lgdi32 -lwinmm
    ```
  - MSVC / `clang-cl`:
    ```
    kernel32.lib user32.lib shell32.lib dxgi.lib d3d11.lib ole32.lib gdi32.lib winmm.lib
    ```
    *(Note: `sokol_app.h`, `sokol_gfx.h`, and `sokol_audio.h` also emit `#pragma comment(lib, ...)` automatically under MSVC unless `SOKOL_NO_DEPRECATED` / manual linking is configured.)*
- **Distribution**: Zip folder containing `<demo>.exe` alongside its runtime data files (`moon.png`, `tiles.png`, `world.tmj`).

### 6.3 MoonBit `moon.pkg` Configuration Strategy

Two MoonBit build constraints shape how `native/moon.pkg` and `examples/*/moon.pkg` are structured:

1. **`.m` vs `.c` stubs in `native/moon.pkg`**:
   - On macOS, `sokol_app.h` *must* be compiled as Objective-C (`.m`), and `moon` appends `cc-flags` after the source path.
   - On Linux/Windows, GCC/MSVC treat `.m` files as Objective-C (failing if `gobjc` is absent) or unknown extensions.
   - **Recommended handling**:
     - Keep all portable code in `.c` files (`gfx_core.c`, `audio_core.c`, `platform_linux.c`, `platform_windows.c`) guarded by `#if defined(__linux__)` / `#if defined(_WIN32)`.
     - Once MoonBit exposes OS-conditional `native-stub` / `cc-link-flags` in `moon.pkg` (e.g., per-OS sections or `#cfg(os=...)`), gate `platform_macos.m` and per-OS `cc-link-flags` directly in `moon.pkg`.
     - Until OS-level `moon.pkg` predicates are available in `moon`, keep `native/moon.pkg` and `examples/*/moon.pkg` parameterized via a tiny generator script (analogous to `examples/make_macos_app.mbtx`) or OS-specific `cc-link-flags` overrides passed at build time — and guard every `.c` stub cleanly with `#if defined(__APPLE__)` / `#if defined(__linux__)` / `#if defined(_WIN32)` so inactive stubs compile to empty translation units.
2. **Executable link-flag propagation**:
   - Currently `moon` does not propagate library `cc-link-flags` from `native/moon.pkg` to executable packages, which is why all 9 `examples/*/moon.pkg` repeat the link flags. Any update to native link flags must touch all 9 `examples/*/moon.pkg` files (or share them once `moon` adds transitive native link flags).

---

## 7. Exact Files to Add / Modify

| Action | File | Purpose |
|---|---|---|
| **Add** | `native/sokol/sokol_audio.h` | Cross-platform audio output (ALSA / WASAPI / CoreAudio), commit `554816957a`. |
| **Add** | `native/third_party/stb_image.h` | PNG/JPEG decoding on Linux & Windows. |
| **Add** | `native/third_party/stb_truetype.h` | System font glyph rasterization on Linux & Windows. |
| **Add** | `native/third_party/dr_wav.h`, `dr_mp3.h`, `dr_flac.h` (or `miniaudio.h`) | Audio file decoding on Linux & Windows. |
| **Add** | `native/shaders/sprite.glsl` & `sprite.glsl.h` | Single shader source + `sokol-shdc` generated GLSL 4.10 / HLSL 5 / MSL header. |
| **Add** | `native/cc_platform.h` | Internal platform hook declarations + portable `cc_mutex_t`. |
| **Add** | `native/gfx_core.c` | Portable sokol graphics + input + MoonBit FFI core (extracted from `stub.m`). |
| **Add** | `native/audio_core.c` | Portable stereo float32 mixer + `cc_audio_*` exports (extracted from `audio.m`). |
| **Replace** | `native/stub.m`, `native/audio.m` → `native/platform_macos.m` | Thin macOS Objective-C adapter (`SOKOL_NO_ENTRY`, `SOKOL_IMPL`/`METAL`, `CFBundle`, ImageIO, CoreText, `ExtAudioFile`). |
| **Add** | `native/platform_linux.c` | `SOKOL_NO_ENTRY`, `SOKOL_IMPL`/`GLCORE`, `/proc/self/exe`, `stb_image`, `stb_truetype` + Fontconfig, audio decode. |
| **Add** | `native/platform_windows.c` | `SOKOL_NO_ENTRY`, `SOKOL_IMPL`/`D3D11`, `GetModuleFileNameW` + UTF-8 `_wfopen`, `stb_image`, `stb_truetype` + GDI/DirectWrite, audio decode. |
| **Modify** | `native/moon.pkg` | Register split stubs per OS. |
| **Modify** | `examples/{fireworks,gem_swap,particle_lab,reef,scenes,star_catcher,tile_world,web_demo,widgets}/moon.pkg` | Per-OS `cc-link-flags` (macOS frameworks / Linux X11+GL+ALSA+Fontconfig / Windows Win32+D3D11). |
| **Add** | `examples/package_desktop.mbtx` (or extend `make_macos_app.mbtx`) | Produce runnable bundles for Linux (dir/AppImage) and Windows (dir/zip) alongside macOS `.app`. |

---

## 8. Verification Checklist

Run the following checklist on each newly ported OS (Linux X11, Linux Wayland/XWayland, Windows 10/11):

- [ ] **Headless unit tests**: `moon test --target native` passes all 219 tests with zero warnings and without requiring a display or audio device (CI-safe).
- [ ] **Full native build**: `moon build --target native --release` builds all 9 demo executables cleanly.
- [ ] **Window, HiDPI & resize**:
  - Window opens at the requested logical `width × height` points on both 1× and 2×/1.5× DPI monitors.
  - Resizing updates `cc_width()`/`cc_height()` and framebuffer size smoothly.
  - In `examples/scenes`, cycling all 5 `ResolutionPolicy` modes (`ShowAll`, `NoBorder`, `FixedWidth`, `FixedHeight`, `ExactFit`) renders and hit-tests accurately.
- [ ] **Shader, UVs, blends & clipping**:
  - `examples/web_demo`: `moon.png` renders right-side-up (no Y-flip) with crisp transparency; additive glow, nearest-filtered pixel art, and scissor clipping match the browser build; zero-area clips draw nothing (no 1×1 leak).
  - `Multiply` blend mode renders identically on `SOKOL_GLCORE` and `SOKOL_D3D11` (verify no D3D11 debug-layer validation errors).
- [ ] **Stencil masks (`examples/widgets`)**:
  - Normal circular/avatar mask, `alpha_threshold` mask, `inverted` spotlight mask, and nested masks render cleanly and clip pointer hit-testing accurately.
  - `NineSlice` panels, `Button` press/disable states, `ProgressBar` linear + radial modes, `Animate`, and `Parallax` match macOS/Web.
- [ ] **Assets & tilemaps (`examples/tile_world`)**:
  - `world.tmj` + `tiles.png` load both from `examples/tile_world/` CWD and when launched from an unrelated CWD (verifying exe-dir resource fallback).
  - Animated water tiles animate smoothly; viewport culling produces no missing edge tiles.
- [ ] **System fonts**:
  - Crisp text in all 9 demos at 1× and HiDPI scales; bold vs regular weights distinct.
  - Non-ASCII symbols (`→`, `←`, `★` in `scenes`, `♥` in `star_catcher`) resolve via fallback fonts without missing-glyph boxes.
  - Oversampling retry path (`page_h > MAX_TEXTURE_SIDE` → `page_w = page_h = 0`) degrades gracefully instead of crashing.
- [ ] **Audio (`star_catcher`, `gem_swap`, `fireworks`)**:
  - Audible SFX on interaction with no pops/clicks; `M` toggles mute cleanly.
  - Hardware output adapts when the OS audio device runs at 48 kHz instead of 44.1 kHz (pitch remains accurate).
  - Headless systems with no sound card degrade silently (`play` returns inert handle, no crash).
- [ ] **Input parity**:
  - Left mouse down/drag/up, hover (without triggering drag), scroll wheel direction & magnitude, arrow/WASD/space/punctuation keys, sub-frame key taps, and window focus-loss (`EV_BLUR` cancelling active drags and releasing held keys) match Web and macOS.
  - `examples/reef`: 240 fish run at 60 fps in 1 atlas draw call.
