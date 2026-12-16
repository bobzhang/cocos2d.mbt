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
/// Packed frame bounds `(fx0, fy0, fx1, fy1)` inside the untrimmed
/// `source_size` box (bottom-left origin), honoring `flip_x` and `flip_y`.
fn Image::packed_bounds(s : Image) -> (Double, Double, Double, Double) {
  let fw = s.frame.size.width
  let fh = s.frame.size.height
  let sw = if s.source_size.width > 0.0 { s.source_size.width } else { fw }
  let sh = if s.source_size.height > 0.0 { s.source_size.height } else { fh }
  let ox = if s.flip_x { sw - s.offset.x - fw } else { s.offset.x }
  let oy_top = if s.flip_y { sh - s.offset.y - fh } else { s.offset.y }
  let fy0 = sh - oy_top - fh
  (ox, fy0, ox + fw, fy0 + fh)
}

///|
/// Split an `Image` with cap `insets` into up to 9 non-empty quads covering
/// `(0, 0, size)` in local coordinates, transformed by `world` with
/// premultiplied RGBA8 `color`. Corners keep their inset sizes (shrinking
/// proportionally if `size` is smaller than the sum of insets) and trimmed
/// atlas margins (`source_size` and `offset`) are preserved.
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
  let sw = if s.source_size.width > 0.0 { s.source_size.width } else { fw }
  let sh = if s.source_size.height > 0.0 { s.source_size.height } else { fh }
  let w = size.width
  let h = size.height
  if w <= 0.0 || h <= 0.0 || fw <= 0.0 || fh <= 0.0 || sw <= 0.0 || sh <= 0.0 {
    return out
  }
  // Clamp insets to non-negative; swap opposite sides if the image is flipped.
  let raw_l = if insets.left > 0.0 { insets.left } else { 0.0 }
  let raw_r = if insets.right > 0.0 { insets.right } else { 0.0 }
  let raw_b = if insets.bottom > 0.0 { insets.bottom } else { 0.0 }
  let raw_t = if insets.top > 0.0 { insets.top } else { 0.0 }
  let (il0, ir0) = if s.flip_x { (raw_r, raw_l) } else { (raw_l, raw_r) }
  let (ib0, it0) = if s.flip_y { (raw_t, raw_b) } else { (raw_b, raw_t) }
  // Source-space insets cannot exceed the untrimmed source size. When
  // opposite insets meet or exceed the source dimension, there is no center
  // slice in source space, so partition the destination span directly between
  // the two end caps to avoid leaving an empty gap in the middle.
  let (il, ir, dl, dr) = if il0 + ir0 >= sw {
    let k = sw / (il0 + ir0)
    let il = il0 * k
    let ir = sw - il
    let dl = w * (il / sw)
    (il, ir, dl, w - dl)
  } else if il0 + ir0 > w {
    let k = w / (il0 + ir0)
    (il0, ir0, il0 * k, ir0 * k)
  } else {
    (il0, ir0, il0, ir0)
  }
  let (ib, it, db, dt) = if ib0 + it0 >= sh {
    let k = sh / (ib0 + it0)
    let ib = ib0 * k
    let it = sh - ib
    let db = h * (ib / sh)
    (ib, it, db, h - db)
  } else if ib0 + it0 > h {
    let k = h / (ib0 + it0)
    (ib0, it0, ib0 * k, it0 * k)
  } else {
    (ib0, it0, ib0, it0)
  }
  let sxs : FixedArray[Double] = [0.0, il, sw - ir, sw]
  let sys : FixedArray[Double] = [0.0, ib, sh - it, sh]
  let dxs : FixedArray[Double] = [0.0, dl, w - dr, w]
  let dys : FixedArray[Double] = [0.0, db, h - dt, h]
  let (fx0, fy0, fx1, fy1) = s.packed_bounds()
  let corners = s.uv_corners()
  for row in 0..<3 {
    let dy0 = dys[row]
    let dy1 = dys[row + 1]
    let sy0 = sys[row]
    let sy1 = sys[row + 1]
    if dy1 <= dy0 || sy1 <= sy0 {
      continue
    }
    let iy0 = if sy0 > fy0 { sy0 } else { fy0 }
    let iy1 = if sy1 < fy1 { sy1 } else { fy1 }
    if iy1 <= iy0 {
      continue
    }
    let ry0 = dy0 + (iy0 - sy0) / (sy1 - sy0) * (dy1 - dy0)
    let ry1 = dy0 + (iy1 - sy0) / (sy1 - sy0) * (dy1 - dy0)
    let v0 = (iy0 - fy0) / fh
    let v1 = (iy1 - fy0) / fh
    for col in 0..<3 {
      let dx0 = dxs[col]
      let dx1 = dxs[col + 1]
      let sx0 = sxs[col]
      let sx1 = sxs[col + 1]
      if dx1 <= dx0 || sx1 <= sx0 {
        continue
      }
      let ix0 = if sx0 > fx0 { sx0 } else { fx0 }
      let ix1 = if sx1 < fx1 { sx1 } else { fx1 }
      if ix1 <= ix0 {
        continue
      }
      let rx0 = dx0 + (ix0 - sx0) / (sx1 - sx0) * (dx1 - dx0)
      let rx1 = dx0 + (ix1 - sx0) / (sx1 - sx0) * (dx1 - dx0)
      let u0 = (ix0 - fx0) / fw
      let u1 = (ix1 - fx0) / fw
      let uv : FixedArray[(Double, Double)] = [
        uv_bilerp(corners, u0, v0),
        uv_bilerp(corners, u1, v0),
        uv_bilerp(corners, u1, v1),
        uv_bilerp(corners, u0, v1),
      ]
      out.push(
        @render.quad_uv(
          world,
          @math.Rect(rx0, ry0, rx1 - rx0, ry1 - ry0),
          uv,
          color~,
        ),
      )
    }
  }
  out
}
