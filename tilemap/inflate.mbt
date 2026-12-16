// Pure MoonBit Base64 (RFC 4648) and DEFLATE / zlib / gzip (RFC 1951 / 1950 / 1952)
// decoders for Tiled base64 tile layers.

///|
fn b64_val(c : UInt16) -> Int32 {
  if c >= 'A' && c <= 'Z' {
    c.to_int() - 'A'.to_int()
  } else if c >= 'a' && c <= 'z' {
    c.to_int() - 'a'.to_int() + 26
  } else if c >= '0' && c <= '9' {
    c.to_int() - '0'.to_int() + 52
  } else if c == '+' {
    62
  } else if c == '/' {
    63
  } else {
    -1
  }
}

///|
/// Decode a standard Base64 string (RFC 4648), ignoring ASCII whitespace.
fn decode_base64(src : String) -> Bytes raise MapError {
  let out : Array[Byte] = []
  let mut buf = 0
  let mut count = 0
  let mut pad = 0
  for i in 0..<src.length() {
    let c = src.code_unit_at(i)
    if c == ' ' || c == '\n' || c == '\r' || c == '\t' {
      continue
    }
    if c == '=' {
      pad += 1
      if pad > 2 {
        raise BadMap("invalid base64 padding")
      }
      continue
    }
    if pad > 0 {
      raise BadMap("unexpected base64 data after padding")
    }
    let v = b64_val(c)
    if v < 0 {
      raise BadMap("invalid base64 character")
    }
    buf = (buf << 6) | v
    count += 1
    if count == 4 {
      out.push(((buf >> 16) & 0xFF).to_byte())
      out.push(((buf >> 8) & 0xFF).to_byte())
      out.push((buf & 0xFF).to_byte())
      buf = 0
      count = 0
    }
  }
  if pad > 0 {
    if count + pad != 4 || count < 2 {
      raise BadMap("invalid base64 length with padding")
    }
    if count == 2 {
      out.push(((buf >> 4) & 0xFF).to_byte())
    } else if count == 3 {
      out.push(((buf >> 10) & 0xFF).to_byte())
      out.push(((buf >> 2) & 0xFF).to_byte())
    }
  } else if count == 1 {
    raise BadMap("truncated base64 input")
  } else if count == 2 {
    out.push(((buf >> 4) & 0xFF).to_byte())
  } else if count == 3 {
    out.push(((buf >> 10) & 0xFF).to_byte())
    out.push(((buf >> 2) & 0xFF).to_byte())
  }
  Bytes::from_array(out)
}

///|
priv struct BitReader {
  data : Bytes
  mut pos : Int32
  mut bit_buf : UInt32
  mut bit_count : Int32
}

///|
fn BitReader::new(data : Bytes, start~ : Int32 = 0) -> BitReader {
  { data, pos: start, bit_buf: 0U, bit_count: 0, }
}

///|
fn BitReader::read_bits(self : BitReader, n : Int32) -> Int32 raise MapError {
  while self.bit_count < n {
    if self.pos >= self.data.length() {
      raise BadMap("unexpected end of deflate stream")
    }
    let b = self.data[self.pos].to_int().reinterpret_as_uint()
    self.pos += 1
    self.bit_buf = self.bit_buf | (b << self.bit_count)
    self.bit_count += 8
  }
  let mask = (1U << n) - 1U
  let val = (self.bit_buf & mask).reinterpret_as_int()
  self.bit_buf = self.bit_buf >> n
  self.bit_count -= n
  val
}

///|
fn BitReader::align_byte(self : BitReader) -> Unit {
  let drop = self.bit_count & 7
  self.bit_buf = self.bit_buf >> drop
  self.bit_count -= drop
  while self.bit_count >= 8 {
    self.pos -= 1
    self.bit_count -= 8
  }
  self.bit_buf = 0U
}

///|
fn BitReader::read_byte(self : BitReader) -> Int32 raise MapError {
  if self.pos >= self.data.length() {
    raise BadMap("unexpected end of compressed stream")
  }
  let b = self.data[self.pos].to_int()
  self.pos += 1
  b
}

///|
fn BitReader::read_u16_le(self : BitReader) -> Int32 raise MapError {
  let lo = self.read_byte()
  let hi = self.read_byte()
  lo | (hi << 8)
}

///|
fn BitReader::read_u32_le(self : BitReader) -> UInt32 raise MapError {
  let b0 = self.read_byte().reinterpret_as_uint()
  let b1 = self.read_byte().reinterpret_as_uint()
  let b2 = self.read_byte().reinterpret_as_uint()
  let b3 = self.read_byte().reinterpret_as_uint()
  b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
}

///|
fn BitReader::read_u32_be(self : BitReader) -> UInt32 raise MapError {
  let b0 = self.read_byte().reinterpret_as_uint()
  let b1 = self.read_byte().reinterpret_as_uint()
  let b2 = self.read_byte().reinterpret_as_uint()
  let b3 = self.read_byte().reinterpret_as_uint()
  (b0 << 24) | (b1 << 16) | (b2 << 8) | b3
}

///|
const MAX_HUFF_BITS : Int32 = 15

///|
priv struct HuffTable {
  counts : FixedArray[Int32]
  symbols : FixedArray[Int32]
}

///|
/// Build a canonical Huffman table from symbol code lengths (RFC 1951 §3.2.2).
fn HuffTable::from_lengths(
  lengths : Array[Int32],
  allow_incomplete~ : Bool = false,
) -> HuffTable raise MapError {
  let counts = FixedArray::make(MAX_HUFF_BITS + 1, 0)
  let mut non_zero = 0
  for len in lengths {
    if len < 0 || len > MAX_HUFF_BITS {
      raise BadMap("invalid deflate code length")
    }
    counts[len] += 1
    if len > 0 {
      non_zero += 1
    }
  }
  // Check for oversubscribed (or incomplete) code lengths.
  if non_zero > 0 {
    let mut left = 1
    for len in 1..<=MAX_HUFF_BITS {
      left = (left << 1) - counts[len]
      if left < 0 {
        raise BadMap("oversubscribed deflate huffman tree")
      }
    }
    // An incomplete tree is only valid when there is a single symbol
    // (or when explicitly permitted for single-code distance tables).
    if left > 0 && !(allow_incomplete && non_zero <= 1) {
      raise BadMap("incomplete deflate huffman tree")
    }
  }
  let offsets = FixedArray::make(MAX_HUFF_BITS + 1, 0)
  for len in 1..<MAX_HUFF_BITS {
    offsets[len + 1] = offsets[len] + counts[len]
  }
  let symbols = FixedArray::make(non_zero, 0)
  for sym, len in lengths {
    if len > 0 {
      symbols[offsets[len]] = sym
      offsets[len] += 1
    }
  }
  { counts, symbols, }
}

///|
fn HuffTable::decode(
  self : HuffTable,
  reader : BitReader,
) -> Int32 raise MapError {
  let mut code = 0
  let mut first = 0
  let mut index = 0
  for len in 1..<=MAX_HUFF_BITS {
    code = (code << 1) | reader.read_bits(1)
    let count = self.counts[len]
    if code - count < first {
      return self.symbols[index + (code - first)]
    }
    index += count
    first = (first + count) << 1
  }
  raise BadMap("invalid deflate huffman symbol")
}

///|
let len_base : FixedArray[Int32] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
  99, 115, 131, 163, 195, 227, 258,
]

///|
let len_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5,
  5, 0,
]

///|
let dist_base : FixedArray[Int32] = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
  1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]

///|
let dist_extra : FixedArray[Int32] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11,
  12, 12, 13, 13,
]

///|
let cl_order : FixedArray[Int32] = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

///|
fn fixed_tables() -> (HuffTable, HuffTable) raise MapError {
  let lit_lens = Array::make(288, 0)
  for i in 0..<144 {
    lit_lens[i] = 8
  }
  for i in 144..<256 {
    lit_lens[i] = 9
  }
  for i in 256..<280 {
    lit_lens[i] = 7
  }
  for i in 280..<288 {
    lit_lens[i] = 8
  }
  let dist_lens = Array::make(32, 5)
  (HuffTable::from_lengths(lit_lens), HuffTable::from_lengths(dist_lens))
}

///|
fn dynamic_tables(reader : BitReader) -> (HuffTable, HuffTable) raise MapError {
  let hlit = reader.read_bits(5) + 257
  let hdist = reader.read_bits(5) + 1
  let hclen = reader.read_bits(4) + 4
  if hlit > 286 || hdist > 30 {
    raise BadMap("invalid deflate dynamic header")
  }
  let cl_lens = Array::make(19, 0)
  for i in 0..<hclen {
    cl_lens[cl_order[i]] = reader.read_bits(3)
  }
  let cl_table = HuffTable::from_lengths(cl_lens, allow_incomplete=true)
  let total = hlit + hdist
  let all_lens = Array::make(total, 0)
  let mut i = 0
  while i < total {
    let sym = cl_table.decode(reader)
    if sym < 16 {
      all_lens[i] = sym
      i += 1
    } else if sym == 16 {
      if i == 0 {
        raise BadMap("deflate repeat code with no previous length")
      }
      let prev = all_lens[i - 1]
      let rep = reader.read_bits(2) + 3
      if i + rep > total {
        raise BadMap("deflate code length repeat overflows table")
      }
      for _ in 0..<rep {
        all_lens[i] = prev
        i += 1
      }
    } else if sym == 17 {
      let rep = reader.read_bits(3) + 3
      if i + rep > total {
        raise BadMap("deflate zero repeat overflows table")
      }
      i += rep
    } else if sym == 18 {
      let rep = reader.read_bits(7) + 11
      if i + rep > total {
        raise BadMap("deflate zero repeat overflows table")
      }
      i += rep
    } else {
      raise BadMap("invalid deflate code-length symbol")
    }
  }
  if all_lens[256] == 0 {
    raise BadMap("deflate dynamic block missing end-of-block symbol")
  }
  let lit_lens = all_lens[:hlit].to_owned()
  let dist_lens = all_lens[hlit:].to_owned()
  (
    HuffTable::from_lengths(lit_lens, allow_incomplete=true),
    HuffTable::from_lengths(dist_lens, allow_incomplete=true),
  )
}

///|
fn inflate_block(
  reader : BitReader,
  lit_table : HuffTable,
  dist_table : HuffTable,
  out : Array[Byte],
  max_output : Int32,
) -> Unit raise MapError {
  for ;; {
    let sym = lit_table.decode(reader)
    if sym < 256 {
      if out.length() >= max_output {
        raise BadMap("decompressed data exceeds limit")
      }
      out.push(sym.to_byte())
    } else if sym == 256 {
      return
    } else if sym <= 285 {
      let idx = sym - 257
      let length = len_base[idx] +
        (if len_extra[idx] > 0 { reader.read_bits(len_extra[idx]) } else { 0 })
      let dsym = dist_table.decode(reader)
      if dsym >= 30 {
        raise BadMap("invalid deflate distance symbol")
      }
      let dist = dist_base[dsym] +
        (if dist_extra[dsym] > 0 {
          reader.read_bits(dist_extra[dsym])
        } else {
          0
        })
      if dist <= 0 || dist > out.length() {
        raise BadMap("deflate back-reference beyond output start")
      }
      if length > max_output - out.length() {
        raise BadMap("decompressed data exceeds limit")
      }
      for _ in 0..<length {
        out.push(out[out.length() - dist])
      }
    } else {
      raise BadMap("invalid deflate literal/length symbol")
    }
  }
}

///|
/// Inflate a raw RFC 1951 DEFLATE stream from `reader`, appending to `out`.
fn inflate_reader(
  reader : BitReader,
  out : Array[Byte],
  max_output : Int32,
) -> Unit raise MapError {
  let mut done = false
  while !done {
    let bfinal = reader.read_bits(1)
    let btype = reader.read_bits(2)
    match btype {
      0 => {
        // Stored (uncompressed) block.
        reader.align_byte()
        let len = reader.read_u16_le()
        let nlen = reader.read_u16_le()
        if (len ^ nlen) != 0xFFFF {
          raise BadMap("invalid stored deflate block length")
        }
        if len > max_output - out.length() {
          raise BadMap("decompressed data exceeds limit")
        }
        if len > reader.data.length() - reader.pos {
          raise BadMap("unexpected end of stored deflate block")
        }
        for _ in 0..<len {
          out.push(reader.data[reader.pos])
          reader.pos += 1
        }
      }
      1 => {
        let (lt, dt) = fixed_tables()
        inflate_block(reader, lt, dt, out, max_output)
      }
      2 => {
        let (lt, dt) = dynamic_tables(reader)
        inflate_block(reader, lt, dt, out, max_output)
      }
      _ => raise BadMap("invalid deflate block type")
    }
    if bfinal == 1 {
      done = true
    }
  }
}

///|
/// Adler-32 checksum (RFC 1950).
fn adler32(data : Array[Byte]) -> UInt32 {
  let mut s1 = 1U
  let mut s2 = 0U
  for b in data {
    s1 = (s1 + b.to_int().reinterpret_as_uint()) % 65521U
    s2 = (s2 + s1) % 65521U
  }
  (s2 << 16) | s1
}

///|
/// IEEE 802.3 CRC-32 checksum (RFC 1952).
fn crc32(data : Array[Byte]) -> UInt32 {
  let mut crc = 0xFFFFFFFFU
  for b in data {
    crc = crc ^ b.to_int().reinterpret_as_uint()
    for _ in 0..<8 {
      if (crc & 1U) != 0U {
        crc = (crc >> 1) ^ 0xEDB88320U
      } else {
        crc = crc >> 1
      }
    }
  }
  crc ^ 0xFFFFFFFFU
}

///|
/// Inflate an RFC 1950 zlib stream, verifying the header and Adler-32 checksum.
fn inflate_zlib(
  data : Bytes,
  max_output~ : Int32 = 64 * 1024 * 1024,
) -> Bytes raise MapError {
  if data.length() < 6 {
    raise BadMap("truncated zlib stream")
  }
  let cmf = data[0].to_int()
  let flg = data[1].to_int()
  if (cmf & 0x0F) != 8 {
    raise BadMap("unsupported zlib compression method")
  }
  if cmf >> 4 > 7 {
    raise BadMap("invalid zlib window size")
  }
  if (cmf * 256 + flg) % 31 != 0 {
    raise BadMap("invalid zlib header checksum")
  }
  if (flg & 0x20) != 0 {
    raise BadMap("zlib preset dictionaries aren't supported")
  }
  let reader = BitReader::new(data, start=2)
  let out : Array[Byte] = []
  inflate_reader(reader, out, max_output)
  reader.align_byte()
  let expected = reader.read_u32_be()
  let actual = adler32(out)
  if expected != actual {
    raise BadMap("zlib adler32 checksum mismatch")
  }
  Bytes::from_array(out)
}

///|
/// Inflate an RFC 1952 gzip stream, verifying header flags, CRC-32 and ISIZE.
fn inflate_gzip(
  data : Bytes,
  max_output~ : Int32 = 64 * 1024 * 1024,
) -> Bytes raise MapError {
  if data.length() < 18 {
    raise BadMap("truncated gzip stream")
  }
  if data[0] != b'\x1f' || data[1] != b'\x8b' {
    raise BadMap("invalid gzip magic bytes")
  }
  if data[2] != b'\x08' {
    raise BadMap("unsupported gzip compression method")
  }
  let flg = data[3].to_int()
  if (flg & 0xE0) != 0 {
    raise BadMap("reserved gzip header flags set")
  }
  let mut pos = 10
  // FEXTRA
  if (flg & 0x04) != 0 {
    if data.length() - pos < 2 {
      raise BadMap("truncated gzip extra field")
    }
    let xlen = data[pos].to_int() | (data[pos + 1].to_int() << 8)
    pos += 2
    if xlen > data.length() - pos {
      raise BadMap("truncated gzip extra field")
    }
    pos += xlen
  }
  // FNAME
  if (flg & 0x08) != 0 {
    while pos < data.length() && data[pos] != b'\x00' {
      pos += 1
    }
    if pos >= data.length() {
      raise BadMap("unterminated gzip filename")
    }
    pos += 1
  }
  // FCOMMENT
  if (flg & 0x10) != 0 {
    while pos < data.length() && data[pos] != b'\x00' {
      pos += 1
    }
    if pos >= data.length() {
      raise BadMap("unterminated gzip comment")
    }
    pos += 1
  }
  // FHCRC
  if (flg & 0x02) != 0 {
    if pos + 2 > data.length() {
      raise BadMap("truncated gzip header crc")
    }
    pos += 2
  }
  let reader = BitReader::new(data, start=pos)
  let out : Array[Byte] = []
  inflate_reader(reader, out, max_output)
  reader.align_byte()
  let expected_crc = reader.read_u32_le()
  let expected_size = reader.read_u32_le()
  let actual_crc = crc32(out)
  if expected_crc != actual_crc {
    raise BadMap("gzip crc32 checksum mismatch")
  }
  if expected_size != out.length().reinterpret_as_uint() {
    raise BadMap("gzip size mismatch")
  }
  Bytes::from_array(out)
}
