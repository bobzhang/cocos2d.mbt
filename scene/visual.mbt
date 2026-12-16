///|
/// An image to draw: a texture, or a region (frame) of a texture atlas,
/// plus how to sample and blend it. Shown by `Visual::Sprite`.
#derive(Debug, Eq)
pub(all) struct Image {
  texture : @arena.Handle[@render.Texture]
  /// Size of the whole texture in pixels.
  texture_size : @math.Size
  /// The region to draw, in texture pixels with the origin at the image's
  /// top-left corner (the convention texture packers use). Its size is the
  /// image's own (unrotated) size.
  frame : @math.Rect
  /// The frame is stored rotated 90° clockwise in the texture (texture
  /// packers do this to fit more), occupying `frame.height × frame.width`.
  rotated : Bool
  /// For trimmed frames: where the frame sits inside the original,
  /// untrimmed image (from its top-left corner).
  offset : @math.Vec2
  /// The original image size before transparent borders were trimmed. The
  /// node draws the frame at `offset` inside a box of this size, so trimmed
  /// and untrimmed versions line up.
  source_size : @math.Size
  flip_x : Bool
  flip_y : Bool
  blend : @render.Blend
  filter : @render.Filter
}

///|
pub fn Image::Image(
  texture : @arena.Handle[@render.Texture],
  texture_size : @math.Size,
  frame? : @math.Rect,
  rotated~ : Bool = false,
  offset~ : @math.Vec2 = @math.zero,
  source_size? : @math.Size,
  flip_x~ : Bool = false,
  flip_y~ : Bool = false,
  blend~ : @render.Blend = Normal,
  filter~ : @render.Filter = Linear,
) -> Image {
  let frame = frame.unwrap_or(
    @math.Rect(0, 0, texture_size.width, texture_size.height),
  )
  let source_size = source_size.unwrap_or(frame.size)
  {
    texture,
    texture_size,
    frame,
    rotated,
    offset,
    source_size,
    flip_x,
    flip_y,
    blend,
    filter,
  }
}

///|
/// What a node draws. Engine-provided visuals are variants (exhaustively
/// handled by the renderer); `Custom` is the escape hatch.
pub(all) enum Visual {
  Empty
  Sprite(Image)
  /// A rectangle of the node's size filled with the node's color.
  Solid
  Custom(&Draw)
}

///|
/// User-defined drawing for `Custom` visuals.
///
/// Visuals that animate on their own (particle systems, animated tiles…)
/// return `true` from `animated` and implement `update`, which
/// `Scene::update` calls once per frame (the `Director` does that).
pub(open) trait Draw {
  fn draw(Self, DrawContext) -> Unit
  fn update(Self, UpdateContext) -> Unit = _
  fn animated(Self) -> Bool = _
}

///|
impl Draw with fn update(_self, _ctx) {
  ()
}

///|
impl Draw with fn animated(_self) {
  false
}

///|
/// What an animated custom visual gets each frame.
#derive(Debug)
pub(all) struct UpdateContext {
  /// Game time step, in seconds.
  dt : Double
  /// Node → world transform.
  world : @math.Affine
  /// The parent node's → world transform.
  parent : @math.Affine
}

///|
/// What a custom visual needs to draw itself. It deliberately has no access
/// to the scene, so drawing can't change the tree mid-traversal.
pub struct DrawContext {
  /// Node → world transform.
  world : @math.Affine
  /// The parent node's → world transform (for things that live in the
  /// parent's space, like `Relative` particles).
  parent : @math.Affine
  /// The node's content size.
  size : @math.Size
  /// The node's color with inherited opacity applied to alpha.
  color : @math.Color
  priv visible : @math.Rect?
  priv out : Array[@render.DrawCmd]
}

///|
/// The currently visible world-space rectangle (from the camera and any
/// enclosing clip), or `None` when drawing without viewport bounds.
pub fn DrawContext::visible(self : DrawContext) -> @math.Rect? {
  self.visible
}

///|
/// The currently visible rectangle mapped into node-local coordinates (the
/// axis-aligned bounding box of `visible()` under `world.inverse()`), or
/// `None` when drawing without viewport bounds or under a singular transform.
pub fn DrawContext::visible_local(self : DrawContext) -> @math.Rect? {
  match self.visible {
    None => None
    Some(r) =>
      if r.size.width <= 0.0 || r.size.height <= 0.0 {
        Some(@math.Rect(0, 0, 0, 0))
      } else {
        self.world.inverse().map(inv => inv.apply_rect(r))
      }
  }
}

///|
pub fn DrawContext::push(self : DrawContext, cmd : @render.DrawCmd) -> Unit {
  self.out.push(cmd)
}

///|
/// Fill a rectangle given in node-local coordinates.
pub fn DrawContext::fill_rect(
  self : DrawContext,
  rect : @math.Rect,
  color? : @math.Color,
  material~ : @render.Material = @render.Material(),
) -> Unit {
  let c = color.unwrap_or(self.color).to_rgba8(premultiply=true)
  self.out.push(Quad(material, @render.quad(self.world, rect, color=c)))
}
