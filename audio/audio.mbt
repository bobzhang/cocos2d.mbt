///|
/// Errors raised by audio decoding and validation.
pub suberror AudioError {
  InvalidWav(String)
  UnsupportedFormat(String)
  InvalidParams(String)
}

///|
pub impl Show for AudioError with fn output(self, logger) {
  match self {
    InvalidWav(msg) => logger.write_string("invalid WAV: \{msg}")
    UnsupportedFormat(msg) =>
      logger.write_string("unsupported audio format: \{msg}")
    InvalidParams(msg) =>
      logger.write_string("invalid audio parameters: \{msg}")
  }
}

///|
/// Metadata for a loaded or created sound buffer.
#derive(Debug, Eq)
pub(all) struct SoundInfo {
  rate : Int32
  channels : Int32
  frames : Int32
}

///|
/// Duration of the sound in seconds.
pub fn SoundInfo::duration(self : SoundInfo) -> Double {
  if self.rate <= 0 || self.frames <= 0 {
    0.0
  } else {
    self.frames.to_double() / self.rate.to_double()
  }
}

///|
/// Generational handle to a sound buffer owned by an audio backend.
pub type Sound = @arena.Handle[SoundInfo]

///|
/// Metadata for an active voice handle.
#derive(Debug, Eq)
pub(all) struct VoiceInfo {
  sound : Sound
  volume : Double
  pitch : Double
  pan : Double
  looping : Bool
}

///|
/// Generational handle to a playing (or finished) voice on an audio backend.
pub type Voice = @arena.Handle[VoiceInfo]

///|
/// Target-independent interleaved float32 PCM samples in `[-1.0, 1.0]`.
pub(all) struct Pcm {
  samples : FixedArray[Float]
  rate : Int32
  channels : Int32
}

///|
/// Number of multi-channel sample frames.
pub fn Pcm::frames(self : Pcm) -> Int32 {
  if self.channels <= 0 {
    0
  } else {
    self.samples.length() / self.channels
  }
}

///|
/// Duration in seconds.
pub fn Pcm::duration(self : Pcm) -> Double {
  self.info().duration()
}

///|
/// Sound metadata derived from this PCM buffer.
pub fn Pcm::info(self : Pcm) -> SoundInfo {
  { rate: self.rate, channels: self.channels, frames: self.frames(), }
}

///|
/// Peak absolute amplitude across all samples.
pub fn Pcm::peak(self : Pcm) -> Double {
  let mut p = 0.0
  for s in self.samples {
    let a = s.to_double().abs()
    if a > p {
      p = a
    }
  }
  p
}

///|
/// Root-mean-square amplitude across all samples.
pub fn Pcm::rms(self : Pcm) -> Double {
  if self.samples.length() == 0 {
    return 0.0
  }
  let mut sum = 0.0
  for s in self.samples {
    let d = s.to_double()
    sum += d * d
  }
  (sum / self.samples.length().to_double()).sqrt()
}

///|
/// Scale the buffer so its peak matches `target` (leaves silence unchanged).
pub fn Pcm::normalized(self : Pcm, target~ : Double = 0.95) -> Pcm {
  let p = self.peak()
  if p <= 0.0 || target <= 0.0 {
    return {
      samples: self.samples.copy(),
      rate: self.rate,
      channels: self.channels,
    }
  }
  let scale = target / p
  let out = FixedArray::makei(self.samples.length(), i => {
    Float::from_double(
      (self.samples[i].to_double() * scale).clamp(min=-1.0, max=1.0),
    )
  })
  { samples: out, rate: self.rate, channels: self.channels, }
}

///|
/// Downmix to mono by averaging channels per frame.
pub fn Pcm::to_mono(self : Pcm) -> Pcm {
  if self.channels <= 1 {
    return {
      samples: self.samples.copy(),
      rate: self.rate,
      channels: if self.channels <= 0 {
        1
      } else {
        self.channels
      },
    }
  }
  let frames = self.frames()
  let ch = self.channels
  let inv = 1.0 / ch.to_double()
  let out = FixedArray::makei(frames, f => {
    let base = f * ch
    let mut sum = 0.0
    for c in 0..<ch {
      sum += self.samples[base + c].to_double()
    }
    Float::from_double(sum * inv)
  })
  { samples: out, rate: self.rate, channels: 1, }
}

///|
/// Compute constant-power stereo left/right gains for `pan` in `[-1, 1]`.
/// `pan = -1` is full left, `0` is center (both ~0.7071), `+1` is full right.
pub fn pan_gains(pan : Double) -> (Double, Double) {
  let p = if pan.is_nan() { 0.0 } else { pan.clamp(min=-1.0, max=1.0) }
  let angle = (p + 1.0) * 0.25 * @libm.PI
  (@libm.cos(angle), @libm.sin(angle))
}

///|
/// Clamp a gain/volume value safely (NaN/negative -> 0.0).
pub fn clamp_volume(v : Double) -> Double {
  if v.is_nan() || v < 0.0 {
    0.0
  } else {
    v
  }
}

///|
/// Clamp a playback pitch multiplier safely (NaN/non-positive -> 1.0, range `[0.0625, 16.0]`).
pub fn clamp_pitch(p : Double) -> Double {
  if p.is_nan() || p <= 0.0 {
    1.0
  } else {
    p.clamp(min=0.0625, max=16.0)
  }
}
