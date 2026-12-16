// Small procedural synthesizer: waveforms, deterministic white noise, ADSR
// envelopes, pitch sweeps, and one-pole filters → mono PCM `FixedArray[Float]`.

///|
#derive(Debug, Eq)
pub(all) enum Waveform {
  Sine
  Square
  Triangle
  Saw
  Noise
}

///|
#derive(Debug, Eq)
pub(all) enum PitchCurve {
  Linear
  Exp
}

///|
/// Attack / Decay / Sustain / Release amplitude envelope.
/// `attack`, `decay`, `release` are in seconds; `sustain` is a level in `[0, 1]`.
#derive(Debug, Eq)
pub(all) struct Adsr {
  attack : Double
  decay : Double
  sustain : Double
  release : Double
}

///|
pub fn Adsr::Adsr(
  attack~ : Double = 0.005,
  decay~ : Double = 0.05,
  sustain~ : Double = 0.6,
  release~ : Double = 0.08,
) -> Adsr {
  {
    attack: @cmp.maximum(attack, 0.0),
    decay: @cmp.maximum(decay, 0.0),
    sustain: sustain.clamp(min=0.0, max=1.0),
    release: @cmp.maximum(release, 0.0),
  }
}

///|
/// Envelope amplitude at time `t` within a note of total length `duration`.
/// If `attack + release > duration`, both are scaled proportionally to fit so
/// short percussive notes still reach full peak and fade cleanly without clicks.
pub fn Adsr::value_at(self : Adsr, t : Double, duration : Double) -> Double {
  if duration <= 0.0 || t < 0.0 || t > duration {
    return 0.0
  }
  let ar = self.attack + self.release
  let (eff_attack, eff_release) = if ar > duration && ar > 0.0 {
    let scale = duration / ar
    (self.attack * scale, self.release * scale)
  } else {
    (self.attack, self.release)
  }
  let rel_start = duration - eff_release
  let level_at = (x : Double) => {
    if x <= 0.0 {
      if eff_attack <= 0.0 {
        1.0
      } else {
        0.0
      }
    } else if x < eff_attack {
      x / eff_attack
    } else {
      let dt = x - eff_attack
      if self.decay > 0.0 && dt < self.decay {
        1.0 + (self.sustain - 1.0) * (dt / self.decay)
      } else {
        self.sustain
      }
    }
  }
  if t < rel_start || eff_release <= 0.0 {
    level_at(t)
  } else {
    let start_lvl = level_at(rel_start)
    let frac = (t - rel_start) / eff_release
    start_lvl * (1.0 - frac).clamp(min=0.0, max=1.0)
  }
}

///|
/// Recipe for a single synthesized voice.
#derive(Debug, Eq)
pub(all) struct Tone {
  wave : Waveform
  freq : Double
  end_freq : Double?
  curve : PitchCurve
  duration : Double
  adsr : Adsr
  gain : Double
  duty : Double
  lowpass : Double?
  highpass : Double?
  seed : UInt64
}

///|
pub fn Tone::Tone(
  wave : Waveform,
  freq~ : Double = 440.0,
  end_freq? : Double,
  curve~ : PitchCurve = Exp,
  duration~ : Double = 0.2,
  adsr~ : Adsr = Adsr(),
  gain~ : Double = 0.8,
  duty~ : Double = 0.5,
  lowpass? : Double,
  highpass? : Double,
  seed~ : UInt64 = 0x9e3779b97f4a7c15UL,
) -> Tone {
  {
    wave,
    freq,
    end_freq,
    curve,
    duration,
    adsr,
    gain,
    duty,
    lowpass,
    highpass,
    seed,
  }
}

///|
/// Convert a MIDI note number (`69.0` = A4 = 440 Hz) to frequency in Hz.
pub fn midi_to_freq(note : Double) -> Double {
  440.0 * @libm.pow(2.0, (note - 69.0) / 12.0)
}

///|
/// Deterministic xorshift64* PRNG step for reproducible noise synthesis.
fn next_noise(state : Ref[UInt64]) -> Double {
  let mut x = state.val
  if x == 0UL {
    x = 0x9e3779b97f4a7c15UL
  }
  x = x ^ (x >> 12)
  x = x ^ (x << 25)
  x = x ^ (x >> 27)
  state.val = x
  let bits = ((x * 2685821657736338717UL) >> 40).reinterpret_as_int64()
  // Map 24-bit unsigned integer to [-1.0, 1.0].
  bits.to_double() / 8388608.0 - 1.0
}

///|
/// Instantaneous frequency at normalized time `u` in `[0, 1]`.
fn sweep_freq(
  f0 : Double,
  f1 : Double,
  curve : PitchCurve,
  u : Double,
) -> Double {
  let t = u.clamp(min=0.0, max=1.0)
  match curve {
    Linear => f0 + (f1 - f0) * t
    Exp =>
      if f0 > 0.0 && f1 > 0.0 {
        f0 * @libm.pow(f1 / f0, t)
      } else {
        f0 + (f1 - f0) * t
      }
  }
}

///|
/// Synthesize a single `Tone` into mono float32 PCM samples at `rate` Hz.
pub fn synth_tone(tone : Tone, rate~ : Int32 = 44100) -> FixedArray[Float] {
  if rate <= 0 || tone.duration <= 0.0 {
    return []
  }
  let count = @cmp.maximum(
    1,
    @libm.round(tone.duration * rate.to_double()).to_int(),
  )
  let dt = 1.0 / rate.to_double()
  let f0 = @cmp.maximum(tone.freq, 0.0)
  let f1 = match tone.end_freq {
    Some(f) => @cmp.maximum(f, 0.0)
    None => f0
  }
  let duty = tone.duty.clamp(min=0.05, max=0.95)
  let two_pi = 2.0 * @libm.PI
  let mut phase = 0.0
  let noise_state = Ref(tone.seed)
  // One-pole lowpass / highpass filter state.
  let lp_alpha : Double? = match tone.lowpass {
    Some(fc) if fc > 0.0 => {
      let rc = 1.0 / (two_pi * fc)
      Some(dt / (rc + dt))
    }
    _ => None
  }
  let hp_alpha : Double? = match tone.highpass {
    Some(fc) if fc > 0.0 => {
      let rc = 1.0 / (two_pi * fc)
      Some(rc / (rc + dt))
    }
    _ => None
  }
  let mut lp_y = 0.0
  let mut hp_y = 0.0
  let mut hp_prev_x = 0.0
  FixedArray::makei(count, i => {
    let t = i.to_double() * dt
    let u = if count > 1 {
      i.to_double() / (count - 1).to_double()
    } else {
      0.0
    }
    let freq = sweep_freq(f0, f1, tone.curve, u)
    let raw = match tone.wave {
      Sine => @libm.sin(phase * two_pi)
      Square => if phase < duty { 1.0 } else { -1.0 }
      Triangle =>
        if phase < 0.25 {
          4.0 * phase
        } else if phase < 0.75 {
          2.0 - 4.0 * phase
        } else {
          4.0 * phase - 4.0
        }
      Saw => 2.0 * phase - 1.0
      Noise => next_noise(noise_state)
    }
    phase += freq * dt
    phase -= @libm.floor(phase)
    let mut s = raw
    if lp_alpha is Some(a) {
      lp_y += a * (s - lp_y)
      s = lp_y
    }
    if hp_alpha is Some(a) {
      hp_y = a * (hp_y + s - hp_prev_x)
      hp_prev_x = s
      s = hp_y
    }
    let env = tone.adsr.value_at(t, tone.duration)
    Float::from_double((s * env * tone.gain).clamp(min=-1.0, max=1.0))
  })
}

///|
/// Mix mono clips with `(delay_seconds, samples, gain)` into one mono buffer.
/// Output samples are soft-clamped to `[-1.0, 1.0]`.
pub fn mix(
  clips : Array[(Double, FixedArray[Float], Double)],
  rate~ : Int32 = 44100,
) -> FixedArray[Float] {
  if rate <= 0 || clips.is_empty() {
    return []
  }
  let mut total = 0
  for clip in clips {
    let (delay, buf, _) = clip
    let start = @cmp.maximum(0, @libm.round(delay * rate.to_double()).to_int())
    let end = start + buf.length()
    if end > total {
      total = end
    }
  }
  if total == 0 {
    return []
  }
  let acc = FixedArray::make(total, 0.0)
  for clip in clips {
    let (delay, buf, gain) = clip
    let start = @cmp.maximum(0, @libm.round(delay * rate.to_double()).to_int())
    for i, s in buf {
      acc[start + i] += s.to_double() * gain
    }
  }
  FixedArray::makei(total, i => {
    Float::from_double(acc[i].clamp(min=-1.0, max=1.0))
  })
}

///|
/// Synthesize and mix layered `(delay_seconds, Tone)` entries into a mono `Pcm`.
pub fn synth(layers : Array[(Double, Tone)], rate~ : Int32 = 44100) -> Pcm {
  let clips = layers.map(layer => {
    let (delay, tone) = layer
    (delay, synth_tone(tone, rate~), 1.0)
  })
  { samples: mix(clips, rate~), rate, channels: 1, }
}
