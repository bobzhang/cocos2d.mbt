///|
/// A tiny monospace font: every glyph is an 8×10 box on a 10×12 cell
/// (advance 10, line height 12, baseline 10), all on one 128×128 page.
fn mono() -> @text.Font {
  let f = @text.Font::new(
    line_height=12,
    base=10,
    page_size=@math.Size(128, 128),
  )
  for ch in "ABCDEFGHIJKLMNOPQRSTUVWXYZ?.!" {
    f.add_glyph(ch, {
      rect: @math.Rect(0, 0, 8, 10),
      offset: @math.Vec2(1, 0),
      advance: 10,
      page: 0,
    })
  }
  f.add_glyph(' ', {
    rect: @math.Rect(0, 0, 0, 0),
    offset: @math.zero,
    advance: 10,
    page: 0,
  })
  f
}

///|
test "parse BMFont text: quoted values, pages, kerning" {
  let src =
    #|info face="Open Sans" size=32 bold=0 italic=0 charset="" unicode=1 padding=0,0,0,0
    #|common lineHeight=44 base=35 scaleW=256 scaleH=128 pages=2 packed=0
    #|page id=0 file="open sans_0.png"
    #|page id=1 file="open sans_1.png"
    #|chars count=2
    #|char id=86   x=10   y=20   width=22  height=25  xoffset=-1 yoffset=10 xadvance=20  page=1  chnl=15
    #|char id=65   x=40   y=20   width=21  height=25  xoffset=0  yoffset=10 xadvance=21  page=0  chnl=15
    #|kernings count=1
    #|kerning first=65  second=86  amount=-2
  let f = @text.parse_bmfont(src)
  debug_inspect(
    (f.line_height, f.base, f.page_size, f.pages),
    content=(
      #|(
      #|  44,
      #|  35,
      #|  { width: 256, height: 128 },
      #|  ["open sans_0.png", "open sans_1.png"],
      #|)
    ),
  )
  debug_inspect(
    f.glyph('V'),
    content=(
      #|Some(
      #|  {
      #|    rect: { origin: { x: 10, y: 20 }, size: { width: 22, height: 25 } },
      #|    offset: { x: -1, y: 10 },
      #|    advance: 20,
      #|    page: 1,
      #|  },
      #|)
    ),
  )
  inspect(
    f.kerning('A', 'V'),
    content=(
      #|-2
    ),
  )
  inspect(
    f.kerning('V', 'A'),
    content=(
      #|0
    ),
  )
}

///|
test "parse errors are reported with line numbers" {
  let bad =
    #|common lineHeight=x base=1 scaleW=1 scaleH=1
  try @text.parse_bmfont(bad) catch {
    err =>
      inspect(
        err,
        content=(
          #|BMFont line 1: `lineHeight` is not a number: x
        ),
      )
  } noraise {
    _ => fail("expected an error")
  }
  try @text.parse_bmfont("info face=\"x\"") catch {
    err =>
      inspect(
        err,
        content=(
          #|BMFont: missing `common` line
        ),
      )
  } noraise {
    _ => fail("expected an error")
  }
}

///|
test "layout: alignment, newlines, block size" {
  let f = mono()
  let l = f.layout("AB\nC", align=Right)
  debug_inspect(
    (l.size, l.lines),
    content=(
      #|({ width: 20, height: 24 }, 2)
    ),
  )
  debug_inspect(
    l.glyphs.map(g => (g.ch, g.quad.min_x(), g.quad.min_y())),
    content=(
      #|[('A', 1, 14), ('B', 11, 14), ('C', 11, 2)]
    ),
  )
  let c = f.layout("AB\nC", align=Center)
  debug_inspect(
    c.glyphs.map(g => (g.ch, g.quad.min_x())),
    content=(
      #|[('A', 1), ('B', 11), ('C', 6)]
    ),
  )
}

///|
test "layout: word wrap, kerning, missing glyphs, scale" {
  let f = mono()
  let w = f.layout("ONE TWO THREE", max_width=75)
  debug_inspect(
    (w.lines, w.size),
    content=(
      #|(2, { width: 70, height: 24 })
    ),
  )
  f.add_kerning('A', 'V', -3)
  debug_inspect(
    f.layout("AV").glyphs.map(g => g.quad.min_x()),
    content=(
      #|[1, 8]
    ),
  )
  // Unknown characters show as `?`; spaces just advance.
  debug_inspect(
    f.layout("a b").glyphs.map(g => g.ch),
    content=(
      #|['?', '?']
    ),
  )
  debug_inspect(
    f.layout("AB", scale=0.5).size,
    content=(
      #|{ width: 10, height: 6 }
    ),
  )
}

///|
test "label golden frame" {
  let s = @scene.Scene::new()
  let label = @text.Label::new(
    mono(),
    [@arena.Handle::from_raw(0)],
    "HI\nMOONBIT",
    align=Center,
  )
  let id = @text.spawn_label(s, label, pos=@math.Vec2(40, 12))
  let cam = @render.Camera2D(@math.Size(80, 24), center=@math.Vec2(40, 12))
  inspect(
    s.render(cam).to_ascii(cols=40, rows=12),
    content=(
      #|...............AAAAA.AAAA...............
      #|...............AAAAA.AAAA...............
      #|...............AAAAA.AAAA...............
      #|...............AAAAA.AAAA...............
      #|...............AAAAA.AAAA...............
      #|........................................
      #|...AAAA.AAAA.AAAA.AAAA.AAAA.AAAA.AAAA...
      #|...AAAA.AAAA.AAAA.AAAA.AAAA.AAAA.AAAA...
      #|...AAAA.AAAA.AAAA.AAAA.AAAA.AAAA.AAAA...
      #|...AAAA.AAAA.AAAA.AAAA.AAAA.AAAA.AAAA...
      #|...AAAA.AAAA.AAAA.AAAA.AAAA.AAAA.AAAA...
      #|........................................
    ),
  )
  label.set_text(s, id, "OK")
  debug_inspect(
    s.node(id).size(),
    content=(
      #|{ width: 20, height: 12 }
    ),
  )
}

///|
test "wrap keeps leading spaces, hangs trailing ones, drops CR" {
  let f = mono()
  let lines = (t : String, w : Double) => {
    let l = f.layout(t, max_width=w)
    (l.lines, l.glyphs.map(g => g.ch).iter().collect() |> String::from_array)
  }
  // Leading spaces push the first word right instead of vanishing.
  debug_inspect(
    f.layout("  AB").glyphs.map(g => g.quad.min_x()),
    content=(
      #|[21, 31]
    ),
  )
  // Trailing spaces never create an empty extra line.
  debug_inspect(
    lines("ONE TWO   ", 70),
    content=(
      #|(1, "ONETWO")
    ),
  )
  debug_inspect(
    lines("ONE TWO THREE", 75),
    content=(
      #|(2, "ONETWOTHREE")
    ),
  )
  debug_inspect(
    f.layout("AB\r\nC").glyphs.map(g => g.ch),
    content=(
      #|['A', 'B', 'C']
    ),
  )
}

///|
test "BMFont: tab-separated values and sparse page ids" {
  let src = "common\tlineHeight=10\tbase=8\tscaleW=32\tscaleH=32\npage id=2 file=\"c.png\"\nchar\tid=65\tx=0\ty=0\twidth=4\theight=4\txoffset=0\tyoffset=0\txadvance=5\tpage=2"
  let f = @text.parse_bmfont(src)
  debug_inspect(
    (f.pages, f.glyph('A').map(g => g.page)),
    content=(
      #|(["", "", "c.png"], Some(2))
    ),
  )
  let zero = "common lineHeight=0 base=0 scaleW=0 scaleH=0"
  try @text.parse_bmfont(zero) catch {
    err =>
      inspect(
        err,
        content=(
          #|BMFont line 1: lineHeight, scaleW and scaleH must be positive
        ),
      )
  } noraise {
    _ => fail("expected an error")
  }
}
