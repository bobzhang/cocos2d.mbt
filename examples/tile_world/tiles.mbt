// The tileset, drawn in code: eight 16×16 pixel-art tiles in one 144×18
// image, in the order the map expects (see gen_map.mbtx). Each tile has a
// 1-px border repeating its edge pixels (Tiled: margin 1, spacing 2), so
// sampling at a tile's edge never picks up its neighbour — no seams.

///|
/// Deterministic per-pixel noise in 0..1.
fn noise(x : Int32, y : Int32, salt : Int32) -> Double {
  let h = (x * 374761393 + y * 668265263 + salt * 2147483647).reinterpret_as_uint()
  let h = (h ^ (h >> 13)) * 1274126177U
  ((h ^ (h >> 16)) % 1000U).reinterpret_as_int().to_double() / 1000.0
}

///|
fn rgb(r : Int32, g : Int32, b : Int32) -> @math.Color {
  @math.Color::rgb8(r, g, b)
}

///|
/// The color of pixel (x, y) of tile `t`, both 0..15.
fn tile_pixel(t : Int32, x : Int32, y : Int32) -> @math.Color {
  let n = noise(x, y, t)
  let grass = if n < 0.12 { rgb(74, 140, 60) } else { rgb(92, 166, 72) }
  let disc = (cx : Double, cy : Double, r : Double) => {
    let dx = x.to_double() + 0.5 - cx
    let dy = y.to_double() + 0.5 - cy
    dx * dx + dy * dy <= r * r
  }
  match t {
    0 => grass
    1 =>
      // Grass with a few flowers.
      if disc(4, 5, 1.2) {
        rgb(255, 230, 90)
      } else if disc(11, 10, 1.2) {
        rgb(255, 130, 170)
      } else if disc(6, 12, 1.0) {
        rgb(240, 240, 255)
      } else {
        grass
      }
    2 => if n < 0.15 { rgb(214, 190, 130) } else { rgb(232, 210, 150) }
    3 =>
      // Water with light ripples.
      if (y == 4 && x >= 2 && x <= 6) || (y == 11 && x >= 9 && x <= 13) {
        rgb(140, 200, 240)
      } else if n < 0.1 {
        rgb(50, 110, 190)
      } else {
        rgb(60, 125, 205)
      }
    4 =>
      // A round tree (transparent around it: drawn over the ground layer).
      if disc(8, 7, 6.5) {
        if disc(6, 5, 3.0) {
          rgb(70, 150, 70)
        } else if n < 0.2 {
          rgb(30, 90, 40)
        } else {
          rgb(40, 110, 50)
        }
      } else if x >= 7 && x <= 8 && y >= 12 {
        rgb(110, 75, 45)
      } else {
        @math.transparent
      }
    5 =>
      // A boulder.
      if disc(8, 9, 5.5) {
        if disc(6.5, 7, 2.0) {
          rgb(185, 185, 195)
        } else if n < 0.15 {
          rgb(110, 110, 120)
        } else {
          rgb(140, 140, 150)
        }
      } else {
        @math.transparent
      }
    6 => if n < 0.1 { rgb(150, 115, 75) } else { rgb(190, 150, 100) }
    _ =>
      // Wooden planks.
      if y % 4 == 0 {
        rgb(100, 65, 35)
      } else if n < 0.1 {
        rgb(140, 95, 55)
      } else {
        rgb(165, 115, 65)
      }
  }
}

///|
fn tileset_pixels() -> Bytes {
  @common.rgba(144, 18, (u, v) => {
    let px = (u * 144.0).to_int()
    let py = (v * 18.0).to_int()
    // Each 18-px cell: border, 16 tile pixels, border.
    let t = px / 18
    let x = (px % 18 - 1).clamp(min=0, max=15)
    let y = (py - 1).clamp(min=0, max=15)
    tile_pixel(t, x, y)
  })
}
