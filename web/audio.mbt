///|
/// Browser audio backend powered by WebAudio.
///
/// The underlying `AudioContext` is created lazily and unlocked on the first
/// user gesture (`pointerdown`, `keydown`, `touchstart`, or `mousedown`).
/// Calls to `play` before unlock (or while paused) are dropped rather than
/// queued.
pub struct WebAudio {
  priv state : AudioState
  priv sounds : @arena.Arena[@audio.SoundInfo]
  priv voices : @arena.Arena[@audio.VoiceInfo]
  priv voice_handles : Map[Int32, @audio.Voice]
  priv mut master : Double
  priv mut paused : Bool
}

///|
/// Create a WebAudio engine. Safe to call at startup before any user gesture.
pub fn WebAudio::new() -> WebAudio {
  {
    state: js_audio_create(),
    sounds: @arena.Arena::new(),
    voices: @arena.Arena::new(),
    voice_handles: {},
    master: 1.0,
    paused: false,
  }
}

///|
/// Create a sound from interleaved float32 PCM samples in `[-1.0, 1.0]`.
pub fn WebAudio::create_sound(
  self : WebAudio,
  samples : FixedArray[Float],
  rate~ : Int32 = 44100,
  channels~ : Int32 = 1,
) -> @audio.Sound {
  let ch = if channels <= 0 { 1 } else { channels }
  let r = if rate <= 0 { 44100 } else { rate }
  let frames = samples.length() / ch
  let h = self.sounds.insert({ rate: r, channels: ch, frames, })
  js_audio_create_sound(self.state, h.index(), samples, r, ch)
  h
}

///|
/// Convenience helper: create a sound directly from a `@audio.Pcm` buffer.
pub fn WebAudio::create_pcm(self : WebAudio, pcm : @audio.Pcm) -> @audio.Sound {
  self.create_sound(pcm.samples, rate=pcm.rate, channels=pcm.channels)
}

///|
/// Fetch and decode an audio file (WAV, MP3, OGG, AAC, …) from `url`.
/// `on_ready` runs once decoded; until then, plays on the handle are ignored.
pub fn WebAudio::load_sound(
  self : WebAudio,
  url : String,
  on_ready? : (@audio.Sound, @audio.SoundInfo) -> Unit,
  on_error? : (String) -> Unit,
) -> @audio.Sound {
  let sounds = self.sounds
  let h = sounds.insert({ rate: 0, channels: 0, frames: 0, })
  js_audio_load_sound(
    self.state,
    h.index(),
    url,
    (rate, channels, frames) => {
      let info : @audio.SoundInfo = { rate, channels, frames, }
      if sounds.replace(h, info) {
        if on_ready is Some(f) {
          f(h, info)
        }
      }
    },
    msg => {
      match on_error {
        Some(f) => f(msg)
        None => js_log(msg)
      }
    },
  )
  h
}

///|
pub fn WebAudio::sound(self : WebAudio, h : @audio.Sound) -> @audio.SoundInfo? {
  self.sounds.get(h)
}

///|
pub fn WebAudio::destroy_sound(self : WebAudio, h : @audio.Sound) -> Unit {
  if self.sounds.remove(h) is Some(_) {
    js_audio_destroy_sound(self.state, h.index())
  }
}

///|
/// Play a sound. Returns a generational `Voice` handle.
/// If the browser has not unlocked audio yet, or audio is paused, the play is
/// dropped and an inert handle is returned.
pub fn WebAudio::play(
  self : WebAudio,
  sound : @audio.Sound,
  volume~ : Double = 1.0,
  pitch~ : Double = 1.0,
  pan~ : Double = 0.0,
  looping~ : Bool = false,
) -> @audio.Voice {
  if !self.sounds.contains(sound) ||
    self.paused ||
    !js_audio_can_play(self.state) {
    return @arena.Handle::from_raw(-1)
  }
  let vol = @audio.clamp_volume(volume)
  let rate = @audio.clamp_pitch(pitch)
  let p = if pan.is_nan() { 0.0 } else { pan.clamp(min=-1.0, max=1.0) }
  let voices = self.voices
  let voice_handles = self.voice_handles
  let vh = voices.insert({ sound, volume: vol, pitch: rate, pan: p, looping, })
  let vid = vh.index()
  voice_handles[vid] = vh
  let started = js_audio_play(
    self.state,
    sound.index(),
    vid,
    vol,
    rate,
    p,
    looping,
    id => {
      if voice_handles.get(id) is Some(cur) && cur == vh {
        let _ = voice_handles.remove(id)
        let _ = voices.remove(vh)
      }
    },
  )
  if !started {
    let _ = voice_handles.remove(vid)
    let _ = voices.remove(vh)
    return @arena.Handle::from_raw(-1)
  }
  vh
}

///|
pub fn WebAudio::stop(self : WebAudio, voice : @audio.Voice) -> Unit {
  if self.voices.remove(voice) is Some(_) {
    let vid = voice.index()
    if self.voice_handles.get(vid) is Some(cur) && cur == voice {
      let _ = self.voice_handles.remove(vid)
    }
    js_audio_stop(self.state, vid)
  }
}

///|
pub fn WebAudio::set_volume(
  self : WebAudio,
  voice : @audio.Voice,
  volume : Double,
) -> Unit {
  guard self.voices.get(voice) is Some(info) else { return }
  let vol = @audio.clamp_volume(volume)
  let _ = self.voices.replace(voice, { ..info, volume: vol, })
  js_audio_set_volume(self.state, voice.index(), vol)
}

///|
pub fn WebAudio::stop_all(self : WebAudio) -> Unit {
  js_audio_stop_all(self.state)
  let handles : Array[@audio.Voice] = []
  for _, vh in self.voice_handles {
    handles.push(vh)
  }
  self.voice_handles.clear()
  for vh in handles {
    let _ = self.voices.remove(vh)
  }
}

///|
pub fn WebAudio::set_master_volume(self : WebAudio, volume : Double) -> Unit {
  let vol = @audio.clamp_volume(volume)
  self.master = vol
  js_audio_set_master_volume(self.state, vol)
}

///|
pub fn WebAudio::master_volume(self : WebAudio) -> Double {
  self.master
}

///|
pub fn WebAudio::pause_all(self : WebAudio) -> Unit {
  self.paused = true
  js_audio_pause_all(self.state)
}

///|
pub fn WebAudio::resume_all(self : WebAudio) -> Unit {
  self.paused = false
  js_audio_resume_all(self.state)
}

///|
pub fn WebAudio::is_paused(self : WebAudio) -> Bool {
  self.paused
}
