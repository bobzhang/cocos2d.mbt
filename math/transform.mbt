///|
/// A node's local transform, as in cocos2d-x `Node`: position of the anchor
/// point in the parent, rotation (radians, counter-clockwise — note cocos2d-x
/// uses clockwise degrees), scale, skew (radians), and the anchor as a
/// fraction of `size`.
#derive(Debug, Eq, ToJson)
pub(all) struct Transform2D {
  pos : Vec2
  rotation : Double
  scale : Vec2
  skew : Vec2
  anchor : Vec2
  size : Size
}

///|
pub fn Transform2D::Transform2D(
  pos~ : Vec2 = zero,
  rotation~ : Double = 0.0,
  scale~ : Vec2 = one,
  skew~ : Vec2 = zero,
  anchor~ : Vec2 = { x: 0.5, y: 0.5, },
  size~ : Size = { width: 0, height: 0, },
) -> Transform2D {
  { pos, rotation, scale, skew, anchor, size, }
}

///|
/// Node-to-parent matrix: `T(pos) * R(rotation) * K(skew) * S(scale) * T(-anchor * size)`.
pub fn Transform2D::to_affine(self : Transform2D) -> Affine {
  let anchor_pts = self.anchor * self.size.to_vec2()
  Affine::translation(self.pos) *
  Affine::rotation(self.rotation) *
  Affine::skewing(self.skew) *
  Affine::scaling(self.scale) *
  Affine::translation(-anchor_pts)
}
