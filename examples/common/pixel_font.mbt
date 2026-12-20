///|
/// 3×5 pixel glyphs: five rows of three cells, `#` lit.
let glyphs : Map[Char, String] = {
  '0': "####.##.##.####",
  '1': ".#.##..#..#.###",
  '2': "###..#####..###",
  '3': "###..####..####",
  '4': "#.##.####..#..#",
  '5': "####..###..####",
  '6': "####..####.####",
  '7': "###..#.#..#..#.",
  '8': "####.#####.####",
  '9': "####.####..####",
  'A': ".#.#.#####.##.#",
  'B': "##.#.###.#.###.",
  'C': ".###..#..#...##",
  'D': "##.#.##.##.###.",
  'E': "####..##.#..###",
  'F': "####..##.#..#..",
  'G': ".###..#.##.#.##",
  'H': "#.##.#####.##.#",
  'I': "###.#..#..#.###",
  'J': "..#..#..##.#.#.",
  'K': "#.##.###.#.##.#",
  'L': "#..#..#..#..###",
  'M': "#.########.##.#",
  'N': "##.#.##.##.##.#",
  'O': ".#.#.##.##.#.#.",
  'P': "##.#.###.#..#..",
  'Q': ".#.#.##.#.#...#",
  'R': "##.#.###.#.##.#",
  'S': ".###...#...###.",
  'T': "###.#..#..#..#.",
  'U': "#.##.##.##.####",
  'V': "#.##.##.##.#.#.",
  'W': "#.##.########.#",
  'X': "#.##.#.#.#.##.#",
  'Y': "#.##.#.#..#..#.",
  'Z': "###..#.#.#..###",
  ':': "....#.....#....",
  '.': ".............#.",
  '!': ".#..#..#.....#.",
  '-': "......###......",
  '+': "....#.###.#....",
  '/': "..#..#.#.#..#..",
  '?': "###..#.##....#.",
  '*': "#.#.#.#.#......",
  ' ': "...............",
}

///|
/// Text drawn from 3×5 pixel glyphs as solid squares — a stand-in until the
/// engine has real fonts. Use it as a node's `Custom` visual; the node's
/// color tints it. Unknown characters draw as `?`.
pub struct PixelText {
  priv mut text : String
  /// Size of one glyph pixel in world units.
  pixel : Double
}

///|
pub fn PixelText::PixelText(text : String, pixel~ : Double = 4.0) -> PixelText {
  { text: text.to_upper(), pixel, }
}

///|
pub fn PixelText::text(self : PixelText) -> String {
  self.text
}

///|
/// The size of `text` at this pixel size (1 pixel gap between glyphs).
pub fn PixelText::measure(self : PixelText) -> @math.Size {
  let n = self.text.length()
  if n == 0 {
    return @math.Size(0, 0)
  }
  @math.Size((n * 4 - 1).to_double() * self.pixel, 5.0 * self.pixel)
}

///|
pub impl @scene.Draw for PixelText with fn draw(self, ctx) {
  let p = self.pixel
  for i, ch in self.text.iter().collect() {
    let rows = glyphs.get(ch).unwrap_or(glyphs['?'])
    for cell in 0..<15 {
      if rows.get_char(cell) == Some('#') {
        let col = cell % 3
        let row = cell / 3
        // Rows are listed top to bottom; the world is y-up.
        ctx.fill_rect(
          @math.Rect(
            (i * 4 + col).to_double() * p,
            (4 - row).to_double() * p,
            p,
            p,
          ),
        )
      }
    }
  }
}

///|
/// Spawn a text node. `anchor` defaults to centered.
pub fn spawn_text(
  scene : @scene.Scene,
  text : String,
  pos~ : @math.Vec2,
  pixel~ : Double = 4.0,
  color~ : @math.Color = @math.white,
  anchor~ : @math.Vec2 = { x: 0.5, y: 0.5, },
  parent? : @scene.NodeId,
  z~ : Int32 = 0,
) -> (@scene.NodeId, PixelText) {
  let label = PixelText(text, pixel~)
  let id = scene.spawn(
    parent?,
    visual=Custom(label),
    pos~,
    size=label.measure(),
    anchor~,
    color~,
    z~,
  )
  (id, label)
}

///|
/// Change a text node's text (and its size, so its anchor stays put).
pub fn PixelText::set(
  self : PixelText,
  scene : @scene.Scene,
  id : @scene.NodeId,
  text : String,
) -> Unit {
  self.text = text.to_upper()
  scene.node(id).set_size(self.measure())
}
