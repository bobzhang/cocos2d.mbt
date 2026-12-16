// Raw WebAudio FFI glue. Everything here is private; see audio.mbt.

///|
priv type AudioState

///|
extern "js" fn js_audio_create() -> AudioState =
  #|() => {
  #|  const state = {
  #|    ctx: null,
  #|    master: null,
  #|    masterVol: 1.0,
  #|    unlocked: false,
  #|    paused: false,
  #|    suspending: false,
  #|    detachUnlock: null,
  #|    sounds: new Map(), // slot -> { pcm, buffer, pendingBytes, onReady, onError }
  #|    voices: new Map(), // id -> { src, gain, panner }
  #|  };
  #|  const decodePending = (slot, entry) => {
  #|    if (!state.ctx || !entry.pendingBytes) return;
  #|    const raw = entry.pendingBytes;
  #|    entry.pendingBytes = null;
  #|    let settled = false;
  #|    const ok = (buf) => {
  #|      if (settled) return;
  #|      settled = true;
  #|      if (state.sounds.get(slot) !== entry) return;
  #|      entry.buffer = buf;
  #|      if (entry.onReady) entry.onReady(buf.sampleRate | 0, buf.numberOfChannels | 0, buf.length | 0);
  #|      entry.onReady = null;
  #|      entry.onError = null;
  #|    };
  #|    const fail = (err) => {
  #|      if (settled) return;
  #|      settled = true;
  #|      if (state.sounds.get(slot) !== entry) return;
  #|      if (entry.onError) entry.onError(String(err || "decodeAudioData failed"));
  #|      entry.onReady = null;
  #|      entry.onError = null;
  #|    };
  #|    try {
  #|      const p = state.ctx.decodeAudioData(raw, ok, fail);
  #|      if (p && typeof p.then === "function") p.then(ok, fail);
  #|    } catch (err) {
  #|      fail(err);
  #|    }
  #|  };
  #|  state.decodePending = decodePending;
  #|  const syncPause = () => {
  #|    const ctx = state.ctx;
  #|    if (!ctx) return;
  #|    const wantSuspended = state.paused || !state.unlocked;
  #|    if (wantSuspended) {
  #|      if (ctx.state === "running" && !state.suspending) {
  #|        state.suspending = true;
  #|        try {
  #|          const p = ctx.suspend();
  #|          if (p && typeof p.then === "function") {
  #|            p.then(
  #|              () => {
  #|                state.suspending = false;
  #|                if (!state.paused && state.unlocked) syncPause();
  #|              },
  #|              () => { state.suspending = false; }
  #|            );
  #|          } else {
  #|            state.suspending = false;
  #|          }
  #|        } catch (_) {
  #|          state.suspending = false;
  #|        }
  #|      }
  #|    } else if (ctx.state !== "running") {
  #|      // Never gate resume() on an earlier pending resume(): without user
  #|      // activation (e.g. touchstart/pointerdown), browsers keep that promise
  #|      // pending until a later activating event (touchend/pointerup/click)
  #|      // calls resume() again.
  #|      try {
  #|        const p = ctx.resume();
  #|        if (p && typeof p.then === "function") {
  #|          p.then(
  #|            () => {
  #|              if (ctx.state === "running" && state.detachUnlock) state.detachUnlock();
  #|              if (state.paused) syncPause();
  #|            },
  #|            () => {}
  #|          );
  #|        }
  #|      } catch (_) {}
  #|    } else if (state.detachUnlock) {
  #|      state.detachUnlock();
  #|    }
  #|  };
  #|  state.syncPause = syncPause;
  #|  const ensureCtx = () => {
  #|    if (state.ctx) return state.ctx;
  #|    const Ctor = (typeof window !== "undefined") && (window.AudioContext || window.webkitAudioContext);
  #|    if (!Ctor) return null;
  #|    try {
  #|      const ctx = new Ctor();
  #|      ctx.onstatechange = () => {
  #|        if (ctx.state === "running" && state.detachUnlock) state.detachUnlock();
  #|      };
  #|      const master = ctx.createGain();
  #|      master.gain.value = state.masterVol;
  #|      master.connect(ctx.destination);
  #|      state.ctx = ctx;
  #|      state.master = master;
  #|      for (const [slot, entry] of state.sounds.entries()) {
  #|        if (entry.pendingBytes) decodePending(slot, entry);
  #|      }
  #|      return ctx;
  #|    } catch (_) {
  #|      return null;
  #|    }
  #|  };
  #|  state.ensureCtx = ensureCtx;
  #|  if (typeof window !== "undefined") {
  #|    const events = ["pointerdown", "pointerup", "touchstart", "touchend", "mousedown", "click", "keydown"];
  #|    const detach = () => {
  #|      for (const ev of events) window.removeEventListener(ev, unlock, true);
  #|      state.detachUnlock = null;
  #|    };
  #|    state.detachUnlock = detach;
  #|    const unlock = () => {
  #|      state.unlocked = true;
  #|      const ctx = ensureCtx();
  #|      if (!ctx) return;
  #|      syncPause();
  #|    };
  #|    for (const ev of events) window.addEventListener(ev, unlock, true);
  #|  }
  #|  return state;
  #|}

///|
extern "js" fn js_audio_create_sound(
  state : AudioState,
  slot : Int32,
  samples : FixedArray[Float],
  rate : Int32,
  channels : Int32,
) -> Unit =
  #|(state, slot, samples, rate, channels) => {
  #|  const pcm = {
  #|    samples: new Float32Array(samples),
  #|    rate: rate | 0,
  #|    channels: channels | 0,
  #|  };
  #|  state.sounds.set(slot, { pcm, buffer: null, pendingBytes: null, onReady: null, onError: null });
  #|}

///|
extern "js" fn js_audio_load_sound(
  state : AudioState,
  slot : Int32,
  url : String,
  on_ready : (Int32, Int32, Int32) -> Unit,
  on_error : (String) -> Unit,
) -> Unit =
  #|(state, slot, url, onReady, onError) => {
  #|  const entry = { pcm: null, buffer: null, pendingBytes: null, onReady, onError };
  #|  state.sounds.set(slot, entry);
  #|  fetch(url)
  #|    .then((res) => {
  #|      if (!res.ok) throw new Error(`HTTP ${res.status} loading ${url}`);
  #|      return res.arrayBuffer();
  #|    })
  #|    .then((arrBuf) => {
  #|      if (state.sounds.get(slot) !== entry) return;
  #|      entry.pendingBytes = arrBuf;
  #|      if (state.ctx) state.decodePending(slot, entry);
  #|    })
  #|    .catch((err) => {
  #|      if (state.sounds.get(slot) !== entry) return;
  #|      onError(String(err));
  #|      entry.onReady = null;
  #|      entry.onError = null;
  #|    });
  #|}

///|
extern "js" fn js_audio_destroy_sound(state : AudioState, slot : Int32) -> Unit =
  #|(state, slot) => {
  #|  state.sounds.delete(slot);
  #|}

///|
extern "js" fn js_audio_can_play(state : AudioState) -> Bool =
  #|(state) => {
  #|  if (!state.unlocked || state.paused || !state.ctx) return false;
  #|  return state.ctx.state === "running";
  #|}

///|
extern "js" fn js_audio_play(
  state : AudioState,
  sound_slot : Int32,
  voice_id : Int32,
  volume : Double,
  pitch : Double,
  pan : Double,
  looping : Bool,
  on_ended : (Int32) -> Unit,
) -> Bool =
  #|(state, soundSlot, voiceId, volume, pitch, pan, looping, onEnded) => {
  #|  if (!state.unlocked || state.paused || !state.ctx || state.ctx.state !== "running") {
  #|    return false;
  #|  }
  #|  const entry = state.sounds.get(soundSlot);
  #|  if (!entry) return false;
  #|  const ctx = state.ctx;
  #|  if (!entry.buffer) {
  #|    if (!entry.pcm) return false;
  #|    const { samples, rate, channels } = entry.pcm;
  #|    const frames = (samples.length / channels) | 0;
  #|    if (frames <= 0 || channels <= 0 || rate <= 0) return false;
  #|    let buf;
  #|    try {
  #|      buf = ctx.createBuffer(channels, frames, rate);
  #|    } catch (_) {
  #|      return false;
  #|    }
  #|    if (channels === 1) {
  #|      buf.copyToChannel(samples, 0);
  #|    } else {
  #|      for (let c = 0; c < channels; c++) {
  #|        const ch = buf.getChannelData(c);
  #|        for (let f = 0; f < frames; f++) ch[f] = samples[f * channels + c];
  #|      }
  #|    }
  #|    entry.buffer = buf;
  #|    entry.pcm = null;
  #|  }
  #|  const src = ctx.createBufferSource();
  #|  src.buffer = entry.buffer;
  #|  src.loop = !!looping;
  #|  src.playbackRate.value = pitch;
  #|  const gain = ctx.createGain();
  #|  gain.gain.value = volume;
  #|  src.connect(gain);
  #|  let panner = null;
  #|  if (typeof ctx.createStereoPanner === "function") {
  #|    panner = ctx.createStereoPanner();
  #|    panner.pan.value = pan;
  #|    gain.connect(panner);
  #|    panner.connect(state.master);
  #|  } else {
  #|    gain.connect(state.master);
  #|  }
  #|  const rec = { src, gain, panner };
  #|  state.voices.set(voiceId, rec);
  #|  src.onended = () => {
  #|    if (state.voices.get(voiceId) === rec) {
  #|      state.voices.delete(voiceId);
  #|      onEnded(voiceId);
  #|    }
  #|  };
  #|  try {
  #|    src.start(0);
  #|  } catch (_) {
  #|    state.voices.delete(voiceId);
  #|    return false;
  #|  }
  #|  return true;
  #|}

///|
extern "js" fn js_audio_stop(state : AudioState, voice_id : Int32) -> Unit =
  #|(state, voiceId) => {
  #|  const rec = state.voices.get(voiceId);
  #|  if (!rec) return;
  #|  state.voices.delete(voiceId);
  #|  rec.src.onended = null;
  #|  try { rec.src.stop(); } catch (_) {}
  #|  try { rec.src.disconnect(); } catch (_) {}
  #|  try { rec.gain.disconnect(); } catch (_) {}
  #|  if (rec.panner) { try { rec.panner.disconnect(); } catch (_) {} }
  #|}

///|
extern "js" fn js_audio_set_volume(
  state : AudioState,
  voice_id : Int32,
  volume : Double,
) -> Unit =
  #|(state, voiceId, volume) => {
  #|  const rec = state.voices.get(voiceId);
  #|  if (rec) rec.gain.gain.value = volume;
  #|}

///|
extern "js" fn js_audio_stop_all(state : AudioState) -> Unit =
  #|(state) => {
  #|  for (const rec of state.voices.values()) {
  #|    rec.src.onended = null;
  #|    try { rec.src.stop(); } catch (_) {}
  #|    try { rec.src.disconnect(); } catch (_) {}
  #|    try { rec.gain.disconnect(); } catch (_) {}
  #|    if (rec.panner) { try { rec.panner.disconnect(); } catch (_) {} }
  #|  }
  #|  state.voices.clear();
  #|}

///|
extern "js" fn js_audio_set_master_volume(
  state : AudioState,
  volume : Double,
) -> Unit =
  #|(state, volume) => {
  #|  state.masterVol = volume;
  #|  if (state.master) state.master.gain.value = volume;
  #|}

///|
extern "js" fn js_audio_pause_all(state : AudioState) -> Unit =
  #|(state) => {
  #|  state.paused = true;
  #|  state.syncPause();
  #|}

///|
extern "js" fn js_audio_resume_all(state : AudioState) -> Unit =
  #|(state) => {
  #|  state.paused = false;
  #|  state.syncPause();
  #|}
