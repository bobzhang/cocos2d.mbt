///|
#derive(Debug, Eq, Hash, ToJson)
pub(all) struct Size {
  width : Double
  height : Double
}

///|
pub fn Size::Size(width : Double, height : Double) -> Size {
  { width, height, }
}

///|
pub fn Size::to_vec2(self : Size) -> Vec2 {
  { x: self.width, y: self.height, }
}

///|
/// An axis-aligned rectangle; `origin` is the bottom-left corner (y-up).
#derive(Debug, Eq, Hash, ToJson)
pub(all) struct Rect {
  origin : Vec2
  size : Size
}

///|
pub fn Rect::Rect(
  x : Double,
  y : Double,
  width : Double,
  height : Double,
) -> Rect {
  { origin: { x, y, }, size: { width, height, }, }
}

///|
pub fn Rect::min_x(self : Rect) -> Double {
  self.origin.x
}

///|
pub fn Rect::min_y(self : Rect) -> Double {
  self.origin.y
}

///|
pub fn Rect::max_x(self : Rect) -> Double {
  self.origin.x + self.size.width
}

///|
pub fn Rect::max_y(self : Rect) -> Double {
  self.origin.y + self.size.height
}

///|
pub fn Rect::center(self : Rect) -> Vec2 {
  {
    x: self.origin.x + self.size.width / 2.0,
    y: self.origin.y + self.size.height / 2.0,
  }
}

///|
/// Inclusive of the min edges, exclusive of the max edges, so adjacent
/// rectangles never both contain a point.
pub fn Rect::contains(self : Rect, p : Vec2) -> Bool {
  p.x >= self.min_x() &&
  p.x < self.max_x() &&
  p.y >= self.min_y() &&
  p.y < self.max_y()
}

///|
pub fn Rect::intersects(self : Rect, other : Rect) -> Bool {
  self.min_x() < other.max_x() &&
  other.min_x() < self.max_x() &&
  self.min_y() < other.max_y() &&
  other.min_y() < self.max_y()
}

///|
/// The overlapping region, or `None` when the rectangles don't overlap.
pub fn Rect::intersection(self : Rect, other : Rect) -> Rect? {
  if !self.intersects(other) {
    return None
  }
  let x0 = @cmp.maximum(self.min_x(), other.min_x())
  let y0 = @cmp.maximum(self.min_y(), other.min_y())
  let x1 = @cmp.minimum(self.max_x(), other.max_x())
  let y1 = @cmp.minimum(self.max_y(), other.max_y())
  Some(Rect(x0, y0, x1 - x0, y1 - y0))
}

///|
/// The smallest rectangle containing both.
pub fn Rect::union(self : Rect, other : Rect) -> Rect {
  let x0 = @cmp.minimum(self.min_x(), other.min_x())
  let y0 = @cmp.minimum(self.min_y(), other.min_y())
  let x1 = @cmp.maximum(self.max_x(), other.max_x())
  let y1 = @cmp.maximum(self.max_y(), other.max_y())
  Rect(x0, y0, x1 - x0, y1 - y0)
}
