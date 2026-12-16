///|
/// The audio engine for this platform: the browser's WebAudio `WebAudio`.
pub type Audio = @web.WebAudio

///|
/// Generational handle to a sound buffer.
pub type Sound = @audio.Sound

///|
/// Generational handle to an active playing voice.
pub type Voice = @audio.Voice

///|
/// Open the platform audio engine. Safe to call before the first user gesture
/// (WebAudio creates and unlocks its `AudioContext` lazily on first input).
pub fn open_audio() -> Audio {
  @web.WebAudio::new()
}
