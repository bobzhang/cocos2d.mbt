///|
/// Compute the 4 corner texture coordinates of an `Image` in quad order:
/// bottom-left, bottom-right, top-right, top-left.
fn Image::uv_corners(s : Image) -> FixedArray[(Double, Double)] {
  let fw = s.frame.size.width
  let fh = s.frame.size.height
  // Texture corners of the region (which is fh × fw when rotated).
  let (rw, rh) = if s.rotated { (fh, fw) } else { (fw, fh) }
  // A texture of unknown size (0) maps to the frame itself instead of NaN.
  let tw = if s.texture_size.width > 0.0 { s.texture_size.width } else { rw }
  let th = if s.texture_size.height > 0.0 { s.texture_size.height } else { rh }
  let left = s.frame.min_x() / tw
  let right = (s.frame.min_x() + rw) / tw
  let top = s.frame.min_y() / th // v = 0 is the image's top row
  let bottom = (s.frame.min_y() + rh) / th
  // Corners in quad order: bottom-left, bottom-right, top-right, top-left.
  // A frame rotated clockwise has its image's bottom-left at the region's
  // top-left (as in cocos2d-x `Sprite::setTextureCoords`).
  let c : FixedArray[(Double, Double)] = if s.rotated {
    [(left, top), (left, bottom), (right, bottom), (right, top)]
  } else {
    [(left, bottom), (right, bottom), (right, top), (left, top)]
  }
  // Flips mirror the image: swap which texture corner each quad corner gets.
  let c : FixedArray[(Double, Double)] = if s.flip_x {
    [c[1], c[0], c[3], c[2]]
  } else {
    c
  }
  if s.flip_y {
    [c[3], c[2], c[1], c[0]]
  } else {
    c
  }
}

///|
fn uv_bilerp(
  c : FixedArray[(Double, Double)],
  nx : Double,
  ny : Double,
) -> (Double, Double) {
  let bx = 1.0 - nx
  let by = 1.0 - ny
  let u = bx * by * c[0].0 +
    nx * by * c[1].0 +
    nx * ny * c[2].0 +
    bx * ny * c[3].0
  let v = bx * by * c[0].1 +
    nx * by * c[1].1 +
    nx * ny * c[2].1 +
    bx * ny * c[3].1
  (u, v)
}

///|
/// Texture UV `(u, v)` at normalized image coordinates `(nx, ny)` in `0..1`,
/// where `(0, 0)` is bottom-left and `(1, 1)` is top-right (honoring atlas
/// frames, rotation and flips).
pub fn Image::uv_at(s : Image, nx : Double, ny : Double) -> (Double, Double) {
  uv_bilerp(s.uv_corners(), nx, ny)
}

///|
/// Split an `Image` with cap `insets` into up to 9 non-empty quads covering
/// `(0, 0, size)` in local coordinates, transformed by `world` with
/// premultiplied RGBA8 `color`. Corners keep their inset sizes (shrinking
/// proportionally if `size` is smaller than the sum of insets).
pub fn Image::nine_slice_quads(
  s : Image,
  insets : Insets,
  world : @math.Affine,
  size : @math.Size,
  color : UInt32,
) -> Array[FixedArray[@render.Vertex]] {
  let out : Array[FixedArray[@render.Vertex]] = []
  let fw = s.frame.size.width
  let fh = s.frame.size.height
  let w = size.width
  let h = size.height
  if w <= 0.0 || h <= 0.0 || fw <= 0.0 || fh <= 0.0 {
    return out
  }
  // Clamp insets to non-negative; swap opposite sides if the image is flipped.
  let raw_l = if insets.left > 0.0 { insets.left } else { 0.0 }
  let raw_r = if insets.right > 0.0 { insets.right } else { 0.0 }
  let raw_b = if insets.bottom > 0.0 { insets.bottom } else { 0.0 }
  let raw_t = if insets.top > 0.0 { insets.top } else { 0.0 }
  let (il0, ir0) = if s.flip_x { (raw_r, raw_l) } else { (raw_l, raw_r) }
  let (ib0, it0) = if s.flip_y { (raw_t, raw_b) } else { (raw_b, raw_t) }
  // Source-space insets cannot exceed the frame size.
  let (il, ir) = if il0 + ir0 > fw {
    let k = fw / (il0 + ir0)
    (il0 * k, ir0 * k)
  } else {
    (il0, ir0)
  }
  let (ib, it) = if ib0 + it0 > fh {
    let k = fh / (ib0 + it0)
    (ib0 * k, it0 * k)
  } else {
    (ib0, it0)
  }
  // Destination-space corner sizes shrink proportionally if node is smaller.
  let (dl, dr) = if il + ir > w {
    let k = w / (il + ir)
    (il * k, ir * k)
  } else {
    (il, ir)
  }
  let (db, dt) = if ib + it > h {
    let k = h / (ib + it)
    (ib * k, it * k)
  } else {
    (ib, it)
  }
  let xs : FixedArray[Double] = [0.0, dl, w - dr, w]
  let ys : FixedArray[Double] = [0.0, db, h - dt, h]
  let tx : FixedArray[Double] = [0.0, il / fw, (fw - ir) / fw, 1.0]
  let ty : FixedArray[Double] = [0.0, ib / fh, (fh - it) / fh, 1.0]
  let corners = s.uv_corners()
  for row in 0..<3 {
    let y0 = ys[row]
    let y1 = ys[row + 1]
    if y1 <= y0 {
      continue
    }
    let v0 = ty[row]
    let v1 = ty[row + 1]
    for col in 0..<3 {
      let x0 = xs[col]
      let x1 = xs[col + 1]
      if x1 <= x0 {
        continue
      }
      let u0 = tx[col]
      let u1 = tx[col + 1]
      let uv : FixedArray[(Double, Double)] = [
        uv_bilerp(corners, u0, v0),
        uv_bilerp(corners, u1, v0),
        uv_bilerp(corners, u1, v1),
        uv_bilerp(corners, u0, v1),
      ]
      out.push(
        @render.quad_uv(world, @math.Rect(x0, y0, x1 - x0, y1 - y0), uv, color~),
      )
    }
  }
  out
}
