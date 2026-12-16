///|
/// A GPU texture's metadata. Pixel data and the GPU object belong to the
/// backend; the engine refers to textures by `Handle[Texture]`.
#derive(Debug, Eq)
pub(all) struct Texture {
  width : Int32
  height : Int32
}

///|
/// How a draw combines with what's already on screen. Vertex colors and
/// textures are premultiplied by alpha (backends must premultiply textures
/// at upload). GPU blend factors (src, dst) a backend should use are given.
#derive(Debug, Eq, Hash)
pub(all) enum Blend {
  /// Standard "over" compositing — `(ONE, ONE_MINUS_SRC_ALPHA)`.
  Normal
  /// Light-like — `(ONE, ONE)`.
  Additive
  /// Darkens — `(DST_COLOR, ONE_MINUS_SRC_ALPHA)`, so transparent texels
  /// leave the destination unchanged.
  Multiply
  /// Overwrites — blending off. Alpha is ignored.
  Opaque
}

///|
#derive(Debug, Eq, Hash)
pub(all) enum Filter {
  Linear
  Nearest
}

///|
/// Everything that forces a new GPU draw call when it changes. Equality is
/// structural, so batching can never merge two different materials by a
/// hash collision.
#derive(Debug, Eq, Hash)
pub(all) struct Material {
  /// `None` draws vertex colors only.
  texture : @arena.Handle[Texture]?
  blend : Blend
  filter : Filter
}

///|
pub fn Material::Material(
  texture? : @arena.Handle[Texture],
  blend~ : Blend = Normal,
  filter~ : Filter = Linear,
) -> Material {
  { texture, blend, filter, }
}

///|
/// A world-space vertex. `color` is premultiplied RGBA8 (`0xAABBGGRR`).
/// Texture coordinates follow GPU convention: `v = 0` is the top row of the
/// image.
#derive(Debug, Eq)
pub(all) struct Vertex {
  x : Double
  y : Double
  u : Double
  v : Double
  color : UInt32
}

///|
/// Stencil buffer state for a GPU draw op.
#derive(Debug, Eq, Hash)
pub(all) enum StencilState {
  /// Stencil test disabled; normal color writes.
  Off
  /// Write a mask shape (color writes off): where stencil == `level`, increment
  /// to `level + 1`. Fragments with alpha < `alpha_threshold` are discarded
  /// (`0.0` disables alpha testing).
  Write(level~ : Int32, alpha_threshold~ : Double)
  /// Erase a mask shape (color writes off): where stencil == `level`, decrement
  /// to `level - 1`. Fragments with alpha < `alpha_threshold` are discarded
  /// (`0.0` disables alpha testing).
  Erase(level~ : Int32, alpha_threshold~ : Double)
  /// Draw masked content (color writes on): pass only where stencil == `level`.
  Test(level~ : Int32)
}

///|
/// One drawing instruction, in painter's order (later draws on top).
#derive(Debug, Eq)
pub(all) enum DrawCmd {
  /// Four vertices, counter-clockwise from bottom-left.
  Quad(Material, FixedArray[Vertex])
  /// Arbitrary indexed triangles (indices are local to `verts`).
  Triangles(Material, Array[Vertex], Array[Int32])
  /// Restrict following draws to a world-space rectangle (nests by
  /// intersection) until the matching `PopClip`.
  PushClip(@math.Rect)
  PopClip
  /// Start defining a stencil mask. Subsequent draws write to the stencil
  /// buffer (no color) until `UseMask`. `alpha_threshold` discards stencil
  /// fragments with alpha below it (`0.0` disables alpha testing). When
  /// `inverted` is true, masked content draws *outside* the stencil shape.
  BeginMask(alpha_threshold~ : Double, inverted~ : Bool)
  /// Finish defining the stencil mask and start drawing masked content.
  UseMask
  /// Leave the current stencil mask, restoring the enclosing mask (if any).
  EndMask
}

///|
/// A backend operation in a `RenderPlan`.
#derive(Debug, Eq)
pub(all) enum GpuOp {
  /// Draw `count` indices starting at `first` with one material.
  Draw(material~ : Material, first~ : Int32, count~ : Int32)
  /// Set (or with `None`, disable) the world-space scissor rectangle.
  SetClip(@math.Rect?)
  /// Set stencil buffer test / write mode for following draws.
  SetStencil(StencilState)
}

///|
/// A whole frame as data: one vertex buffer, one index buffer and a short op
/// list. Backends consume it in a single call.
#derive(Debug, Eq)
pub(all) struct RenderPlan {
  clear : @math.Color
  /// World → normalized device coordinates (`-1..1`, y up).
  view : @math.Affine
  vertices : Array[Vertex]
  indices : Array[Int32]
  ops : Array[GpuOp]
}

///|
/// The four corners of `rect` (in local space) transformed by `world`, with
/// texture coordinates from `uv` (`0..1`, `v` down) and one color.
pub fn quad(
  world : @math.Affine,
  rect : @math.Rect,
  uv~ : @math.Rect = @math.Rect(0, 0, 1, 1),
  color~ : UInt32 = 0xFFFFFFFF,
) -> FixedArray[Vertex] {
  let corner = (x : Double, y : Double, u : Double, v : Double) => {
    let p = world.apply({ x, y, })
    { x: p.x, y: p.y, u, v, color, }
  }
  [
    corner(rect.min_x(), rect.min_y(), uv.min_x(), uv.max_y()),
    corner(rect.max_x(), rect.min_y(), uv.max_x(), uv.max_y()),
    corner(rect.max_x(), rect.max_y(), uv.max_x(), uv.min_y()),
    corner(rect.min_x(), rect.max_y(), uv.min_x(), uv.min_y()),
  ]
}

///|
/// Like `quad`, with an explicit texture coordinate `(u, v)` per corner, in
/// the order bottom-left, bottom-right, top-right, top-left — for rotated or
/// mirrored atlas frames.
pub fn quad_uv(
  world : @math.Affine,
  rect : @math.Rect,
  corners : FixedArray[(Double, Double)],
  color~ : UInt32 = 0xFFFFFFFF,
) -> FixedArray[Vertex] {
  let corner = (x : Double, y : Double, uv : (Double, Double)) => {
    let p = world.apply({ x, y, })
    { x: p.x, y: p.y, u: uv.0, v: uv.1, color, }
  }
  [
    corner(rect.min_x(), rect.min_y(), corners[0]),
    corner(rect.max_x(), rect.min_y(), corners[1]),
    corner(rect.max_x(), rect.max_y(), corners[2]),
    corner(rect.min_x(), rect.max_y(), corners[3]),
  ]
}

///|
/// A world-space clip rectangle → framebuffer pixels `(x, y, w, h)`, origin
/// bottom-left, rounded outward and clamped to the buffer — what a GPU
/// scissor wants. Backends share this so clipping matches everywhere.
pub fn scissor_pixels(
  view : @math.Affine,
  r : @math.Rect,
  buffer : @math.Size,
) -> (Int32, Int32, Int32, Int32) {
  if r.size.width <= 0.0 || r.size.height <= 0.0 {
    return (0, 0, 0, 0) // clips everything
  }
  let ndc = view.apply_rect(r)
  // Clamp before converting to Int (far-off rects can't overflow). The
  // tolerance keeps float noise (19.999999999999996) from costing a whole
  // pixel when rounding outward.
  let eps = 1.0e-6
  let px = (n : Double, size : Double, up : Bool) => {
    let p = ((n + 1.0) / 2.0 * size).clamp(min=0.0, max=size)
    let q = if up { (p - eps).ceil() } else { (p + eps).floor() }
    q.to_int()
  }
  let x0 = px(ndc.min_x(), buffer.width, false)
  let y0 = px(ndc.min_y(), buffer.height, false)
  let x1 = px(ndc.max_x(), buffer.width, true)
  let y1 = px(ndc.max_y(), buffer.height, true)
  (x0, y0, if x1 > x0 { x1 - x0 } else { 0 }, if y1 > y0 { y1 - y0 } else { 0 })
}
