///|
/// How a `ProgressBar` fills from `0.0` to `1.0`.
#derive(Debug, Eq)
pub(all) enum FillMode {
  LeftToRight
  RightToLeft
  BottomToTop
  TopToBottom
  /// Clockwise pie wedge starting at 12 o'clock (cocos `ProgressTimer` radial).
  RadialCW
  /// Counter-clockwise pie wedge starting at 12 o'clock.
  RadialCCW
}

///|
priv struct BarDraw {
  track : @scene.Visual?
  track_color : @math.Color
  fill : @scene.Visual
  fill_color : @math.Color
  padding : @scene.Insets
  mut value : Double
  mut mode : FillMode
}

///|
fn draw_visual_in_rect(
  ctx : @scene.DrawContext,
  vis : @scene.Visual,
  rect : @math.Rect,
  color : @math.Color,
) -> Unit {
  let w = rect.size.width
  let h = rect.size.height
  if w <= 0.0 || h <= 0.0 || color.a <= 0.0 {
    return
  }
  let world = ctx.world * @math.Affine::translation(rect.origin)
  let rgba = color.to_rgba8(premultiply=true)
  match vis {
    Empty => ()
    Solid =>
      ctx.push(
        Quad(
          @render.Material(),
          @render.quad(world, @math.Rect(0, 0, w, h), color=rgba),
        ),
      )
    Sprite(img) =>
      ctx.push(
        Quad(
          @render.Material(
            texture=img.texture,
            blend=img.blend,
            filter=img.filter,
          ),
          img.quad(world, rect.size, rgba),
        ),
      )
    NineSlice(img, insets) => {
      let mat = @render.Material(
        texture=img.texture,
        blend=img.blend,
        filter=img.filter,
      )
      for q in img.nine_slice_quads(insets, world, rect.size, rgba) {
        ctx.push(Quad(mat, q))
      }
    }
    Custom(d) => d.draw(ctx.sub(world~, size=rect.size, color~))
  }
}

///|
/// Normalized bounds `(fx0, fy0, fx1, fy1)` of an `Image`'s packed frame
/// inside its untrimmed `source_size` box `[0..1] × [0..1]` (bottom-left
/// origin), honoring `flip_x` and `flip_y`.
fn packed_norm_bounds(img : @scene.Image) -> (Double, Double, Double, Double) {
  let fw = img.frame.size.width
  let fh = img.frame.size.height
  let sw = if img.source_size.width > 0.0 { img.source_size.width } else { fw }
  let sh = if img.source_size.height > 0.0 {
    img.source_size.height
  } else {
    fh
  }
  if sw <= 0.0 || sh <= 0.0 || fw <= 0.0 || fh <= 0.0 {
    return (0.0, 0.0, 0.0, 0.0)
  }
  let ox = if img.flip_x { sw - img.offset.x - fw } else { img.offset.x }
  let oy_top = if img.flip_y { sh - img.offset.y - fh } else { img.offset.y }
  let fy0 = sh - oy_top - fh
  (ox / sw, fy0 / sh, (ox + fw) / sw, (fy0 + fh) / sh)
}

///|
/// Clip a 2D convex polygon against one axis-aligned half-plane.
fn clip_poly(
  poly : Array[(Double, Double)],
  inside : ((Double, Double)) -> Bool,
  intersect : ((Double, Double), (Double, Double)) -> (Double, Double),
) -> Array[(Double, Double)] {
  let n = poly.length()
  if n == 0 {
    return []
  }
  let out : Array[(Double, Double)] = []
  let mut prev = poly[n - 1]
  let mut prev_in = inside(prev)
  for cur in poly {
    let cur_in = inside(cur)
    if cur_in {
      if !prev_in {
        out.push(intersect(prev, cur))
      }
      out.push(cur)
    } else if prev_in {
      out.push(intersect(prev, cur))
    }
    prev = cur
    prev_in = cur_in
  }
  out
}

///|
/// Clip a triangle against `[x0..x1] × [y0..y1]`.
fn clip_tri_to_rect(
  a : (Double, Double),
  b : (Double, Double),
  c : (Double, Double),
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
) -> Array[(Double, Double)] {
  let lerp_x = (bound : Double) => {
    (p : (Double, Double), q : (Double, Double)) => {
      let dx = q.0 - p.0
      let t = if dx == 0.0 { 0.0 } else { (bound - p.0) / dx }
      (bound, p.1 + (q.1 - p.1) * t)
    }
  }
  let lerp_y = (bound : Double) => {
    (p : (Double, Double), q : (Double, Double)) => {
      let dy = q.1 - p.1
      let t = if dy == 0.0 { 0.0 } else { (bound - p.1) / dy }
      (p.0 + (q.0 - p.0) * t, bound)
    }
  }
  let mut poly : Array[(Double, Double)] = [a, b, c]
  poly = clip_poly(poly, p => p.0 >= x0, lerp_x(x0))
  poly = clip_poly(poly, p => p.0 <= x1, lerp_x(x1))
  poly = clip_poly(poly, p => p.1 >= y0, lerp_y(y0))
  poly = clip_poly(poly, p => p.1 <= y1, lerp_y(y1))
  poly
}

///|
fn draw_radial(
  ctx : @scene.DrawContext,
  vis : @scene.Visual,
  inner : @math.Rect,
  color : @math.Color,
  value : Double,
  cw : Bool,
) -> Unit {
  if value <= 0.0 ||
    inner.size.width <= 0.0 ||
    inner.size.height <= 0.0 ||
    color.a <= 0.0 {
    return
  }
  let rgba = color.to_rgba8(premultiply=true)
  let (mat, img_opt) : (@render.Material, @scene.Image?) = match vis {
    Solid => (@render.Material(), None)
    Sprite(img) | NineSlice(img, _) =>
      (
        @render.Material(
          texture=img.texture,
          blend=img.blend,
          filter=img.filter,
        ),
        Some(img),
      )
    Empty | Custom(_) => return
  }
  let (fx0, fy0, fx1, fy1) = match img_opt {
    Some(img) => packed_norm_bounds(img)
    None => (0.0, 0.0, 1.0, 1.0)
  }
  let fw = fx1 - fx0
  let fh = fy1 - fy0
  if fw <= 0.0 || fh <= 0.0 {
    return
  }
  let mk_vert = (nx : Double, ny : Double) => {
    let p = ctx.world.apply({
      x: inner.origin.x + nx * inner.size.width,
      y: inner.origin.y + ny * inner.size.height,
    })
    let (u, v) = match img_opt {
      Some(img) => img.uv_at((nx - fx0) / fw, (ny - fy0) / fh)
      None => (0.0, 0.0)
    }
    ({ x: p.x, y: p.y, u, v, color: rgba, } : @render.Vertex)
  }
  // Perimeter points in unit square [0..1] × [0..1] starting at top-center.
  let perimeter : Array[(Double, Double)] = [(0.5, 1.0)]
  let corners : FixedArray[(Double, (Double, Double))] = if cw {
    [
      (0.125, (1.0, 1.0)),
      (0.375, (1.0, 0.0)),
      (0.625, (0.0, 0.0)),
      (0.875, (0.0, 1.0)),
    ]
  } else {
    [
      (0.125, (0.0, 1.0)),
      (0.375, (0.0, 0.0)),
      (0.625, (1.0, 0.0)),
      (0.875, (1.0, 1.0)),
    ]
  }
  for c in corners {
    if value > c.0 {
      perimeter.push(c.1)
    }
  }
  if value >= 1.0 {
    perimeter.push((0.5, 1.0))
  } else {
    let theta = value * 2.0 * @libm.PI
    let dx = if cw { @libm.sin(theta) } else { -@libm.sin(theta) }
    let dy = @libm.cos(theta)
    let m = if dx.abs() > dy.abs() { dx.abs() } else { dy.abs() }
    let t = if m > 0.0 { 0.5 / m } else { 0.5 }
    perimeter.push((0.5 + dx * t, 0.5 + dy * t))
  }
  let verts : Array[@render.Vertex] = []
  let indices : Array[Int32] = []
  let center = (0.5, 0.5)
  let needs_clip = fx0 > 0.0 || fy0 > 0.0 || fx1 < 1.0 || fy1 < 1.0
  if !needs_clip {
    verts.push(mk_vert(center.0, center.1))
    for pt in perimeter {
      verts.push(mk_vert(pt.0, pt.1))
    }
    for i in 1..<(verts.length() - 1) {
      indices.push(0)
      indices.push(i)
      indices.push(i + 1)
    }
  } else {
    for i in 0..<(perimeter.length() - 1) {
      let poly = clip_tri_to_rect(
        center,
        perimeter[i],
        perimeter[i + 1],
        fx0,
        fy0,
        fx1,
        fy1,
      )
      if poly.length() >= 3 {
        let base = verts.length()
        for pt in poly {
          verts.push(mk_vert(pt.0, pt.1))
        }
        for k in 1..<(poly.length() - 1) {
          indices.push(base)
          indices.push(base + k)
          indices.push(base + k + 1)
        }
      }
    }
  }
  if !indices.is_empty() {
    ctx.push(Triangles(mat, verts, indices))
  }
}

///|
impl @scene.Draw for BarDraw with fn draw(self, ctx) {
  let w = ctx.size.width
  let h = ctx.size.height
  if w <= 0.0 || h <= 0.0 {
    return
  }
  // Track background, tinted by node color/opacity.
  if self.track is Some(tr) {
    draw_visual_in_rect(
      ctx,
      tr,
      @math.Rect(0, 0, w, h),
      self.track_color * ctx.color,
    )
  }
  let v = self.value.clamp(min=0.0, max=1.0)
  if v <= 0.0 {
    return
  }
  let pl = if self.padding.left > 0.0 { self.padding.left } else { 0.0 }
  let pr = if self.padding.right > 0.0 { self.padding.right } else { 0.0 }
  let pb = if self.padding.bottom > 0.0 { self.padding.bottom } else { 0.0 }
  let pt = if self.padding.top > 0.0 { self.padding.top } else { 0.0 }
  let iw = w - pl - pr
  let ih = h - pb - pt
  if iw <= 0.0 || ih <= 0.0 {
    return
  }
  let inner = @math.Rect(pl, pb, iw, ih)
  let fill_col = self.fill_color * ctx.color
  match self.mode {
    RadialCW => draw_radial(ctx, self.fill, inner, fill_col, v, true)
    RadialCCW => draw_radial(ctx, self.fill, inner, fill_col, v, false)
    LeftToRight | RightToLeft | BottomToTop | TopToBottom => {
      let (rect, u0, u1, v0, v1) = match self.mode {
        LeftToRight => (@math.Rect(pl, pb, iw * v, ih), 0.0, v, 0.0, 1.0)
        RightToLeft =>
          (
            @math.Rect(pl + iw * (1.0 - v), pb, iw * v, ih),
            1.0 - v,
            1.0,
            0.0,
            1.0,
          )
        BottomToTop => (@math.Rect(pl, pb, iw, ih * v), 0.0, 1.0, 0.0, v)
        TopToBottom =>
          (
            @math.Rect(pl, pb + ih * (1.0 - v), iw, ih * v),
            0.0,
            1.0,
            1.0 - v,
            1.0,
          )
        _ => (inner, 0.0, 1.0, 0.0, 1.0)
      }
      match self.fill {
        Sprite(img) => {
          let (fx0, fy0, fx1, fy1) = packed_norm_bounds(img)
          let fw = fx1 - fx0
          let fh = fy1 - fy0
          let ix0 = if u0 > fx0 { u0 } else { fx0 }
          let ix1 = if u1 < fx1 { u1 } else { fx1 }
          let iy0 = if v0 > fy0 { v0 } else { fy0 }
          let iy1 = if v1 < fy1 { v1 } else { fy1 }
          if fw > 0.0 && fh > 0.0 && ix1 > ix0 && iy1 > iy0 {
            let crop_rect = @math.Rect(
              pl + ix0 * iw,
              pb + iy0 * ih,
              (ix1 - ix0) * iw,
              (iy1 - iy0) * ih,
            )
            let nu0 = (ix0 - fx0) / fw
            let nu1 = (ix1 - fx0) / fw
            let nv0 = (iy0 - fy0) / fh
            let nv1 = (iy1 - fy0) / fh
            let mat = @render.Material(
              texture=img.texture,
              blend=img.blend,
              filter=img.filter,
            )
            let uv : FixedArray[(Double, Double)] = [
              img.uv_at(nu0, nv0),
              img.uv_at(nu1, nv0),
              img.uv_at(nu1, nv1),
              img.uv_at(nu0, nv1),
            ]
            ctx.push(
              Quad(
                mat,
                @render.quad_uv(
                  ctx.world,
                  crop_rect,
                  uv,
                  color=fill_col.to_rgba8(premultiply=true),
                ),
              ),
            )
          }
        }
        vis => draw_visual_in_rect(ctx, vis, rect, fill_col)
      }
    }
  }
}

///|
/// A progress bar widget supporting horizontal/vertical bar modes (with UV
/// cropping for sprites and proportional scaling for `NineSlice`) as well as
/// clockwise and counter-clockwise radial fills.
pub struct ProgressBar {
  node : @scene.NodeId
  priv scene : @scene.Scene
  priv state : BarDraw
}

///|
pub fn ProgressBar::ProgressBar(
  scene : @scene.Scene,
  size~ : @math.Size,
  value~ : Double = 1.0,
  mode~ : FillMode = LeftToRight,
  track? : @scene.Visual,
  track_color~ : @math.Color = @math.Color::rgb8(36, 40, 56),
  fill~ : @scene.Visual = Solid,
  fill_color~ : @math.Color = @math.Color::rgb8(80, 210, 130),
  padding~ : @scene.Insets = @scene.Insets::uniform(0.0),
  pos~ : @math.Vec2 = @math.zero,
  anchor~ : @math.Vec2 = { x: 0.5, y: 0.5, },
  parent? : @scene.NodeId,
  z~ : Int32 = 0,
  name~ : String = "",
) -> ProgressBar {
  let state : BarDraw = {
    track,
    track_color,
    fill,
    fill_color,
    padding,
    value: value.clamp(min=0.0, max=1.0),
    mode,
  }
  let node = scene.spawn(
    parent?,
    visual=Custom(state),
    pos~,
    size~,
    anchor~,
    z~,
    name~,
  )
  { node, scene, state, }
}

///|
pub fn ProgressBar::node(self : ProgressBar) -> @scene.NodeId {
  self.node
}

///|
pub fn ProgressBar::value(self : ProgressBar) -> Double {
  self.state.value
}

///|
pub fn ProgressBar::set_value(self : ProgressBar, value : Double) -> Unit {
  self.state.value = value.clamp(min=0.0, max=1.0)
}

///|
pub fn ProgressBar::mode(self : ProgressBar) -> FillMode {
  self.state.mode
}

///|
pub fn ProgressBar::set_mode(self : ProgressBar, mode : FillMode) -> Unit {
  self.state.mode = mode
}

///|
pub fn ProgressBar::destroy(self : ProgressBar) -> Unit {
  self.scene.destroy(self.node)
}
