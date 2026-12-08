///|
/// A 2D vector / point. The engine uses a y-up coordinate system, like cocos2d-x.
#derive(Debug, Eq, Hash, ToJson)
pub(all) struct Vec2 {
  x : Double
  y : Double
}

///|
/// Construct a vector: `Vec2(3, 4)`.
pub fn Vec2::Vec2(x : Double, y : Double) -> Vec2 {
  { x, y, }
}

///|
pub let zero : Vec2 = { x: 0, y: 0, }

///|
pub let one : Vec2 = { x: 1, y: 1, }

///|
/// A vector with both components set to `v`.
pub fn Vec2::splat(v : Double) -> Vec2 {
  { x: v, y: v, }
}

///|
pub impl Add for Vec2 with fn add(a, b) {
  { x: a.x + b.x, y: a.y + b.y, }
}

///|
pub impl Sub for Vec2 with fn sub(a, b) {
  { x: a.x - b.x, y: a.y - b.y, }
}

///|
/// Component-wise product.
pub impl Mul for Vec2 with fn mul(a, b) {
  { x: a.x * b.x, y: a.y * b.y, }
}

///|
pub impl Neg for Vec2 with fn neg(a) {
  { x: -a.x, y: -a.y, }
}

///|
pub fn Vec2::scale(self : Vec2, k : Double) -> Vec2 {
  { x: self.x * k, y: self.y * k, }
}

///|
pub fn Vec2::dot(self : Vec2, other : Vec2) -> Double {
  self.x * other.x + self.y * other.y
}

///|
/// The z component of the 3D cross product; positive when `other` is
/// counter-clockwise from `self`.
pub fn Vec2::cross(self : Vec2, other : Vec2) -> Double {
  self.x * other.y - self.y * other.x
}

///|
pub fn Vec2::length(self : Vec2) -> Double {
  @libm.hypot(self.x, self.y)
}

///|
pub fn Vec2::distance(self : Vec2, other : Vec2) -> Double {
  (self - other).length()
}

///|
/// Unit vector in the same direction, or `zero` for the zero vector.
pub fn Vec2::normalize(self : Vec2) -> Vec2 {
  let len = self.length()
  if len == 0.0 {
    zero
  } else {
    self.scale(1.0 / len)
  }
}

///|
/// Linear interpolation; `t` is not clamped so easing overshoot is preserved.
pub fn Vec2::lerp(self : Vec2, to : Vec2, t : Double) -> Vec2 {
  { x: self.x + (to.x - self.x) * t, y: self.y + (to.y - self.y) * t, }
}

///|
/// Rotate counter-clockwise by `radians`.
pub fn Vec2::rotate(self : Vec2, radians : Double) -> Vec2 {
  let c = @libm.cos(radians)
  let s = @libm.sin(radians)
  { x: self.x * c - self.y * s, y: self.x * s + self.y * c, }
}

///|
/// Angle from the +x axis, counter-clockwise, in radians.
pub fn Vec2::angle(self : Vec2) -> Double {
  @libm.atan2(self.y, self.x)
}

///|
/// Approximate equality, for tests and float comparisons.
pub fn Vec2::approx_eq(
  self : Vec2,
  other : Vec2,
  eps~ : Double = 1.0e-9,
) -> Bool {
  (self.x - other.x).abs() <= eps && (self.y - other.y).abs() <= eps
}
