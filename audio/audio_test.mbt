///|
fn round_dp(x : Double, digits : Int32) -> Double {
  let mut p = 1.0
  for _ in 0..<digits {
    p *= 10.0
  }
  @libm.round(x * p) / p
}

///|
fn push_tag(out : Array[Byte], a : Byte, b : Byte, c : Byte, d : Byte) -> Unit {
  out.push(a)
  out.push(b)
  out.push(c)
  out.push(d)
}

///|
fn push_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push((v & 0xff).to_byte())
  out.push(((v >> 8) & 0xff).to_byte())
}

///|
fn push_u32(out : Array[Byte], v : UInt32) -> Unit {
  out.push((v & 0xffU).to_byte())
  out.push(((v >> 8) & 0xffU).to_byte())
  out.push(((v >> 16) & 0xffU).to_byte())
  out.push(((v >> 24) & 0xffU).to_byte())
}

///|
fn build_wav(chunks : Array[(String, Array[Byte])]) -> Bytes {
  let body : Array[Byte] = []
  push_tag(body, b'W', b'A', b'V', b'E')
  for chunk in chunks {
    let (id, payload) = chunk
    let id_bytes = id.to_array()
    push_tag(
      body,
      id_bytes[0].to_int().to_byte(),
      id_bytes[1].to_int().to_byte(),
      id_bytes[2].to_int().to_byte(),
      id_bytes[3].to_int().to_byte(),
    )
    push_u32(body, payload.length().reinterpret_as_uint())
    for b in payload {
      body.push(b)
    }
    if (payload.length() & 1) == 1 {
      body.push(b'\x00')
    }
  }
  let out : Array[Byte] = []
  push_tag(out, b'R', b'I', b'F', b'F')
  push_u32(out, body.length().reinterpret_as_uint())
  for b in body {
    out.push(b)
  }
  Bytes::from_array(out)
}

///|
fn fmt_chunk(
  tag : Int32,
  channels : Int32,
  rate : Int32,
  bits : Int32,
) -> Array[Byte] {
  let b = []
  let align = channels * (bits / 8)
  push_u16(b, tag)
  push_u16(b, channels)
  push_u32(b, rate.reinterpret_as_uint())
  push_u32(b, (rate * align).reinterpret_as_uint())
  push_u16(b, align)
  push_u16(b, bits)
  b
}

///|
test "handles are generational and SoundInfo computes duration" {
  let sounds : @arena.Arena[@audio.SoundInfo] = @arena.Arena::new()
  let voices : @arena.Arena[@audio.VoiceInfo] = @arena.Arena::new()
  let s1 : @audio.Sound = sounds.insert({
    rate: 44100,
    channels: 1,
    frames: 22050,
  })
  inspect(s1, content="#0")
  inspect(sounds.get(s1).unwrap().duration(), content="0.5")
  let v1 : @audio.Voice = voices.insert({
    sound: s1,
    volume: 0.8,
    pitch: 1.0,
    pan: 0.0,
    looping: false,
  })
  inspect(v1, content="#0")
  let _ = sounds.remove(s1)
  let s2 : @audio.Sound = sounds.insert({
    rate: 48000,
    channels: 2,
    frames: 48000,
  })
  inspect(s2, content="#0.1")
  assert_false(sounds.contains(s1))
  assert_true(sounds.contains(s2))
  assert_eq(sounds.get(s2).unwrap().duration(), 1.0)
}

///|
test "wav pcm16 mono and stereo round-trip" {
  let src : @audio.Pcm = {
    samples: [
      Float::from_double(0.0),
      Float::from_double(0.5),
      Float::from_double(-0.5),
      Float::from_double(1.0),
      Float::from_double(-1.0),
      Float::from_double(0.25),
    ],
    rate: 22050,
    channels: 2,
  }
  let wav = @audio.encode_wav_pcm16(src)
  let decoded = @audio.parse_wav(wav)
  debug_inspect(
    decoded.info(),
    content="{ rate: 22050, channels: 2, frames: 3 }",
  )
  let rounded = decoded.samples.map(s => round_dp(s.to_double(), 4))
  debug_inspect(rounded, content="<FixedArray: [0, 0.5, -0.5, 1, -1, 0.25]>")
}

///|
test "wav ieee float32 round-trip" {
  let src : @audio.Pcm = {
    samples: [
      Float::from_double(-0.75),
      Float::from_double(0.0),
      Float::from_double(0.125),
      Float::from_double(0.875),
    ],
    rate: 48000,
    channels: 1,
  }
  let wav = @audio.encode_wav_f32(src)
  let decoded = @audio.parse_wav(wav)
  debug_inspect(
    decoded.info(),
    content="{ rate: 48000, channels: 1, frames: 4 }",
  )
  let vals = decoded.samples.map(s => round_dp(s.to_double(), 4))
  debug_inspect(vals, content="<FixedArray: [-0.75, 0, 0.125, 0.875]>")
}

///|
test "wav skips odd-sized unknown chunks and handles pcm8/24/f64" {
  // Odd-length JUNK chunk tests RIFF 2-byte word alignment padding.
  let pcm8_wav = build_wav([
    ("JUNK", [b'\x01', b'\x02', b'\x03']),
    ("fmt ", fmt_chunk(1, 1, 8000, 8)),
    ("fact", [b'\x03', b'\x00', b'\x00', b'\x00']),
    ("data", [b'\x00', b'\x80', b'\xc0']),
  ])
  let p8 = @audio.parse_wav(pcm8_wav)
  debug_inspect(p8.info(), content="{ rate: 8000, channels: 1, frames: 3 }")
  debug_inspect(
    p8.samples.map(s => round_dp(s.to_double(), 3)),
    content="<FixedArray: [-1, 0, 0.5]>",
  )

  // 24-bit signed little-endian PCM: 0, +4194304 (0.5), -8388608 (-1.0)
  let pcm24_wav = build_wav([
    ("fmt ", fmt_chunk(1, 1, 44100, 24)),
    (
      "data",
      [
        b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x40', b'\x00', b'\x00', b'\x80',
      ],
    ),
  ])
  let p24 = @audio.parse_wav(pcm24_wav)
  debug_inspect(
    p24.samples.map(s => round_dp(s.to_double(), 3)),
    content="<FixedArray: [0, 0.5, -1]>",
  )

  // 64-bit IEEE float
  let f64_data : Array[Byte] = []
  for v in [-0.5, 0.25] {
    let bits = v.reinterpret_as_uint64()
    push_u32(f64_data, (bits & 0xffffffffUL).to_uint())
    push_u32(f64_data, (bits >> 32).to_uint())
  }
  let f64_wav = build_wav([
    ("fmt ", fmt_chunk(3, 1, 44100, 64)),
    ("data", f64_data),
  ])
  let pf64 = @audio.parse_wav(f64_wav)
  debug_inspect(
    pf64.samples.map(s => round_dp(s.to_double(), 3)),
    content="<FixedArray: [-0.5, 0.25]>",
  )
}

///|
test "wav supports WAVE_FORMAT_EXTENSIBLE for PCM and float" {
  let ext_fmt = fmt_chunk(0xFFFE, 1, 44100, 16)
  push_u16(ext_fmt, 22) // cbSize
  push_u16(ext_fmt, 16) // wValidBitsPerSample
  push_u32(ext_fmt, 4U) // dwChannelMask (FC)
  // KSDATAFORMAT_SUBTYPE_PCM: 01 00 00 00 00 00 10 00 80 00 00 AA 00 38 9B 71
  push_u32(ext_fmt, 1U)
  for
    b in [
      b'\x00', b'\x00', b'\x10', b'\x00', b'\x80', b'\x00', b'\x00', b'\xAA', b'\x00',
      b'\x38', b'\x9B', b'\x71',
    ] {
    ext_fmt.push(b)
  }
  let data : Array[Byte] = []
  push_u16(data, 16384) // +0.5
  push_u16(data, -16384) // -0.5
  let wav = build_wav([("fmt ", ext_fmt), ("data", data)])
  let pcm = @audio.parse_wav(wav)
  debug_inspect(
    pcm.samples.map(s => round_dp(s.to_double(), 3)),
    content="<FixedArray: [0.5, -0.5]>",
  )
}

///|
test "wav rejects malformed and unsupported inputs" {
  let err_of = (bytes : Bytes) => {
    try {
      let _ = @audio.parse_wav(bytes)
      "ok"
    } catch {
      e => "\{e}"
    }
  }
  inspect(
    err_of(b"short"),
    content="invalid WAV: file shorter than 12-byte RIFF header",
  )
  inspect(err_of(b"XXXX0000WAVE"), content="invalid WAV: missing RIFF header")
  inspect(
    err_of(b"RIFF\x04\x00\x00\x00XXXX"),
    content="invalid WAV: missing WAVE signature",
  )
  // Declared RIFF size larger than available bytes or < 4 must be rejected.
  inspect(
    err_of(b"RIFF\xff\x00\x00\x00WAVE"),
    content="invalid WAV: truncated RIFF container",
  )
  inspect(
    err_of(b"RIFF\x02\x00\x00\x00WAVE"),
    content="invalid WAV: RIFF container size too small",
  )
  inspect(
    err_of(build_wav([("fmt ", fmt_chunk(1, 1, 44100, 16))])),
    content="invalid WAV: missing data chunk",
  )
  inspect(
    err_of(build_wav([("data", [b'\x00', b'\x00'])])),
    content="invalid WAV: missing fmt chunk",
  )
  inspect(
    err_of(
      build_wav([
        ("fmt ", fmt_chunk(2, 1, 44100, 16)),
        ("data", [b'\x00', b'\x00']),
      ]),
    ),
    content="unsupported audio format: format tag 2 with 16-bit samples",
  )
  inspect(
    err_of(
      build_wav([
        ("fmt ", fmt_chunk(1, 0, 44100, 16)),
        ("data", [b'\x00', b'\x00']),
      ]),
    ),
    content="unsupported audio format: unsupported channel count: 0",
  )
  inspect(
    err_of(
      build_wav([
        ("fmt ", fmt_chunk(1, 2, 44100, 16)),
        ("data", [b'\x00', b'\x00']),
      ]),
    ),
    content="invalid WAV: data chunk size 2 is not a multiple of frame size 4",
  )
  // Crafted chunk size near INT32_MAX must not overflow `body + chunk_size` or abort.
  let overflow_wav = Bytes::from_array([
    b'R', b'I', b'F', b'F', b'\x10', b'\x00', b'\x00', b'\x00', b'W', b'A', b'V',
    b'E', b'f', b'm', b't', b' ', b'\xf0', b'\xff', b'\xff', b'\x7f', b'\x00', b'\x00',
    b'\x00', b'\x00',
  ])
  inspect(
    err_of(overflow_wav),
    content="invalid WAV: truncated chunk at offset 12",
  )
  // Trailing bytes past the declared RIFF container end must be ignored.
  let valid_wav = @audio.encode_wav_pcm16({
    samples: [Float::from_double(0.5)],
    rate: 8000,
    channels: 1,
  })
  let with_trailing = Array::from_iter(valid_wav.iter())
  for b in [b'd', b'a', b't', b'a', b'\xff', b'\xff', b'\xff', b'\x7f'] {
    with_trailing.push(b)
  }
  let parsed_trailing = @audio.parse_wav(Bytes::from_array(with_trailing))
  debug_inspect(
    parsed_trailing.info(),
    content="{ rate: 8000, channels: 1, frames: 1 }",
  )
}

///|
test "ADSR envelope ramps cleanly and handles short notes" {
  let env = @audio.Adsr(attack=0.1, decay=0.1, sustain=0.5, release=0.2)
  let pts = [0.0, 0.05, 0.1, 0.15, 0.2, 0.5, 0.8, 0.9, 1.0].map(t => {
    round_dp(env.value_at(t, 1.0), 3)
  })
  debug_inspect(pts, content="[0, 0.5, 1, 0.75, 0.5, 0.5, 0.5, 0.25, 0]")
  // Note shorter than attack+release: scales proportionally to still peak at 1 and release to 0.
  let short = [0.0, 0.0333, 0.0667, 0.1333, 0.2].map(t => {
    round_dp(env.value_at(t, 0.2), 2)
  })
  debug_inspect(short, content="[0, 0.5, 1, 0.5, 0]")
  let short2 = @audio.Adsr(attack=0.05, decay=0.05, sustain=0.5, release=0.1)
  let pts2 = [0.0, 0.025, 0.05, 0.1, 0.15].map(t => {
    round_dp(short2.value_at(t, 0.15), 3)
  })
  debug_inspect(pts2, content="[0, 0.5, 1, 0.5, 0]")
}

///|
test "synth waveforms produce expected shapes and bounds" {
  let flat = @audio.Adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)
  let sine = @audio.synth_tone(
    @audio.Tone(Sine, freq=1.0, duration=1.0, adsr=flat, gain=1.0),
    rate=8,
  )
  debug_inspect(
    sine.map(s => round_dp(s.to_double(), 3)),
    content="<FixedArray: [0, 0.707, 1, 0.707, 0, -0.707, -1, -0.707]>",
  )
  let sq = @audio.synth_tone(
    @audio.Tone(Square, freq=1.0, duration=1.0, adsr=flat, gain=1.0, duty=0.25),
    rate=8,
  )
  debug_inspect(
    sq.map(s => round_dp(s.to_double(), 1)),
    content="<FixedArray: [1, 1, -1, -1, -1, -1, -1, -1]>",
  )
  let tri = @audio.synth_tone(
    @audio.Tone(Triangle, freq=1.0, duration=1.0, adsr=flat, gain=1.0),
    rate=8,
  )
  debug_inspect(
    tri.map(s => round_dp(s.to_double(), 2)),
    content="<FixedArray: [0, 0.5, 1, 0.5, 0, -0.5, -1, -0.5]>",
  )
  let saw = @audio.synth_tone(
    @audio.Tone(Saw, freq=1.0, duration=1.0, adsr=flat, gain=1.0),
    rate=4,
  )
  debug_inspect(
    saw.map(s => round_dp(s.to_double(), 2)),
    content="<FixedArray: [-1, -0.5, 0, 0.5]>",
  )
}

///|
test "synth noise is deterministic and filters shape spectrum" {
  let flat = @audio.Adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)
  let n1 = @audio.synth_tone(
    @audio.Tone(Noise, duration=0.1, adsr=flat, gain=1.0, seed=42UL),
    rate=1000,
  )
  let n2 = @audio.synth_tone(
    @audio.Tone(Noise, duration=0.1, adsr=flat, gain=1.0, seed=42UL),
    rate=1000,
  )
  let n3 = @audio.synth_tone(
    @audio.Tone(Noise, duration=0.1, adsr=flat, gain=1.0, seed=99UL),
    rate=1000,
  )
  assert_eq(n1, n2)
  assert_true(n1 != n3)
  let lp = @audio.synth_tone(
    @audio.Tone(
      Noise,
      duration=0.1,
      adsr=flat,
      gain=1.0,
      lowpass=60.0,
      seed=42UL,
    ),
    rate=1000,
  )
  let diff_energy = (buf : FixedArray[Float]) => {
    let mut s = 0.0
    for i in 1..<buf.length() {
      let d = buf[i].to_double() - buf[i - 1].to_double()
      s += d * d
    }
    s / buf.length().to_double()
  }
  // Lowpass filtering must substantially reduce high-frequency sample-to-sample jumps.
  assert_true(diff_energy(lp) < diff_energy(n1) * 0.25)
}

///|
test "pitch sweep changes zero-crossing rate from first half to second half" {
  let flat = @audio.Adsr(attack=0.0, decay=0.0, sustain=1.0, release=0.0)
  let up = @audio.synth_tone(
    @audio.Tone(
      Sine,
      freq=200.0,
      end_freq=1200.0,
      curve=Exp,
      duration=0.2,
      adsr=flat,
      gain=1.0,
    ),
    rate=16000,
  )
  let crossings = (buf : FixedArray[Float], start : Int32, end : Int32) => {
    let mut c = 0
    for i in (start + 1)..<end {
      if (buf[i - 1] <= 0.0 && buf[i] > 0.0) ||
        (buf[i - 1] >= 0.0 && buf[i] < 0.0) {
        c += 1
      }
    }
    c
  }
  let mid = up.length() / 2
  let c1 = crossings(up, 0, mid)
  let c2 = crossings(up, mid, up.length())
  assert_true(c2 > c1 * 2)
}

///|
test "synth layering, mix, to_mono, normalized, pan_gains, midi_to_freq" {
  let pcm = @audio.synth(
    [
      (0.0, @audio.Tone(Sine, freq=440.0, duration=0.05, gain=0.5)),
      (0.05, @audio.Tone(Triangle, freq=660.0, duration=0.05, gain=0.5)),
    ],
    rate=1000,
  )
  debug_inspect(pcm.info(), content="{ rate: 1000, channels: 1, frames: 100 }")
  assert_true(pcm.peak() > 0.3 && pcm.peak() <= 1.0)
  let norm = pcm.normalized(target=0.9)
  inspect(round_dp(norm.peak(), 2), content="0.9")

  let stereo : @audio.Pcm = {
    samples: [
      Float::from_double(1.0),
      Float::from_double(0.0),
      Float::from_double(-0.5),
      Float::from_double(0.5),
    ],
    rate: 44100,
    channels: 2,
  }
  let mono = stereo.to_mono()
  debug_inspect(mono.info(), content="{ rate: 44100, channels: 1, frames: 2 }")
  debug_inspect(
    mono.samples.map(s => round_dp(s.to_double(), 2)),
    content="<FixedArray: [0.5, 0]>",
  )

  let (l0, r0) = @audio.pan_gains(-1.0)
  let (lc, rc) = @audio.pan_gains(0.0)
  let (l1, r1) = @audio.pan_gains(1.0)
  debug_inspect(
    [
      round_dp(l0, 3),
      round_dp(r0, 3),
      round_dp(lc, 3),
      round_dp(rc, 3),
      round_dp(l1, 3),
      round_dp(r1, 3),
    ],
    content="[1, 0, 0.707, 0.707, 0, 1]",
  )
  inspect(round_dp(@audio.midi_to_freq(69.0), 2), content="440")
  inspect(round_dp(@audio.midi_to_freq(81.0), 2), content="880")
}
