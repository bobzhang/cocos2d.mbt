// Procedural RGBA8 textures, so the demos need no image files. Each returns
// straight-alpha RGBA bytes, rows top to bottom.

///|
pub fn rgba(
  width : Int32,
  height : Int32,
  f : (Double, Double) -> @math.Color,
) -> Bytes {
  Bytes::makei(width * height * 4, i => {
    let p = i / 4
    let x = (p % width).to_double() + 0.5
    let y = (p / width).to_double() + 0.5
    let c = f(x / width.to_double(), y / height.to_double())
    let v = match i % 4 {
      0 => c.r
      1 => c.g
      2 => c.b
      _ => c.a
    }
    @libm.round(v.clamp(min=0.0, max=1.0) * 255.0).to_int().to_byte()
  })
}

///|
/// A shaded white ball (tint it with the node color).
pub fn ball_pixels(size : Int32) -> Bytes {
  rgba(size, size, (u, v) => {
    let dx = u - 0.5
    let dy = v - 0.5
    let r = (dx * dx + dy * dy).sqrt() * 2.0
    let edge = ((1.0 - r) * size.to_double() / 2.0).clamp(min=0.0, max=1.0)
    // Light from the top-left.
    let hx = u - 0.35
    let hy = v - 0.3
    let shine = 1.0 - (hx * hx + hy * hy).sqrt() * 2.2
    let shade = 0.55 + 0.45 * shine.clamp(min=0.0, max=1.0)
    { r: shade, g: shade, b: shade, a: edge, }
  })
}

///|
/// Soft radial glow for additive blending.
pub fn glow_pixels(size : Int32) -> Bytes {
  rgba(size, size, (u, v) => {
    let dx = u - 0.5
    let dy = v - 0.5
    let r = (dx * dx + dy * dy).sqrt() * 2.0
    let a = (1.0 - r).clamp(min=0.0, max=1.0)
    { r: 1, g: 1, b: 1, a: a * a, }
  })
}

///|
pub fn checker_pixels(size : Int32) -> Bytes {
  rgba(size, size, (u, v) => {
    let light = ((u * 2.0).to_int() + (v * 2.0).to_int()) % 2 == 0
    if light {
      @math.Color::rgb8(92, 160, 80)
    } else {
      @math.Color::rgb8(70, 128, 62)
    }
  })
}

///|
let invader : Array[String] = [
  "..#...#..", "...#.#...", "..#####..", ".##.#.##.", "#########", "#.#####.#", "#.#...#.#",
  "...##.##.",
]

///|
/// 9×8 pixel art; draw it with `Nearest` filtering to keep it crisp.
pub fn invader_pixels() -> Bytes {
  rgba(9, 8, (u, v) => {
    let x = (u * 9.0).to_int()
    let y = (v * 8.0).to_int()
    if invader[y].get_char(x) == Some('#') {
      @math.white
    } else {
      @math.transparent
    }
  })
}

///|
/// A white five-pointed star with a soft edge (tint it with the node color).
pub fn star_pixels(size : Int32) -> Bytes {
  rgba(size, size, (u, v) => {
    let x = u - 0.5
    let y = 0.5 - v
    let r = (x * x + y * y).sqrt()
    let a = @libm.atan2(y, x) - @libm.PI / 2.0
    // Radius of the star outline at this angle: alternate outer/inner points.
    let sector = 2.0 * @libm.PI / 5.0
    let t = (a % sector + sector) % sector / sector // 0..1 within a point
    let k = (t - 0.5).abs() * 2.0 // 1 at a tip, 0 between tips
    let outline = 0.2 + 0.28 * k * k
    let edge = ((outline - r) * size.to_double()).clamp(min=0.0, max=1.0)
    let shade = 1.0 - r * 0.6
    { r: shade, g: shade, b: shade, a: edge, }
  })
}

///|
/// A vertical gradient, top color to bottom color.
pub fn gradient_pixels(
  width : Int32,
  height : Int32,
  top : @math.Color,
  bottom : @math.Color,
) -> Bytes {
  rgba(width, height, (_, v) => top.lerp(bottom, v))
}

///|
/// A color from hue (`0..1` around the wheel), saturation and value.
pub fn hsv(
  h : Double,
  s : Double,
  v : Double,
  a~ : Double = 1.0,
) -> @math.Color {
  let h6 = (h - @libm.floor(h)) * 6.0
  let i = @libm.floor(h6).to_int()
  let f = h6 - i.to_double()
  let p = v * (1.0 - s)
  let q = v * (1.0 - s * f)
  let t = v * (1.0 - s * (1.0 - f))
  let (r, g, b) = match i % 6 {
    0 => (v, t, p)
    1 => (q, v, p)
    2 => (p, v, t)
    3 => (p, q, v)
    4 => (t, p, v)
    _ => (v, p, q)
  }
  { r, g, b, a, }
}
