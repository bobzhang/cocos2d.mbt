///|
/// Anything actions can animate. The scene's nodes implement this; `Props`
/// is a plain record implementation for tests and pure sampling.
pub(open) trait Target {
  fn pos(Self) -> @math.Vec2
  fn set_pos(Self, @math.Vec2) -> Unit
  fn rotation(Self) -> Double
  fn set_rotation(Self, Double) -> Unit
  fn scale(Self) -> @math.Vec2
  fn set_scale(Self, @math.Vec2) -> Unit
  fn opacity(Self) -> Double
  fn set_opacity(Self, Double) -> Unit
  fn color(Self) -> @math.Color
  fn set_color(Self, @math.Color) -> Unit
  fn set_visible(Self, Bool) -> Unit
  fn remove_self(Self) -> Unit
  fn frame(Self) -> Int32? = _
  fn set_frame(Self, Int32) -> Unit = _
}

///|
impl Target with fn frame(_self) {
  None
}

///|
impl Target with fn set_frame(_self, _frame) {
  ()
}

///|
/// The animatable properties of a node, as a plain record.
#derive(Debug, Eq, ToJson)
pub(all) struct Props {
  mut pos : @math.Vec2
  mut rotation : Double
  mut scale : @math.Vec2
  mut opacity : Double
  mut color : @math.Color
  mut visible : Bool
  mut removed : Bool
  mut frame : Int32
}

///|
pub fn Props::Props(
  pos~ : @math.Vec2 = @math.zero,
  rotation~ : Double = 0.0,
  scale~ : @math.Vec2 = @math.one,
  opacity~ : Double = 1.0,
  color~ : @math.Color = @math.white,
  visible~ : Bool = true,
  frame~ : Int32 = 0,
) -> Props {
  { pos, rotation, scale, opacity, color, visible, removed: false, frame, }
}

///|
pub fn Props::copy(self : Props) -> Props {
  { ..self, }
}

///|
pub impl Target for Props with fn pos(self) {
  self.pos
}

///|
pub impl Target for Props with fn set_pos(self, p) {
  self.pos = p
}

///|
pub impl Target for Props with fn rotation(self) {
  self.rotation
}

///|
pub impl Target for Props with fn set_rotation(self, r) {
  self.rotation = r
}

///|
pub impl Target for Props with fn scale(self) {
  self.scale
}

///|
pub impl Target for Props with fn set_scale(self, s) {
  self.scale = s
}

///|
pub impl Target for Props with fn opacity(self) {
  self.opacity
}

///|
pub impl Target for Props with fn set_opacity(self, o) {
  self.opacity = o
}

///|
pub impl Target for Props with fn color(self) {
  self.color
}

///|
pub impl Target for Props with fn set_color(self, c) {
  self.color = c
}

///|
pub impl Target for Props with fn set_visible(self, v) {
  self.visible = v
}

///|
pub impl Target for Props with fn remove_self(self) {
  self.removed = true
}

///|
pub impl Target for Props with fn frame(self) {
  Some(self.frame)
}

///|
pub impl Target for Props with fn set_frame(self, frame) {
  self.frame = frame
}
