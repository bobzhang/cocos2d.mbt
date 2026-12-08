///|
#derive(Debug, Eq)
pub(all) enum Align {
  Left
  Center
  Right
}

///|
/// A glyph placed by `Font::layout`.
#derive(Debug, Eq)
pub(all) struct PlacedGlyph {
  ch : Char
  page : Int32
  /// Source rectangle in the page texture (pixels, origin top-left).
  rect : @math.Rect
  /// Where to draw it, in layout units (font pixels × scale), y up, origin
  /// at the bottom-left of the text block.
  quad : @math.Rect
}

///|
#derive(Debug, Eq)
pub(all) struct TextLayout {
  glyphs : Array[PlacedGlyph]
  /// The block's size: widest line × number of lines.
  size : @math.Size
  /// Number of lines after wrapping.
  lines : Int32
}

///|
/// Width of `chars` at scale 1, with kerning, trailing advance included.
fn Font::measure(self : Font, chars : ArrayView[Char]) -> Double {
  for i = 0, w = 0.0, prev = (None : Char?); i < chars.length(); {
    let c = chars[i]
    let k = match prev {
      Some(p) => self.kerning(p, c)
      None => 0.0
    }
    let adv = match self.glyph(c) {
      Some(g) => g.advance
      None => self.fallback_advance(c)
    }
    continue i + 1, w + k + adv, Some(c)
  } nobreak {
    w
  }
}

///|
fn Font::fallback_advance(self : Font, c : Char) -> Double {
  match (c, self.glyph(' '), self.glyph('?')) {
    (' ' | '\t', _, _) => self.line_height * 0.3
    (_, _, Some(q)) => q.advance
    (_, Some(sp), _) => sp.advance
    _ => self.line_height * 0.5
  }
}

///|
/// Break `text` into lines: at `\n` (a `\r` before it is dropped), and —
/// with `max_width` (in layout units) — at the last space that keeps the line
/// within the limit. Spaces at a break hang off the line's end (they never
/// start a new line or make an empty one); leading spaces are kept. A word
/// wider than the limit gets a line of its own rather than being split.
fn Font::break_lines(
  self : Font,
  text : String,
  max_width : Double?,
  scale : Double,
) -> Array[Array[Char]] {
  let out = []
  for para in text.split("\n") {
    let chars : Array[Char] = para.iter().collect()
    if chars.last() == Some('\r') {
      ignore(chars.pop())
    }
    guard max_width is Some(limit) && scale > 0.0 else {
      out.push(chars)
      continue
    }
    let limit = limit / scale
    let advance = (c : Char) => {
      match self.glyph(c) {
        Some(g) => g.advance
        None => self.fallback_advance(c)
      }
    }
    let mut start = 0 // first char of the current line
    let mut space = -1 // last space in the current line (a break point)
    let mut width = 0.0 // width of chars[start:i]
    for i, c in chars {
      let kern = if i > start { self.kerning(chars[i - 1], c) } else { 0.0 }
      let w = width + kern + advance(c)
      if c == ' ' {
        space = i
        width = w
      } else if w > limit && space >= start && space > 0 && i > start {
        // Break at the last space; it (and any run of spaces before it)
        // hangs off the end of this line.
        let mut end = space
        while end > start && chars[end - 1] == ' ' {
          end -= 1
        }
        out.push(chars[start:end].to_owned())
        start = space + 1
        space = -1
        width = self.measure(chars[start:i + 1])
      } else {
        width = w
      }
    }
    out.push(chars[start:].to_owned())
  }
  out
}

///|
/// Lay out `text` (multi-line with `\n`; wrapped at `max_width` if given).
/// `scale` converts font pixels to layout units — e.g. `0.5` for a font
/// rendered at 2× for crispness. Missing characters fall back to `?`.
pub fn Font::layout(
  self : Font,
  text : String,
  align~ : Align = Left,
  max_width? : Double,
  line_spacing~ : Double = 1.0,
  scale~ : Double = 1.0,
) -> TextLayout {
  let lines = self.break_lines(text, max_width, scale)
  let line_h = self.line_height * line_spacing
  let widths = lines.map(l => {
    // Trailing spaces don't count for alignment.
    let mut end = l.length()
    while end > 0 && l[end - 1] == ' ' {
      end -= 1
    }
    self.measure(l[:end])
  })
  let block_w = widths.fold(init=0.0, (m, w) => if w > m { w } else { m })
  let block_h = (lines.length() - 1).to_double() * line_h + self.line_height
  let glyphs = []
  for li, line in lines {
    let x0 = match align {
      Left => 0.0
      Center => (block_w - widths[li]) / 2.0
      Right => block_w - widths[li]
    }
    let top = li.to_double() * line_h // from the block's top, y down
    for i = 0, pen = x0, prev = (None : Char?); i < line.length(); {
      let c = line[i]
      let pen = match prev {
        Some(p) => pen + self.kerning(p, c)
        None => pen
      }
      let (shown, g) = match self.glyph(c) {
        Some(g) => (c, Some(g))
        None if c == ' ' || c == '\t' => (c, None)
        None => ('?', self.glyph('?'))
      }
      match g {
        Some(g) => {
          if g.rect.size.width > 0.0 && g.rect.size.height > 0.0 {
            let x = pen + g.offset.x
            let y_down = top + g.offset.y + g.rect.size.height
            glyphs.push({
              ch: shown,
              page: g.page,
              rect: g.rect,
              quad: @math.Rect(
                x * scale,
                (block_h - y_down) * scale,
                g.rect.size.width * scale,
                g.rect.size.height * scale,
              ),
            })
          }
          continue i + 1, pen + g.advance, Some(c)
        }
        None => continue i + 1, pen + self.fallback_advance(c), Some(c)
      }
    }
  }
  {
    glyphs,
    size: { width: block_w * scale, height: block_h * scale, },
    lines: lines.length(),
  }
}
