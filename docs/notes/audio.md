# Audio Workstream Design Notes (`ws/audio`)

## Overview

Audio is split along the same target-independent / backend boundary as rendering:

- **`audio/`** (pure, all targets: `js`, `native`, `wasm-gc`): generational handle types (`Sound`, `Voice`), `Pcm` buffers, a RIFF/WAVE parser & encoder, and a deterministic procedural synthesizer.
- **`web/audio.mbt` + `web/audio_ffi.mbt`** (`js` only): WebAudio backend with lazy `AudioContext` creation and first-gesture unlock.
- **`native/audio.m` + `native/audio.mbt`** (`native` / macOS only): CoreAudio `AudioQueue` C-side stereo float mixer + `ExtAudioFile` decoder, using only system `-framework AudioToolbox` + `-framework CoreFoundation` (no vendored dependencies).
- **`app/audio_js.mbt` + `app/audio_native.mbt`**: unified platform API (`@app.Audio`, `@app.Sound`, `@app.Voice`, `@app.open_audio()`), mirroring `@app.Gpu` / `@app.open()`.
- **`examples/common/sfx.mbt`**: procedural sound effect presets used in `star_catcher`, `gem_swap`, and `fireworks`, each with an `M` mute toggle.

---

## Pure `audio/` Package

### Handles & Metadata
- `SoundInfo { rate, channels, frames }` + `SoundInfo::duration()`
- `Sound = @arena.Handle[SoundInfo]`
- `VoiceInfo { sound, volume, pitch, pan, looping }`
- `Voice = @arena.Handle[VoiceInfo]`
- `Pcm { samples : FixedArray[Float], rate : Int32, channels : Int32 }` with `frames()`, `duration()`, `info()`, `peak()`, `rms()`, `normalized()`, `to_mono()`.
- Helpers: `pan_gains(pan)`, `clamp_volume(v)`, `clamp_pitch(p)`, `midi_to_freq(note)`.

> **Note on `looping~` vs `loop~`**: `loop` is a reserved keyword in MoonBit (`loop ...`), so the `play` parameter is named `looping~ : Bool = false` (matching `DESIGN.md §7`).

### WAV Parser & Encoder (`audio/wav.mbt`)
- `parse_wav(Bytes) -> Pcm raise AudioError`:
  - Validates `RIFF`/`WAVE` headers and chunk bounds; skips arbitrary metadata chunks (`JUNK`, `LIST`, `fact`, etc.) honoring 2-byte RIFF word alignment.
  - Decodes PCM (`fmt=1`: 8-bit unsigned, 16-bit/24-bit/32-bit signed little-endian), IEEE float (`fmt=3`: 32-bit and 64-bit), and `WAVE_FORMAT_EXTENSIBLE` (`fmt=0xFFFE` with PCM or IEEE float GUIDs).
  - Returns checked `AudioError` (`InvalidWav`, `UnsupportedFormat`, `InvalidParams`) on malformed or unsupported inputs.
- `encode_wav_pcm16(Pcm)` and `encode_wav_f32(Pcm)` for export and round-trip testing.

### Procedural Synth (`audio/synth.mbt`)
- `Waveform`: `Sine | Square | Triangle | Saw | Noise` (deterministic xorshift64* PRNG with configurable `seed`).
- `PitchCurve`: `Linear | Exp` (`freq` → optional `end_freq`).
- `Adsr { attack, decay, sustain, release }`: when `attack + release > duration`, both scale proportionally so short percussive notes still reach peak and fade out without clicks.
- Optional one-pole `lowpass` and `highpass` filters on `Tone` for shaping noise bursts/whooshes.
- `synth_tone(Tone, rate~) -> FixedArray[Float]`, `mix(Array[(Double, FixedArray[Float], Double)], rate~)`, and `synth(Array[(Double, Tone)], rate~) -> Pcm` for layered SFX recipes.

---

## Backends

### Web (`web/audio.mbt`, `web/audio_ffi.mbt`)
- `WebAudio::new()` does **not** instantiate `AudioContext` immediately.
- Capture-phase listeners on `window` (`pointerdown`, `pointerup`, `touchstart`, `touchend`, `mousedown`, `click`, `keydown`) lazily create the `AudioContext` + master `GainNode`, resume it (unless user-paused), decode any pre-fetched `load_sound` buffers, and detach once `ctx.state === "running"`. Including `pointerup`/`touchend`/`click` ensures touch devices (iOS Safari, mobile Chrome) unlock cleanly even when canvas `pointerdown` calls `preventDefault()`.
- `create_sound` stores raw `Float32Array` PCM until `AudioContext` exists, then converts to `AudioBuffer` once on first play (wrapped in `try/catch` so invalid sample rates or channel counts return an inert handle rather than throwing into the frame loop).
- `play(...)` before unlock or while paused is **dropped** immediately (returns inert handle `Handle::from_raw(-1)`) rather than queuing sounds to blast later.
- Voice graph: `AudioBufferSourceNode` → per-voice `GainNode` → `StereoPannerNode` (when available) → master `GainNode` → `destination`. `onended` frees the voice slot from the MoonBit arena.
- `pause_all()` / `resume_all()` suspend/resume the `AudioContext` without losing unlock state.

### Native macOS (`native/audio.m`, `native/audio.mbt`)
- `NativeAudio::new()` returns a shared process-wide singleton matching the single C-side CoreAudio mixer so multiple calls to `@app.open_audio()` / `NativeAudio::new()` share one sound/voice arena and never collide on slots or reset master volume / pause state.
- Fixed 44100 Hz stereo float32 `AudioQueue` output (3 buffers × 512 frames ≈ 11.6 ms per buffer), opened lazily on first `play()` (so headless sound creation/loading never touches audio hardware; hardware open failures degrade silently).
- Thread-safe C-side mixer guarded by `pthread_mutex_t`:
  - Reference-counted `sound_buf_t` buffers with a deferred free list drained on the main thread: calling `destroy_sound` while a voice plays safely defers `free()` without ever calling `free()` on the CoreAudio realtime callback thread.
  - Linear-interpolating resampler with pitch shift (`step = src_rate / 44100 * pitch`), defensive `isfinite`/range clamping in C, seamless loop wraparound, equal-power stereo panning matching WebAudio's `StereoPannerNode`, master volume, and hard clamp to `[-1, 1]`.
  - No MoonBit callbacks from the realtime CoreAudio thread; finished voice handles are reaped on the main thread when `play()` runs.
  - `pause_all()` / `resume_all()` zero-fill output while freezing voice cursors instantaneously without clicks.
- `load_sound(url, ...)`: resolves relative paths against CWD first and then `CFBundleCopyResourcesDirectoryURL` (matching `native/stub.m`), then decodes WAV/MP3/M4A/AAC/AIFF/CAF/FLAC via `ExtAudioFile` into float32 PCM.
- Every executable demo links `-framework AudioToolbox` in its `moon.pkg` `"cc-link-flags"`.

---

## Integration with `asset/` (Future)

Once the `asset/` package lands, scoped sound loading can wrap `audio.load_sound(path, on_ready~, on_error~)` and `audio.destroy_sound(handle)` identically to `gpu.load_texture` / `gpu.destroy_texture`.

---

## Known Limitations / Future Work

- **Non-macOS desktop**: `native/audio.m` is `#if defined(__APPLE__)` (matching `native/stub.m`); Linux/Windows will need a C audio backend (e.g., `sokol_audio` or platform native + WAV/dr_mp3/stb_vorbis decoding).
- **`SoundInfo` / `load_sound` cross-backend differences**:
  - On Web, `decodeAudioData` resamples loaded files to the `AudioContext`'s sample rate (so `SoundInfo.rate`/`frames` reflect the context rate), and `load_sound` called before the first user gesture fires `on_ready` after unlock.
  - On Native, `ExtAudioFile` preserves the file's original sample rate (resampled during mixing) and decodes synchronously so `on_ready` runs before `load_sound` returns.
- **Interactive audio verification**: automated `moon test` verifies pure WAV/synth logic across `js`/`native`/`wasm-gc` and `WebAudio` lifecycle in Node; audible playback in browser/macOS speakers requires manual interactive verification.
