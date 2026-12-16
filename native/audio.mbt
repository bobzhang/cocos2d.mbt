// macOS native audio bindings and `NativeAudio` (matches `WebAudio` API).

///|
#borrow(samples)
extern "c" fn cc_audio_create_sound(
  slot : Int32,
  samples : FixedArray[Float],
  rate : Int32,
  channels : Int32,
) -> Int32 = "cc_audio_create_sound"

///|
#borrow(path, out_info)
extern "c" fn cc_audio_load_file(
  slot : Int32,
  path : Bytes,
  out_info : FixedArray[Int32],
) -> Int32 = "cc_audio_load_file"

///|
extern "c" fn cc_audio_destroy_sound(slot : Int32) = "cc_audio_destroy_sound"

///|
extern "c" fn cc_audio_play(
  sound_slot : Int32,
  voice_slot : Int32,
  voice_gen : Int32,
  volume : Double,
  pitch : Double,
  pan : Double,
  looping : Int32,
) -> Int32 = "cc_audio_play"

///|
extern "c" fn cc_audio_voice_alive(
  voice_slot : Int32,
  voice_gen : Int32,
) -> Int32 = "cc_audio_voice_alive"

///|
extern "c" fn cc_audio_stop(voice_slot : Int32, voice_gen : Int32) = "cc_audio_stop"

///|
extern "c" fn cc_audio_set_volume(
  voice_slot : Int32,
  voice_gen : Int32,
  volume : Double,
) = "cc_audio_set_volume"

///|
extern "c" fn cc_audio_stop_all() = "cc_audio_stop_all"

///|
extern "c" fn cc_audio_set_master_volume(volume : Double) = "cc_audio_set_master_volume"

///|
extern "c" fn cc_audio_set_paused(paused : Int32) = "cc_audio_set_paused"

///|
/// Desktop audio backend powered by macOS CoreAudio (`AudioQueue`) and
/// `ExtAudioFile`. Same methods as `WebAudio` so game code runs unchanged on
/// both web and native.
pub struct NativeAudio {
  priv sounds : @arena.Arena[@audio.SoundInfo]
  priv voices : @arena.Arena[@audio.VoiceInfo]
  priv active_voices : Array[@audio.Voice]
  priv mut master : Double
  priv mut paused : Bool
}

///|
/// Shared singleton instance backing `NativeAudio::new()`, matching the single
/// C-side CoreAudio mixer so multiple calls never collide on sound/voice slots
/// or reset master volume / pause state.
let native_audio_singleton : Ref[NativeAudio?] = Ref(None)

///|
/// Return the shared native audio engine. The hardware output queue opens
/// lazily on the first `play` call, so creating/loading sounds in headless
/// code touches no audio hardware.
pub fn NativeAudio::new() -> NativeAudio {
  match native_audio_singleton.val {
    Some(inst) => inst
    None => {
      cc_audio_set_master_volume(1.0)
      cc_audio_set_paused(0)
      let inst : NativeAudio = {
        sounds: @arena.Arena::new(),
        voices: @arena.Arena::new(),
        active_voices: [],
        master: 1.0,
        paused: false,
      }
      native_audio_singleton.val = Some(inst)
      inst
    }
  }
}

///|
/// Reclaim arena slots for one-shot voices that have finished playing on the
/// audio thread.
fn NativeAudio::reap_voices(self : NativeAudio) -> Unit {
  let still_live : Array[@audio.Voice] = []
  for vh in self.active_voices {
    if cc_audio_voice_alive(vh.index(), vh.generation()) != 0 {
      still_live.push(vh)
    } else {
      let _ = self.voices.remove(vh)
    }
  }
  self.active_voices.clear()
  for vh in still_live {
    self.active_voices.push(vh)
  }
}

///|
/// Create a sound from interleaved float32 PCM samples in `[-1.0, 1.0]`.
pub fn NativeAudio::create_sound(
  self : NativeAudio,
  samples : FixedArray[Float],
  rate~ : Int32 = 44100,
  channels~ : Int32 = 1,
) -> @audio.Sound {
  let ch = if channels <= 0 { 1 } else { channels }
  let r = if rate <= 0 { 44100 } else { rate }
  let frames = samples.length() / ch
  let h = self.sounds.insert({ rate: r, channels: ch, frames, })
  if cc_audio_create_sound(h.index(), samples, r, ch) == 0 && frames > 0 {
    log("cocos2d.mbt: could not upload sound buffer")
  }
  h
}

///|
/// Convenience helper: create a sound directly from a `@audio.Pcm` buffer.
pub fn NativeAudio::create_pcm(
  self : NativeAudio,
  pcm : @audio.Pcm,
) -> @audio.Sound {
  self.create_sound(pcm.samples, rate=pcm.rate, channels=pcm.channels)
}

///|
/// Load and decode an audio file (WAV, MP3, M4A, AIFF, CAF, FLAC via
/// `ExtAudioFile`), resolving relative paths against the working directory and
/// then the app bundle's `Resources`. Synchronous on desktop, so `on_ready` /
/// `on_error` runs before this returns.
pub fn NativeAudio::load_sound(
  self : NativeAudio,
  url : String,
  on_ready? : (@audio.Sound, @audio.SoundInfo) -> Unit,
  on_error? : (String) -> Unit,
) -> @audio.Sound {
  let info_buf : FixedArray[Int32] = [0, 0, 0]
  let h = self.sounds.insert({ rate: 0, channels: 0, frames: 0, })
  if cc_audio_load_file(h.index(), c_string(url), info_buf) != 0 {
    let info : @audio.SoundInfo = {
      rate: info_buf[0],
      channels: info_buf[1],
      frames: info_buf[2],
    }
    let _ = self.sounds.replace(h, info)
    if on_ready is Some(f) {
      f(h, info)
    }
  } else {
    let msg = "could not load audio \{url}"
    match on_error {
      Some(f) => f(msg)
      None => log(msg)
    }
  }
  h
}

///|
pub fn NativeAudio::sound(
  self : NativeAudio,
  h : @audio.Sound,
) -> @audio.SoundInfo? {
  self.sounds.get(h)
}

///|
pub fn NativeAudio::destroy_sound(self : NativeAudio, h : @audio.Sound) -> Unit {
  if self.sounds.remove(h) is Some(_) {
    cc_audio_destroy_sound(h.index())
  }
}

///|
/// Play a sound. Returns a generational `Voice` handle.
pub fn NativeAudio::play(
  self : NativeAudio,
  sound : @audio.Sound,
  volume~ : Double = 1.0,
  pitch~ : Double = 1.0,
  pan~ : Double = 0.0,
  looping~ : Bool = false,
) -> @audio.Voice {
  self.reap_voices()
  guard self.sounds.get(sound) is Some(sinfo) && sinfo.frames > 0 else {
    return @arena.Handle::from_raw(-1)
  }
  if self.paused {
    return @arena.Handle::from_raw(-1)
  }
  let vol = @audio.clamp_volume(volume)
  let rate = @audio.clamp_pitch(pitch)
  let p = if pan.is_nan() { 0.0 } else { pan.clamp(min=-1.0, max=1.0) }
  let vh = self.voices.insert({
    sound,
    volume: vol,
    pitch: rate,
    pan: p,
    looping,
  })
  let ok = cc_audio_play(
    sound.index(),
    vh.index(),
    vh.generation(),
    vol,
    rate,
    p,
    if looping {
      1
    } else {
      0
    },
  )
  if ok == 0 {
    let _ = self.voices.remove(vh)
    return @arena.Handle::from_raw(-1)
  }
  self.active_voices.push(vh)
  vh
}

///|
pub fn NativeAudio::stop(self : NativeAudio, voice : @audio.Voice) -> Unit {
  if self.voices.remove(voice) is Some(_) {
    cc_audio_stop(voice.index(), voice.generation())
    self.active_voices.retain(vh => vh != voice)
  }
}

///|
pub fn NativeAudio::set_volume(
  self : NativeAudio,
  voice : @audio.Voice,
  volume : Double,
) -> Unit {
  guard self.voices.get(voice) is Some(info) else { return }
  let vol = @audio.clamp_volume(volume)
  let _ = self.voices.replace(voice, { ..info, volume: vol, })
  cc_audio_set_volume(voice.index(), voice.generation(), vol)
}

///|
pub fn NativeAudio::stop_all(self : NativeAudio) -> Unit {
  cc_audio_stop_all()
  for vh in self.active_voices {
    let _ = self.voices.remove(vh)
  }
  self.active_voices.clear()
}

///|
pub fn NativeAudio::set_master_volume(
  self : NativeAudio,
  volume : Double,
) -> Unit {
  let vol = @audio.clamp_volume(volume)
  self.master = vol
  cc_audio_set_master_volume(vol)
}

///|
pub fn NativeAudio::master_volume(self : NativeAudio) -> Double {
  self.master
}

///|
pub fn NativeAudio::pause_all(self : NativeAudio) -> Unit {
  self.paused = true
  cc_audio_set_paused(1)
}

///|
pub fn NativeAudio::resume_all(self : NativeAudio) -> Unit {
  self.paused = false
  cc_audio_set_paused(0)
}

///|
pub fn NativeAudio::is_paused(self : NativeAudio) -> Bool {
  self.paused
}
