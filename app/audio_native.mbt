///|
/// The audio engine for this platform: macOS CoreAudio `NativeAudio`.
pub type Audio = @native.NativeAudio

///|
/// Generational handle to a sound buffer.
pub type Sound = @audio.Sound

///|
/// Generational handle to an active playing voice.
pub type Voice = @audio.Voice

///|
/// Open the platform audio engine. Hardware output starts lazily on first play.
pub fn open_audio() -> Audio {
  @native.NativeAudio::new()
}
