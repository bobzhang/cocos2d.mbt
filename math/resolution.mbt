///|
/// How a game's logical `design` resolution maps into a physical `viewport` of
/// any aspect ratio (cocos2d-x `ResolutionPolicy`).
#derive(Debug, Eq, Hash, ToJson)
pub(all) enum ResolutionPolicy {
  /// Uniform scale so the entire `design` area fits inside the viewport; excess
  /// area along the wider/taller axis is letterboxed/pillarboxed.
  ShowAll
  /// Uniform scale so the viewport is completely filled with no bars; edges of
  /// `design` along the overflow axis are cropped.
  NoBorder
  /// Uniform scale matching `design.width`; visible world height adapts to the
  /// viewport's aspect ratio.
  FixedWidth
  /// Uniform scale matching `design.height`; visible world width adapts to the
  /// viewport's aspect ratio.
  FixedHeight
  /// Non-uniform scale stretching `design` to fill the viewport exactly.
  ExactFit
}

///|
/// Pure result of fitting a `design` size into a `viewport` under a
/// `ResolutionPolicy`.
#derive(Debug, Eq, ToJson)
pub(all) struct ViewportFit {
  /// Screen pixels per world unit on each axis (`x == y` for uniform policies;
  /// may differ for `ExactFit`).
  scale : Vec2
  /// World-space size visible across the whole viewport.
  visible : Size
  /// World-space size of the active design area when letterboxing (`Some` for
  /// `ShowAll`), or `None` when the whole viewport is live world space.
  clip : Size?
  /// Screen-space rectangle (in viewport pixels, origin bottom-left) occupied
  /// by the fitted content.
  viewport_rect : Rect
}

///|
/// Compute scale, visible world size, optional letterbox clip size, and screen
/// viewport rectangle for `design` inside `viewport`.
pub fn ResolutionPolicy::fit(
  self : ResolutionPolicy,
  design : Size,
  viewport : Size,
) -> ViewportFit {
  let dw = if design.width > 0.0 && !design.width.is_nan() {
    design.width
  } else {
    1.0
  }
  let dh = if design.height > 0.0 && !design.height.is_nan() {
    design.height
  } else {
    1.0
  }
  let vw = if viewport.width > 0.0 && !viewport.width.is_nan() {
    viewport.width
  } else {
    1.0
  }
  let vh = if viewport.height > 0.0 && !viewport.height.is_nan() {
    viewport.height
  } else {
    1.0
  }
  let sx = vw / dw
  let sy = vh / dh
  match self {
    ShowAll => {
      let s = @cmp.minimum(sx, sy)
      let rw = dw * s
      let rh = dh * s
      {
        scale: Vec2(s, s),
        visible: Size(vw / s, vh / s),
        clip: Some(Size(dw, dh)),
        viewport_rect: Rect((vw - rw) / 2.0, (vh - rh) / 2.0, rw, rh),
      }
    }
    NoBorder => {
      let s = @cmp.maximum(sx, sy)
      {
        scale: Vec2(s, s),
        visible: Size(vw / s, vh / s),
        clip: None,
        viewport_rect: Rect(0.0, 0.0, vw, vh),
      }
    }
    FixedWidth =>
      {
        scale: Vec2(sx, sx),
        visible: Size(dw, vh / sx),
        clip: None,
        viewport_rect: Rect(0.0, 0.0, vw, vh),
      }
    FixedHeight =>
      {
        scale: Vec2(sy, sy),
        visible: Size(vw / sy, dh),
        clip: None,
        viewport_rect: Rect(0.0, 0.0, vw, vh),
      }
    ExactFit =>
      {
        scale: Vec2(sx, sy),
        visible: Size(dw, dh),
        clip: None,
        viewport_rect: Rect(0.0, 0.0, vw, vh),
      }
  }
}
