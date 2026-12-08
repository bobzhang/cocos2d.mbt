///|
/// Where `pack` put each rectangle.
#derive(Debug, Eq)
pub(all) struct Packing {
  width : Int32
  height : Int32
  /// Top-left corner of each input, in input order.
  positions : Array[(Int32, Int32)]
}

///|
/// Pack rectangles into rows ("shelves"), tallest first, at most
/// `max_width` wide, `padding` pixels apart (and from the edges). Fast and
/// good enough for runtime atlases of similar-sized images.
pub fn pack(
  sizes : ArrayView[(Int32, Int32)],
  max_width~ : Int32 = 1024,
  padding~ : Int32 = 2,
) -> Packing {
  if sizes.is_empty() {
    return { width: 0, height: 0, positions: [], }
  }
  let padding = if padding < 0 { 0 } else { padding }
  let order = Array::makei(sizes.length(), i => i)
  order.sort_by_key(i => (-sizes[i].1, -sizes[i].0, i))
  let positions = Array::make(sizes.length(), (0, 0))
  let mut x = padding
  let mut y = padding
  let mut row_h = 0
  let mut width = 0
  for i in order {
    let (w, h) = sizes[i]
    if x + w + padding > max_width && x > padding {
      x = padding
      y += row_h + padding
      row_h = 0
    }
    positions[i] = (x, y)
    x += w + padding
    if h > row_h {
      row_h = h
    }
    if x > width {
      width = x
    }
  }
  { width, height: y + row_h + padding, positions, }
}

///|
/// Combine RGBA8 images (`name`, `width`, `height`, `pixels`) into one atlas
/// texture: returns its pixels and the `Atlas` describing it. Raises
/// `BadFrame` for an empty image or one with too few bytes. Each image's
/// edge pixels are repeated into the padding around it ("extrusion"), so
/// linear filtering never blends in a neighbour.
pub fn compose(
  images : ArrayView[(String, Int32, Int32, Bytes)],
  max_width~ : Int32 = 1024,
  padding~ : Int32 = 2,
) -> (Bytes, Atlas) raise AtlasError {
  for im in images {
    let (name, w, h, px) = im
    if w <= 0 || h <= 0 {
      raise BadFrame(name~, "size must be positive, got \{w}x\{h}")
    }
    if px.length() < w * h * 4 {
      raise BadFrame(
        name~,
        "needs \{w * h * 4} bytes of RGBA, got \{px.length()}",
      )
    }
  }
  let padding = if padding < 0 { 0 } else { padding }
  let p = pack(images.map(im => (im.1, im.2)), max_width~, padding~)
  let out = FixedArray::make(p.width * p.height * 4, b'\x00')
  let extrude = if padding >= 2 { 1 } else { 0 }
  for i, im in images {
    let (_, w, h, px) = im
    let (x0, y0) = p.positions[i]
    for dy in -extrude..<(h + extrude) {
      let sy = dy.clamp(min=0, max=h - 1)
      for dx in -extrude..<(w + extrude) {
        let sx = dx.clamp(min=0, max=w - 1)
        let src = (sy * w + sx) * 4
        let dst = ((y0 + dy) * p.width + (x0 + dx)) * 4
        for c in 0..<4 {
          out[dst + c] = px[src + c]
        }
      }
    }
  }
  let atlas = Atlas::new(
    size=@math.Size(p.width.to_double(), p.height.to_double()),
  )
  for i, im in images {
    let (x, y) = p.positions[i]
    let rect = @math.Rect(
      x.to_double(),
      y.to_double(),
      im.1.to_double(),
      im.2.to_double(),
    )
    atlas.add(im.0, {
      rect,
      rotated: false,
      offset: @math.zero,
      source_size: rect.size,
    })
  }
  (Bytes::from_array(out[:]), atlas)
}
