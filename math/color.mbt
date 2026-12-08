///|
/// RGBA color with straight (non-premultiplied) alpha, components in 0..1.
#derive(Debug, Eq, Hash, ToJson)
pub(all) struct Color {
  r : Double
  g : Double
  b : Double
  a : Double
}

///|
pub fn Color::Color(
  r : Double,
  g : Double,
  b : Double,
  a~ : Double = 1.0,
) -> Color {
  { r, g, b, a, }
}

///|
/// From 8-bit components, e.g. `Color::rgb8(255, 128, 0)`.
pub fn Color::rgb8(r : Int32, g : Int32, b : Int32, a~ : Int32 = 255) -> Color {
  {
    r: r.to_double() / 255.0,
    g: g.to_double() / 255.0,
    b: b.to_double() / 255.0,
    a: a.to_double() / 255.0,
  }
}

///|
pub let white : Color = { r: 1, g: 1, b: 1, a: 1, }

///|
pub let black : Color = { r: 0, g: 0, b: 0, a: 1, }

///|
pub let transparent : Color = { r: 0, g: 0, b: 0, a: 0, }

///|
pub fn Color::with_alpha(self : Color, a : Double) -> Color {
  { ..self, a, }
}

///|
/// Component-wise interpolation; `t` is not clamped.
pub fn Color::lerp(self : Color, to : Color, t : Double) -> Color {
  {
    r: self.r + (to.r - self.r) * t,
    g: self.g + (to.g - self.g) * t,
    b: self.b + (to.b - self.b) * t,
    a: self.a + (to.a - self.a) * t,
  }
}

///|
/// Component-wise product (tinting / inherited color).
pub impl Mul for Color with fn mul(x, y) {
  { r: x.r * y.r, g: x.g * y.g, b: x.b * y.b, a: x.a * y.a, }
}

///|
fn to_byte(v : Double) -> UInt32 {
  let c = v.clamp(min=0.0, max=1.0)
  @libm.round(c * 255.0).to_int().reinterpret_as_uint()
}

///|
/// Pack into `0xAABBGGRR`, the little-endian RGBA8 layout GPUs expect in
/// vertex buffers. Alpha is premultiplied when `premultiply` is true.
pub fn Color::to_rgba8(self : Color, premultiply~ : Bool = false) -> UInt32 {
  let k = if premultiply { self.a } else { 1.0 }
  to_byte(self.r * k) |
  (to_byte(self.g * k) << 8) |
  (to_byte(self.b * k) << 16) |
  (to_byte(self.a) << 24)
}
