// Pure MoonBit RIFF/WAVE parser and encoder (PCM 8/16/24/32-bit, IEEE float 32/64-bit,
// and WAVE_FORMAT_EXTENSIBLE wrappers).

///|
fn u16_le(data : Bytes, off : Int32) -> Int32 {
  data[off].to_int() | (data[off + 1].to_int() << 8)
}

///|
fn i16_le(data : Bytes, off : Int32) -> Int32 {
  let u = u16_le(data, off)
  if u >= 0x8000 {
    u - 0x10000
  } else {
    u
  }
}

///|
fn u32_le(data : Bytes, off : Int32) -> UInt32 {
  data[off].to_uint() |
  (data[off + 1].to_uint() << 8) |
  (data[off + 2].to_uint() << 16) |
  (data[off + 3].to_uint() << 24)
}

///|
fn u64_le(data : Bytes, off : Int32) -> UInt64 {
  let lo = u32_le(data, off).to_uint64()
  let hi = u32_le(data, off + 4).to_uint64()
  lo | (hi << 32)
}

///|
fn tag_eq(
  data : Bytes,
  off : Int32,
  a : Byte,
  b : Byte,
  c : Byte,
  d : Byte,
) -> Bool {
  data[off] == a &&
  data[off + 1] == b &&
  data[off + 2] == c &&
  data[off + 3] == d
}

///|
/// Trailing 12 bytes of the standard KSDATAFORMAT_SUBTYPE_* GUIDs:
/// `00 00 10 00 80 00 00 AA 00 38 9B 71`.
let extensible_guid_tail : FixedArray[Byte] = [
  b'\x00', b'\x00', b'\x10', b'\x00', b'\x80', b'\x00', b'\x00', b'\xAA', b'\x00',
  b'\x38', b'\x9B', b'\x71',
]

///|
fn match_extensible_subformat(data : Bytes, off : Int32) -> Int32 {
  for i in 0..<12 {
    if data[off + 4 + i] != extensible_guid_tail[i] {
      return -1
    }
  }
  let code = u32_le(data, off)
  if code == 1U {
    1
  } else if code == 3U {
    3
  } else {
    -1
  }
}

///|
/// Parse a WAV file (`Bytes`) into normalized interleaved float32 `Pcm`.
/// Supports PCM (8/16/24/32-bit), IEEE float (32/64-bit), and
/// `WAVE_FORMAT_EXTENSIBLE` wrappers. Skips unknown metadata chunks.
pub fn parse_wav(data : Bytes) -> Pcm raise AudioError {
  let len = data.length()
  if len < 12 {
    raise InvalidWav("file shorter than 12-byte RIFF header")
  }
  if !tag_eq(data, 0, b'R', b'I', b'F', b'F') {
    raise InvalidWav("missing RIFF header")
  }
  let riff_size_u = u32_le(data, 4)
  if riff_size_u < 4U {
    raise InvalidWav("RIFF container size too small")
  }
  if riff_size_u > 0x7fffffffU {
    raise InvalidWav("RIFF container size exceeds 2 GiB")
  }
  let riff_size = riff_size_u.reinterpret_as_int()
  if riff_size > len - 8 {
    raise InvalidWav("truncated RIFF container")
  }
  let riff_end = 8 + riff_size
  if !tag_eq(data, 8, b'W', b'A', b'V', b'E') {
    raise InvalidWav("missing WAVE signature")
  }
  let mut has_fmt = false
  let mut fmt_tag : Int32 = 0
  let mut channels : Int32 = 0
  let mut rate : Int32 = 0
  let mut block_align : Int32 = 0
  let mut bits_per_sample : Int32 = 0
  let mut data_off : Int32 = -1
  let mut data_len : Int32 = 0
  let mut pos : Int32 = 12
  while pos + 8 <= riff_end {
    let chunk_size_u = u32_le(data, pos + 4)
    if chunk_size_u > 0x7fffffffU {
      raise InvalidWav("chunk size exceeds 2 GiB")
    }
    let chunk_size = chunk_size_u.reinterpret_as_int()
    let body = pos + 8
    if chunk_size > riff_end - body {
      raise InvalidWav("truncated chunk at offset \{pos}")
    }
    if tag_eq(data, pos, b'f', b'm', b't', b' ') {
      if chunk_size < 16 {
        raise InvalidWav("fmt chunk too short (\{chunk_size} bytes)")
      }
      let raw_tag = u16_le(data, body)
      channels = u16_le(data, body + 2)
      let rate_u = u32_le(data, body + 4)
      if rate_u == 0U || rate_u > 0x7fffffffU {
        raise InvalidWav("invalid sample rate")
      }
      rate = rate_u.reinterpret_as_int()
      block_align = u16_le(data, body + 12)
      bits_per_sample = u16_le(data, body + 14)
      if raw_tag == 0xFFFE {
        if chunk_size < 40 {
          raise InvalidWav("WAVE_FORMAT_EXTENSIBLE fmt chunk too short")
        }
        let sub = match_extensible_subformat(data, body + 24)
        if sub < 0 {
          raise UnsupportedFormat(
            "unsupported WAVE_FORMAT_EXTENSIBLE subformat",
          )
        }
        fmt_tag = sub
      } else {
        fmt_tag = raw_tag
      }
      has_fmt = true
    } else if tag_eq(data, pos, b'd', b'a', b't', b'a') {
      data_off = body
      data_len = chunk_size
    }
    // RIFF chunks are padded to an even byte boundary (avoid Int32 overflow).
    let end = body + chunk_size
    let pad = chunk_size & 1
    pos = if pad > riff_end - end { riff_end } else { end + pad }
  }
  if !has_fmt {
    raise InvalidWav("missing fmt chunk")
  }
  if data_off < 0 {
    raise InvalidWav("missing data chunk")
  }
  if channels <= 0 || channels > 8 {
    raise UnsupportedFormat("unsupported channel count: \{channels}")
  }
  let bytes_per_sample = match (fmt_tag, bits_per_sample) {
    (1, 8) => 1
    (1, 16) => 2
    (1, 24) => 3
    (1, 32) => 4
    (3, 32) => 4
    (3, 64) => 8
    _ =>
      raise UnsupportedFormat(
        "format tag \{fmt_tag} with \{bits_per_sample}-bit samples",
      )
  }
  let expected_align = channels * bytes_per_sample
  if block_align != 0 && block_align != expected_align {
    raise InvalidWav(
      "block_align \{block_align} does not match \{channels}ch × \{bytes_per_sample}B",
    )
  }
  if data_len % expected_align != 0 {
    raise InvalidWav(
      "data chunk size \{data_len} is not a multiple of frame size \{expected_align}",
    )
  }
  let total_samples = data_len / bytes_per_sample
  let samples = FixedArray::makei(total_samples, i => {
    let off = data_off + i * bytes_per_sample
    let v : Double = match (fmt_tag, bits_per_sample) {
      (1, 8) => (data[off].to_int() - 128).to_double() / 128.0
      (1, 16) => i16_le(data, off).to_double() / 32768.0
      (1, 24) => {
        let u = data[off].to_int() |
          (data[off + 1].to_int() << 8) |
          (data[off + 2].to_int() << 16)
        let s = if (u & 0x800000) != 0 { u - 0x1000000 } else { u }
        s.to_double() / 8388608.0
      }
      (1, 32) =>
        u32_le(data, off).reinterpret_as_int().to_double() / 2147483648.0
      (3, 32) => Float::reinterpret_from_uint(u32_le(data, off)).to_double()
      (3, 64) => UInt64::reinterpret_as_double(u64_le(data, off))
      _ => 0.0
    }
    Float::from_double(v)
  })
  { samples, rate, channels, }
}

///|
fn write_u16_le(buf : FixedArray[Byte], off : Int32, v : Int32) -> Unit {
  buf[off] = (v & 0xff).to_byte()
  buf[off + 1] = ((v >> 8) & 0xff).to_byte()
}

///|
fn write_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off] = (v & 0xffU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xffU).to_byte()
  buf[off + 2] = ((v >> 16) & 0xffU).to_byte()
  buf[off + 3] = ((v >> 24) & 0xffU).to_byte()
}

///|
fn write_tag(
  buf : FixedArray[Byte],
  off : Int32,
  a : Byte,
  b : Byte,
  c : Byte,
  d : Byte,
) -> Unit {
  buf[off] = a
  buf[off + 1] = b
  buf[off + 2] = c
  buf[off + 3] = d
}

///|
/// Encode `Pcm` as a standard 16-bit signed little-endian PCM WAV file.
pub fn encode_wav_pcm16(pcm : Pcm) -> Bytes raise AudioError {
  if pcm.rate <= 0 || pcm.channels <= 0 || pcm.channels > 8 {
    raise InvalidParams("invalid rate \{pcm.rate} or channels \{pcm.channels}")
  }
  if pcm.samples.length() % pcm.channels != 0 {
    raise InvalidParams("sample count is not a multiple of channel count")
  }
  let data_bytes = pcm.samples.length() * 2
  let total = 44 + data_bytes
  let buf = FixedArray::make(total, b'\x00')
  write_tag(buf, 0, b'R', b'I', b'F', b'F')
  write_u32_le(buf, 4, (total - 8).reinterpret_as_uint())
  write_tag(buf, 8, b'W', b'A', b'V', b'E')
  write_tag(buf, 12, b'f', b'm', b't', b' ')
  write_u32_le(buf, 16, 16U)
  write_u16_le(buf, 20, 1) // PCM
  write_u16_le(buf, 22, pcm.channels)
  write_u32_le(buf, 24, pcm.rate.reinterpret_as_uint())
  let block_align = pcm.channels * 2
  write_u32_le(buf, 28, (pcm.rate * block_align).reinterpret_as_uint())
  write_u16_le(buf, 32, block_align)
  write_u16_le(buf, 34, 16)
  write_tag(buf, 36, b'd', b'a', b't', b'a')
  write_u32_le(buf, 40, data_bytes.reinterpret_as_uint())
  for i, s in pcm.samples {
    let clamped = s.to_double().clamp(min=-1.0, max=1.0)
    let scaled = @libm.round(clamped * 32767.0)
      .to_int()
      .clamp(min=-32768, max=32767)
    write_u16_le(buf, 44 + i * 2, scaled)
  }
  Bytes::from_array(buf)
}

///|
/// Encode `Pcm` as a 32-bit IEEE float WAV file.
pub fn encode_wav_f32(pcm : Pcm) -> Bytes raise AudioError {
  if pcm.rate <= 0 || pcm.channels <= 0 || pcm.channels > 8 {
    raise InvalidParams("invalid rate \{pcm.rate} or channels \{pcm.channels}")
  }
  if pcm.samples.length() % pcm.channels != 0 {
    raise InvalidParams("sample count is not a multiple of channel count")
  }
  let data_bytes = pcm.samples.length() * 4
  let total = 44 + data_bytes
  let buf = FixedArray::make(total, b'\x00')
  write_tag(buf, 0, b'R', b'I', b'F', b'F')
  write_u32_le(buf, 4, (total - 8).reinterpret_as_uint())
  write_tag(buf, 8, b'W', b'A', b'V', b'E')
  write_tag(buf, 12, b'f', b'm', b't', b' ')
  write_u32_le(buf, 16, 16U)
  write_u16_le(buf, 20, 3) // IEEE float
  write_u16_le(buf, 22, pcm.channels)
  write_u32_le(buf, 24, pcm.rate.reinterpret_as_uint())
  let block_align = pcm.channels * 4
  write_u32_le(buf, 28, (pcm.rate * block_align).reinterpret_as_uint())
  write_u16_le(buf, 32, block_align)
  write_u16_le(buf, 34, 32)
  write_tag(buf, 36, b'd', b'a', b't', b'a')
  write_u32_le(buf, 40, data_bytes.reinterpret_as_uint())
  for i, s in pcm.samples {
    write_u32_le(buf, 44 + i * 4, s.reinterpret_as_uint())
  }
  Bytes::from_array(buf)
}
