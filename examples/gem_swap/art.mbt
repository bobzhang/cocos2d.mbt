// Six gem shapes, drawn in code with 4×4 supersampling for smooth edges,
// each in its own color with a glossy highlight.

///|
let gem_colors : Array[@math.Color] = [
  @math.Color::rgb8(240, 70, 80), // ruby circle
  @math.Color::rgb8(70, 150, 255), // sapphire diamond
  @math.Color::rgb8(60, 210, 110), // emerald square
  @math.Color::rgb8(255, 205, 60), // topaz triangle
  @math.Color::rgb8(180, 100, 255), // amethyst hexagon
  @math.Color::rgb8(255, 140, 50), // amber star
]

///|
/// Is (x, y) — centred, in -0.5..0.5, y down — inside gem shape `kind`?
fn inside(kind : Int32, x : Double, y : Double) -> Bool {
  match kind {
    0 => x * x + y * y < 0.42 * 0.42
    1 => x.abs() * 0.85 + y.abs() < 0.46
    2 => x.abs() < 0.37 && y.abs() < 0.37
    3 => {
      // Point up: apex (0, -0.44), base y = 0.36.
      let t = (y + 0.44) / 0.8
      y < 0.36 && t > 0.0 && x.abs() < t * 0.47
    }
    4 => {
      let ax = x.abs()
      let ay = y.abs()
      ay < 0.4 && ax * 0.866 + ay * 0.5 < 0.4
    }
    _ => {
      let r = (x * x + y * y).sqrt()
      let a = @libm.atan2(-y, x) - @libm.PI / 2.0
      let sector = 2.0 * @libm.PI / 5.0
      let t = (a % sector + sector) % sector / sector
      let k = (t - 0.5).abs() * 2.0
      r < 0.22 + 0.26 * k * k
    }
  }
}

///|
fn gem_pixels(kind : Int32, size : Int32) -> Bytes {
  let base = gem_colors[kind]
  @common.rgba(size, size, (u, v) => {
    // Coverage from a 4×4 grid of samples inside this pixel.
    let px = 1.0 / size.to_double()
    let mut hits = 0
    for i in 0..<4 {
      for j in 0..<4 {
        let x = u - 0.5 + (i.to_double() - 1.5) * px / 4.0
        let y = v - 0.5 + (j.to_double() - 1.5) * px / 4.0
        if inside(kind, x, y) {
          hits += 1
        }
      }
    }
    if hits == 0 {
      return @math.transparent
    }
    // Light from the top-left; darker toward the bottom-right edge; an
    // inner rim where coverage drops.
    let shade = 1.15 - (u + v) * 0.45
    let rim = if hits < 16 { 0.75 } else { 1.0 }
    let hx = u - 0.36
    let hy = v - 0.3
    let gloss = (1.0 - (hx * hx + hy * hy).sqrt() * 7.0).clamp(min=0.0, max=1.0)
    let c = base.lerp(@math.white, gloss * 0.85)
    {
      r: (c.r * shade * rim).clamp(min=0.0, max=1.0),
      g: (c.g * shade * rim).clamp(min=0.0, max=1.0),
      b: (c.b * shade * rim).clamp(min=0.0, max=1.0),
      a: hits.to_double() / 16.0,
    }
  })
}

///|
fn make_atlas(gpu : @app.Gpu) -> (@atlas.Atlas, @arena.Handle[@render.Texture]) {
  let images = []
  for k in 0..<6 {
    images.push(("gem\{k}", 28, 28, gem_pixels(k, 28)))
  }
  images.push(("glow", 32, 32, @common.glow_pixels(32)))
  images.push(("star", 24, 24, @common.star_pixels(24)))
  let (pixels, atlas) = @atlas.compose(images) catch {
    err => abort("gem atlas: \{err}")
  }
  let tex = gpu.create_texture(
    atlas.size.width.to_int(),
    atlas.size.height.to_int(),
    pixels,
  )
  (atlas, tex)
}
