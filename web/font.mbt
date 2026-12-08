///|
/// Printable ASCII, the default character set for `system_font`.
pub let ascii : String = String::from_array(
  (32).until(127).map(i => Int32::unsafe_to_char(i)).collect(),
)

///|
/// A font made at runtime from a font the browser already has (like
/// cocos2d-x `Label::createWithSystemFont`): `family` is a CSS font family
/// list, `size` the text height in world units. Glyphs are rendered at
/// `size × resolution` pixels so text stays crisp when the camera zooms in.
/// Only `chars` are available (default: printable ASCII).
pub fn WebGpu::system_font(
  self : WebGpu,
  family~ : String = "system-ui, sans-serif",
  size~ : Double = 16.0,
  weight~ : String = "normal",
  resolution~ : Double = 3.0,
  chars~ : String = ascii,
) -> @text.FontFace {
  let h = self.textures.insert({ width: 0, height: 0, })
  // Retry at lower resolutions if the atlas wouldn't fit in a texture.
  let mut res = if resolution.is_nan() || resolution < 1.0 {
    1.0
  } else {
    resolution
  }
  let mut m = js_system_font(
    self.gl,
    h.index(),
    "\{weight} \{size * res}px \{family}",
    chars,
  )
  while m.length() == 0 && res > 1.0 {
    res = if res / 2.0 < 1.0 { 1.0 } else { res / 2.0 }
    m = js_system_font(
      self.gl,
      h.index(),
      "\{weight} \{size * res}px \{family}",
      chars,
    )
  }
  if m.length() < 4 {
    js_log(
      "cocos2d.mbt: font atlas for \"\{family}\" is too large; text won't show",
    )
    return @text.FontFace::new(
      @text.Font::new(line_height=size, base=size, page_size=@math.Size(1, 1)),
      [h],
    )
  }
  let page_size = @math.Size(m[2], m[3])
  ignore(
    self.textures.replace(h, { width: m[2].to_int(), height: m[3].to_int(), }),
  )
  let font = @text.Font::new(line_height=m[0], base=m[1], page_size~)
  for i = 4; i + 7 < m.length(); i = i + 8 {
    font.add_glyph(Int32::unsafe_to_char(m[i].to_int()), {
      rect: @math.Rect(m[i + 1], m[i + 2], m[i + 3], m[i + 4]),
      offset: @math.Vec2(m[i + 5], m[i + 6]),
      advance: m[i + 7],
      page: 0,
    })
  }
  @text.FontFace::new(font, [h], scale=1.0 / res)
}
