///|
pub suberror FontError {
  /// A line of the file couldn't be understood.
  BadLine(line~ : Int32, String)
  /// A required tag (`common`, …) is missing.
  Missing(String)
}

///|
pub impl Show for FontError with fn output(self, logger) {
  match self {
    BadLine(line~, msg) => logger.write_string("BMFont line \{line}: \{msg}")
    Missing(tag) => logger.write_string("BMFont: missing `\{tag}` line")
  }
}

///|
/// Split a BMFont line into its tag and `key=value` attributes; values may
/// be quoted (`face="Open Sans"`).
fn tokenize(line : StringView) -> (String, Map[String, String]) {
  let attrs : Map[String, String] = Map([])
  let chars = line.iter().collect()
  let n = chars.length()
  let word = (from : Int32, to : Int32) => String::from_array(chars[from:to])
  // The tag: everything up to the first space.
  let blank = (c : Char) => c == ' ' || c == '\t'
  let tag_end = for i = 0; i < n && !blank(chars[i]); i = i + 1 {

  } nobreak {
    i
  }
  let tag = word(0, tag_end)
  for i = tag_end; i < n; {
    if blank(chars[i]) {
      continue i + 1
    }
    let key_start = i
    let eq = for j = i; j < n && chars[j] != '=' && !blank(chars[j]); j = j + 1 {

    } nobreak {
      j
    }
    let key = word(key_start, eq)
    if eq >= n || chars[eq] != '=' {
      attrs[key] = ""
      continue eq
    }
    if eq + 1 < n && chars[eq + 1] == '"' {
      let close = for j = eq + 2; j < n && chars[j] != '"'; j = j + 1 {

      } nobreak {
        j
      }
      attrs[key] = word(eq + 2, close)
      continue close + 1
    } else {
      let stop = for j = eq + 1; j < n && !blank(chars[j]); j = j + 1 {

      } nobreak {
        j
      }
      attrs[key] = word(eq + 1, stop)
      continue stop
    }
  }
  (tag, attrs)
}

///|
/// Parse a BMFont descriptor in the text format (`.fnt` from BMFont,
/// Hiero, Glyph Designer, …).
///
/// ```mbt check
/// test {
///   let font = @text.parse_bmfont(
///     (
///       #|info face="Demo" size=16
///       #|common lineHeight=20 base=16 scaleW=64 scaleH=64 pages=1
///       #|page id=0 file="demo.png"
///       #|char id=65 x=0 y=0 width=10 height=12 xoffset=1 yoffset=4 xadvance=11 page=0
///       #|kerning first=65 second=65 amount=-1
///     ),
///   )
///   inspect(font.glyph_count(), content="1")
///   inspect(font.kerning('A', 'A'), content="-1")
/// }
/// ```
pub fn parse_bmfont(src : String) -> Font raise FontError {
  let mut font : Font? = None
  let pages : Map[Int32, String] = Map([])
  let pending_glyphs = []
  let pending_kerning = []
  for i, raw in src.split("\n").collect() {
    let line_no = i + 1
    let line = raw.trim()
    if line.is_empty() {
      continue
    }
    let (tag, a) = tokenize(line)
    let num = (key : String) => {
      guard a.get(key) is Some(s) else {
        raise BadLine(line=line_no, "missing `\{key}`")
      }
      @string.parse_double(s) catch {
        _ => raise BadLine(line=line_no, "`\{key}` is not a number: \{s}")
      }
    }
    match tag {
      "common" => {
        let line_height = num("lineHeight")
        let w = num("scaleW")
        let h = num("scaleH")
        if line_height <= 0.0 || w <= 0.0 || h <= 0.0 {
          raise BadLine(
            line=line_no,
            "lineHeight, scaleW and scaleH must be positive",
          )
        }
        font = Some(
          Font::new(line_height~, base=num("base"), page_size={
            width: w,
            height: h,
          }),
        )
      }
      "page" => pages[num("id").to_int()] = a.get("file").unwrap_or("")
      "char" => {
        let id = num("id").to_int()
        pending_glyphs.push(
          (
            id,
            {
              rect: @math.Rect(num("x"), num("y"), num("width"), num("height")),
              offset: { x: num("xoffset"), y: num("yoffset"), },
              advance: num("xadvance"),
              page: if a.contains("page") {
                num("page").to_int()
              } else {
                0
              },
            },
          ),
        )
      }
      "kerning" =>
        pending_kerning.push(
          (num("first").to_int(), num("second").to_int(), num("amount")),
        )
      _ => () // info, chars, kernings: nothing we need
    }
  }
  guard font is Some(f) else { raise Missing("common") }
  // Page ids are normally 0, 1, 2…; tolerate gaps.
  let last_page = pages
    .keys()
    .fold(init=-1, (m, id) => if id > m { id } else { m })
  for id in 0..<=last_page {
    f.pages.push(pages.get(id).unwrap_or(""))
  }
  for g in pending_glyphs {
    f.glyphs[g.0] = g.1
  }
  for k in pending_kerning {
    f.kerning[(k.0, k.1)] = k.2
  }
  f
}
