///|
/// One character's image in a font atlas. Pixel units, `y` down (as in the
/// BMFont format).
#derive(Debug, Eq)
pub(all) struct Glyph {
  /// The glyph's rectangle in its page texture (origin top-left).
  rect : @math.Rect
  /// Where to draw `rect` relative to the pen: `x` from the pen, `y` from the
  /// top of the line.
  offset : @math.Vec2
  /// How far the pen moves after this glyph.
  advance : Double
  /// Which page (texture) holds the glyph.
  page : Int32
}

///|
/// A bitmap font: glyph metrics plus the names of its page textures. Loaded
/// from BMFont files (`parse_bmfont`) or generated at runtime (e.g. from a
/// system font in the browser).
pub struct Font {
  /// Pixels from one line's top to the next.
  line_height : Double
  /// Pixels from a line's top down to the baseline.
  base : Double
  /// Page texture size in pixels.
  page_size : @math.Size
  /// Page image file names (BMFont `page file=…`), by page id.
  pages : Array[String]
  priv glyphs : Map[Int32, Glyph]
  priv kerning : Map[(Int32, Int32), Double]
}

///|
pub fn Font::Font(
  line_height~ : Double,
  base~ : Double,
  page_size~ : @math.Size,
  pages~ : Array[String] = [],
) -> Font {
  { line_height, base, page_size, pages, glyphs: Map([]), kerning: Map([]), }
}

///|
pub fn Font::add_glyph(self : Font, ch : Char, g : Glyph) -> Unit {
  self.glyphs[ch.to_int()] = g
}

///|
/// Extra spacing between a pair of characters (usually negative).
pub fn Font::add_kerning(
  self : Font,
  first : Char,
  second : Char,
  amount : Double,
) -> Unit {
  self.kerning[(first.to_int(), second.to_int())] = amount
}

///|
pub fn Font::glyph(self : Font, ch : Char) -> Glyph? {
  self.glyphs.get(ch.to_int())
}

///|
pub fn Font::kerning(self : Font, first : Char, second : Char) -> Double {
  self.kerning.get((first.to_int(), second.to_int())).unwrap_or(0.0)
}

///|
pub fn Font::glyph_count(self : Font) -> Int32 {
  self.glyphs.length()
}
