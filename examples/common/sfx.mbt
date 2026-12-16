// Procedural sound effect presets built on `@audio`, so the demos need no
// external audio files.

///|
/// Bright two-note rising chime (C6 -> G6) for catching a star or pickup.
pub fn sfx_catch(rate~ : Int32 = 44100) -> @audio.Pcm {
  let pluck = @audio.Adsr(attack=0.004, decay=0.04, sustain=0.45, release=0.09)
  @audio.synth(
    [
      (
        0.0,
        @audio.Tone(
          Sine,
          freq=@audio.midi_to_freq(84.0),
          duration=0.11,
          adsr=pluck,
          gain=0.45,
        ),
      ),
      (
        0.0,
        @audio.Tone(
          Triangle,
          freq=@audio.midi_to_freq(91.0),
          duration=0.09,
          adsr=pluck,
          gain=0.18,
        ),
      ),
      (
        0.06,
        @audio.Tone(
          Sine,
          freq=@audio.midi_to_freq(91.0),
          duration=0.16,
          adsr=pluck,
          gain=0.5,
        ),
      ),
      (
        0.06,
        @audio.Tone(
          Triangle,
          freq=@audio.midi_to_freq(96.0),
          duration=0.14,
          adsr=pluck,
          gain=0.2,
        ),
      ),
    ],
    rate~,
  )
}

///|
/// Low downward thud/buzz for missing a star or losing a life.
pub fn sfx_miss(rate~ : Int32 = 44100) -> @audio.Pcm {
  let env = @audio.Adsr(attack=0.005, decay=0.06, sustain=0.5, release=0.12)
  @audio.synth(
    [
      (
        0.0,
        @audio.Tone(
          Saw,
          freq=220.0,
          end_freq=92.0,
          curve=Exp,
          duration=0.25,
          adsr=env,
          gain=0.4,
          lowpass=520.0,
        ),
      ),
      (
        0.0,
        @audio.Tone(
          Noise,
          duration=0.12,
          adsr=@audio.Adsr(attack=0.003, decay=0.04, sustain=0.2, release=0.07),
          gain=0.35,
          lowpass=360.0,
          seed=101UL,
        ),
      ),
    ],
    rate~,
  )
}

///|
/// Descending three-note cadence for game over.
pub fn sfx_game_over(rate~ : Int32 = 44100) -> @audio.Pcm {
  let note_env = @audio.Adsr(
    attack=0.008,
    decay=0.08,
    sustain=0.55,
    release=0.14,
  )
  let tail_env = @audio.Adsr(
    attack=0.01,
    decay=0.12,
    sustain=0.45,
    release=0.25,
  )
  @audio.synth(
    [
      (
        0.0,
        @audio.Tone(
          Triangle,
          freq=@audio.midi_to_freq(67.0),
          duration=0.22,
          adsr=note_env,
          gain=0.48,
        ),
      ),
      (
        0.0,
        @audio.Tone(
          Sine,
          freq=@audio.midi_to_freq(55.0),
          duration=0.22,
          adsr=note_env,
          gain=0.25,
        ),
      ),
      (
        0.2,
        @audio.Tone(
          Triangle,
          freq=@audio.midi_to_freq(63.0),
          duration=0.22,
          adsr=note_env,
          gain=0.48,
        ),
      ),
      (
        0.2,
        @audio.Tone(
          Sine,
          freq=@audio.midi_to_freq(51.0),
          duration=0.22,
          adsr=note_env,
          gain=0.25,
        ),
      ),
      (
        0.4,
        @audio.Tone(
          Triangle,
          freq=@audio.midi_to_freq(60.0),
          end_freq=@audio.midi_to_freq(59.2),
          curve=Linear,
          duration=0.42,
          adsr=tail_env,
          gain=0.52,
        ),
      ),
      (
        0.4,
        @audio.Tone(
          Sine,
          freq=@audio.midi_to_freq(48.0),
          duration=0.42,
          adsr=tail_env,
          gain=0.28,
        ),
      ),
    ],
    rate~,
  )
}

///|
/// Short silky slide-click for swapping two gems.
pub fn sfx_swap(rate~ : Int32 = 44100) -> @audio.Pcm {
  let env = @audio.Adsr(attack=0.004, decay=0.025, sustain=0.3, release=0.04)
  @audio.synth(
    [
      (
        0.0,
        @audio.Tone(
          Sine,
          freq=320.0,
          end_freq=560.0,
          curve=Exp,
          duration=0.085,
          adsr=env,
          gain=0.42,
        ),
      ),
      (
        0.0,
        @audio.Tone(
          Noise,
          duration=0.05,
          adsr=@audio.Adsr(attack=0.002, decay=0.02, sustain=0.1, release=0.025),
          gain=0.14,
          highpass=1800.0,
          lowpass=5200.0,
          seed=202UL,
        ),
      ),
    ],
    rate~,
  )
}

///|
/// Sparkling crystal pop for gem matches (play with rising `pitch` per combo).
pub fn sfx_match(rate~ : Int32 = 44100) -> @audio.Pcm {
  let bell = @audio.Adsr(attack=0.003, decay=0.05, sustain=0.35, release=0.14)
  @audio.synth(
    [
      (
        0.0,
        @audio.Tone(
          Sine,
          freq=@audio.midi_to_freq(72.0),
          duration=0.22,
          adsr=bell,
          gain=0.48,
        ),
      ),
      (
        0.0,
        @audio.Tone(
          Triangle,
          freq=@audio.midi_to_freq(79.0),
          duration=0.18,
          adsr=bell,
          gain=0.24,
        ),
      ),
      (
        0.025,
        @audio.Tone(
          Sine,
          freq=@audio.midi_to_freq(84.0),
          duration=0.19,
          adsr=bell,
          gain=0.26,
        ),
      ),
    ],
    rate~,
  )
}

///|
/// Rising whistle + filtered noise whoosh for launching a firework rocket.
pub fn sfx_launch(rate~ : Int32 = 44100) -> @audio.Pcm {
  @audio.synth(
    [
      (
        0.0,
        @audio.Tone(
          Sine,
          freq=360.0,
          end_freq=1480.0,
          curve=Exp,
          duration=0.38,
          adsr=@audio.Adsr(attack=0.02, decay=0.08, sustain=0.4, release=0.16),
          gain=0.22,
        ),
      ),
      (
        0.0,
        @audio.Tone(
          Noise,
          duration=0.42,
          adsr=@audio.Adsr(attack=0.015, decay=0.12, sustain=0.3, release=0.2),
          gain=0.34,
          highpass=900.0,
          lowpass=4200.0,
          seed=303UL,
        ),
      ),
    ],
    rate~,
  )
}

///|
/// Deep shell boom + delayed high-frequency sparkle crackle for firework bursts.
pub fn sfx_burst(rate~ : Int32 = 44100) -> @audio.Pcm {
  @audio.synth(
    [
      (
        0.0,
        @audio.Tone(
          Sine,
          freq=120.0,
          end_freq=34.0,
          curve=Exp,
          duration=0.36,
          adsr=@audio.Adsr(attack=0.004, decay=0.1, sustain=0.25, release=0.22),
          gain=0.58,
        ),
      ),
      (
        0.0,
        @audio.Tone(
          Noise,
          duration=0.48,
          adsr=@audio.Adsr(attack=0.003, decay=0.14, sustain=0.22, release=0.28),
          gain=0.55,
          lowpass=420.0,
          seed=404UL,
        ),
      ),
      (
        0.035,
        @audio.Tone(
          Noise,
          duration=0.34,
          adsr=@audio.Adsr(attack=0.005, decay=0.08, sustain=0.15, release=0.2),
          gain=0.28,
          highpass=2400.0,
          seed=505UL,
        ),
      ),
    ],
    rate~,
  )
}
