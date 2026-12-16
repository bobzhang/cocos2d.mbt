///|
/// A 2D camera: which part of the world is on screen.
#derive(Debug, Eq)
pub(all) struct Camera2D {
  /// World point shown at the center of the viewport.
  center : @math.Vec2
  /// Screen pixels per world unit horizontally (and vertically when `zoom_y == zoom`).
  zoom : Double
  /// Screen pixels per world unit vertically (allows non-uniform scaling for
  /// `ResolutionPolicy::ExactFit`; defaults to `zoom`).
  zoom_y : Double
  /// Viewport size in screen pixels.
  viewport : @math.Size
}

///|
/// A camera showing world rectangle `(0, 0, width, height)` at 1:1, the
/// cocos2d-x default (origin at bottom-left).
pub fn Camera2D::Camera2D(
  viewport : @math.Size,
  center? : @math.Vec2,
  zoom~ : Double = 1.0,
  zoom_y? : Double,
) -> Camera2D {
  let center = center.unwrap_or({
    x: viewport.width / 2.0,
    y: viewport.height / 2.0,
  })
  { center, zoom, zoom_y: zoom_y.unwrap_or(zoom), viewport, }
}

///|
/// World → normalized device coordinates (`-1..1`, y up).
pub fn Camera2D::view(self : Camera2D) -> @math.Affine {
  @math.Affine::scaling({
    x: 2.0 * self.zoom / self.viewport.width,
    y: 2.0 * self.zoom_y / self.viewport.height,
  }) *
  @math.Affine::translation(-self.center)
}

///|
/// Screen pixels (origin top-left, y down — as platforms report touches)
/// → world coordinates.
pub fn Camera2D::screen_to_world(self : Camera2D, p : @math.Vec2) -> @math.Vec2 {
  {
    x: self.center.x + (p.x - self.viewport.width / 2.0) / self.zoom,
    y: self.center.y + (self.viewport.height / 2.0 - p.y) / self.zoom_y,
  }
}

///|
/// Return a copy of the camera with uniform zoom on both axes.
pub fn Camera2D::with_zoom(self : Camera2D, zoom : Double) -> Camera2D {
  { ..self, zoom, zoom_y: zoom, }
}

///|
/// The world rectangle visible through the camera.
pub fn Camera2D::visible_rect(self : Camera2D) -> @math.Rect {
  let w = self.viewport.width / self.zoom
  let h = self.viewport.height / self.zoom_y
  @math.Rect(self.center.x - w / 2.0, self.center.y - h / 2.0, w, h)
}
