// Procedural art for the reef, packed into one atlas texture so every fish
// (and the bubbles, food and light rays) can share a single draw call.

///|
/// A fish facing right: an oval body, a forked tail, a fin and an eye.
/// White-ish, so the node color tints it.
fn fish_pixels() -> Bytes {
  @common.rgba(28, 14, (u, v) => {
    let x = u * 28.0
    let y = v * 14.0
    // Body: an ellipse centred at (17, 7).
    let bx = (x - 17.0) / 10.5
    let by = (y - 7.0) / 5.5
    let body = bx * bx + by * by
    // Tail: a wedge on the left, opening away from the body.
    let tail = x < 8.5 && (y - 7.0).abs() < (8.5 - x) * 0.75 + 0.5 && x > 1.0
    let eye_dx = x - 22.5
    let eye_dy = y - 5.5
    if eye_dx * eye_dx + eye_dy * eye_dy < 2.0 {
      { r: 0.08, g: 0.1, b: 0.15, a: 1, }
    } else if body <= 1.0 {
      // Lighter belly, darker back, a faint stripe.
      let shade = 0.75 + 0.25 * (y / 14.0)
      let stripe = if (x - 14.0).abs() < 1.2 { 0.8 } else { 1.0 }
      let s = shade * stripe
      { r: s, g: s, b: s, a: ((1.0 - body) * 10.0).clamp(min=0.0, max=1.0), }
    } else if tail {
      { r: 0.85, g: 0.85, b: 0.85, a: 0.95, }
    } else {
      @math.transparent
    }
  })
}

///|
/// A hollow bubble with a highlight.
fn bubble_pixels() -> Bytes {
  @common.rgba(16, 16, (u, v) => {
    let dx = u - 0.5
    let dy = v - 0.5
    let r = (dx * dx + dy * dy).sqrt() * 2.0
    let ring = (1.0 - (r - 0.82).abs() * 9.0).clamp(min=0.0, max=1.0)
    let hx = u - 0.35
    let hy = v - 0.32
    let shine = (1.0 - (hx * hx + hy * hy).sqrt() * 9.0).clamp(min=0.0, max=1.0)
    { r: 1, g: 1, b: 1, a: @cmp.maximum(ring * 0.8, shine), }
  })
}

///|
/// A soft vertical beam of light (bright at the top).
fn ray_pixels() -> Bytes {
  @common.rgba(16, 64, (u, v) => {
    let across = 1.0 - (u - 0.5).abs() * 2.0
    let a = across * across * (1.0 - v) * 0.5
    { r: 0.8, g: 0.95, b: 1.0, a, }
  })
}

///|
/// Everything in one texture: (atlas, texture handle).
fn make_atlas(gpu : @app.Gpu) -> (@atlas.Atlas, @arena.Handle[@render.Texture]) {
  let (pixels, atlas) = @atlas.compose([
    ("fish", 28, 14, fish_pixels()),
    ("bubble", 16, 16, bubble_pixels()),
    ("glow", 32, 32, @common.glow_pixels(32)),
    ("ray", 16, 64, ray_pixels()),
  ]) catch {
    err => abort("reef atlas: \{err}")
  }
  let tex = gpu.create_texture(
    atlas.size.width.to_int(),
    atlas.size.height.to_int(),
    pixels,
  )
  (atlas, tex)
}
