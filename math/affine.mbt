///|
/// A 2D affine transform (the top two rows of a 3x3 matrix):
///
/// ```text
/// | a  c  tx |
/// | b  d  ty |
/// | 0  0  1  |
/// ```
///
/// Points are column vectors: `p' = (a*x + c*y + tx, b*x + d*y + ty)`.
#derive(Debug, Eq, Hash, ToJson)
pub(all) struct Affine {
  a : Double
  b : Double
  c : Double
  d : Double
  tx : Double
  ty : Double
}

///|
pub let identity : Affine = { a: 1, b: 0, c: 0, d: 1, tx: 0, ty: 0, }

///|
pub fn Affine::translation(v : Vec2) -> Affine {
  { ..identity, tx: v.x, ty: v.y, }
}

///|
/// Counter-clockwise rotation by `radians`.
pub fn Affine::rotation(radians : Double) -> Affine {
  let c = @libm.cos(radians)
  let s = @libm.sin(radians)
  { a: c, b: s, c: -s, d: c, tx: 0, ty: 0, }
}

///|
pub fn Affine::scaling(s : Vec2) -> Affine {
  { a: s.x, b: 0, c: 0, d: s.y, tx: 0, ty: 0, }
}

///|
/// Skew by angles (radians) along x and y.
pub fn Affine::skewing(skew : Vec2) -> Affine {
  { a: 1, b: @libm.tan(skew.y), c: @libm.tan(skew.x), d: 1, tx: 0, ty: 0, }
}

///|
/// `self * other`: apply `other` first, then `self`.
pub impl Mul for Affine with fn mul(m, n) {
  {
    a: m.a * n.a + m.c * n.b,
    b: m.b * n.a + m.d * n.b,
    c: m.a * n.c + m.c * n.d,
    d: m.b * n.c + m.d * n.d,
    tx: m.a * n.tx + m.c * n.ty + m.tx,
    ty: m.b * n.tx + m.d * n.ty + m.ty,
  }
}

///|
pub fn Affine::apply(self : Affine, p : Vec2) -> Vec2 {
  {
    x: self.a * p.x + self.c * p.y + self.tx,
    y: self.b * p.x + self.d * p.y + self.ty,
  }
}

///|
/// Transform a direction (ignores translation).
pub fn Affine::apply_vector(self : Affine, v : Vec2) -> Vec2 {
  { x: self.a * v.x + self.c * v.y, y: self.b * v.x + self.d * v.y, }
}

///|
pub fn Affine::determinant(self : Affine) -> Double {
  self.a * self.d - self.b * self.c
}

///|
/// The inverse transform, or `None` if the transform is singular
/// (e.g. a node scaled to zero), which makes it un-hit-testable.
pub fn Affine::inverse(self : Affine) -> Affine? {
  let det = self.determinant()
  if det.abs() < 1.0e-12 {
    return None
  }
  let inv = 1.0 / det
  Some({
    a: self.d * inv,
    b: -self.b * inv,
    c: -self.c * inv,
    d: self.a * inv,
    tx: (self.c * self.ty - self.d * self.tx) * inv,
    ty: (self.b * self.tx - self.a * self.ty) * inv,
  })
}

///|
/// The axis-aligned bounding box of `r` after transformation.
pub fn Affine::apply_rect(self : Affine, r : Rect) -> Rect {
  let ps = [
    self.apply({ x: r.min_x(), y: r.min_y(), }),
    self.apply({ x: r.max_x(), y: r.min_y(), }),
    self.apply({ x: r.min_x(), y: r.max_y(), }),
    self.apply({ x: r.max_x(), y: r.max_y(), }),
  ]
  let x0 = ps.fold(init=ps[0].x, (m, p) => @cmp.minimum(m, p.x))
  let y0 = ps.fold(init=ps[0].y, (m, p) => @cmp.minimum(m, p.y))
  let x1 = ps.fold(init=ps[0].x, (m, p) => @cmp.maximum(m, p.x))
  let y1 = ps.fold(init=ps[0].y, (m, p) => @cmp.maximum(m, p.y))
  Rect(x0, y0, x1 - x0, y1 - y0)
}

///|
pub fn Affine::approx_eq(
  self : Affine,
  other : Affine,
  eps~ : Double = 1.0e-9,
) -> Bool {
  (self.a - other.a).abs() <= eps &&
  (self.b - other.b).abs() <= eps &&
  (self.c - other.c).abs() <= eps &&
  (self.d - other.d).abs() <= eps &&
  (self.tx - other.tx).abs() <= eps &&
  (self.ty - other.ty).abs() <= eps
}
