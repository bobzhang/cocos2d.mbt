///|
/// Draws one tile layer as a node's `Custom` visual. `textures` holds one
/// texture per tileset, in the map's tileset order. Changes to the layer
/// (`set_gid`) show up on the next frame; animated tiles advance automatically
/// when `Scene::update` runs.
pub struct TileLayerView {
  priv map : TileMap
  priv layer : TileLayer
  priv textures : Array[@arena.Handle[@render.Texture]]
  priv filter : @render.Filter
  priv has_animations : Bool
  priv mut elapsed : Double
}

///|
pub fn TileLayerView::new(
  map : TileMap,
  layer : TileLayer,
  textures : Array[@arena.Handle[@render.Texture]],
  filter~ : @render.Filter = Nearest,
) -> TileLayerView {
  let has_animations = map.tilesets.iter().any(ts => !ts.animations.is_empty())
  { map, layer, textures, filter, has_animations, elapsed: 0.0, }
}

///|
/// Current animation clock in seconds.
pub fn TileLayerView::time(self : TileLayerView) -> Double {
  self.elapsed
}

///|
/// Texture corners for a tile, honoring Tiled's flip bits: the diagonal flip
/// (x/y swap) first, then horizontal, then vertical — Tiled's documented
/// order. Corner order: bottom-left, bottom-right, top-right, top-left.
fn corners(
  src : @math.Rect,
  size : @math.Size,
  raw : UInt32,
) -> FixedArray[(Double, Double)] {
  let l = src.min_x() / size.width
  let r = src.max_x() / size.width
  let t = src.min_y() / size.height
  let b = src.max_y() / size.height
  // Quad corners: bottom-left, bottom-right, top-right, top-left.
  let mut bl = (l, b)
  let mut br = (r, b)
  let mut tr = (r, t)
  let mut tl = (l, t)
  if (raw & FLIP_D) != 0 {
    // Swap x and y: the anti-diagonal corners trade places.
    let x = bl
    bl = tr
    tr = x
  }
  if (raw & FLIP_H) != 0 {
    let x = bl
    bl = br
    br = x
    let y = tl
    tl = tr
    tr = y
  }
  if (raw & FLIP_V) != 0 {
    let x = bl
    bl = tl
    tl = x
    let y = br
    br = tr
    tr = y
  }
  [bl, br, tr, tl]
}

///|
fn clamp_i(v : Int32, lo : Int32, hi : Int32) -> Int32 {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
fn TileLayerView::max_overhang(self : TileLayerView) -> (Double, Double) {
  let mut extra_w = 0.0
  let mut extra_h = 0.0
  for ts in self.map.tilesets {
    let dw = ts.tile_size.width - self.map.tile_size.width
    let dh = ts.tile_size.height - self.map.tile_size.height
    if dw > extra_w {
      extra_w = dw
    }
    if dh > extra_h {
      extra_h = dh
    }
  }
  (extra_w, extra_h)
}

///|
fn TileLayerView::draw_cell(
  self : TileLayerView,
  ctx : @scene.DrawContext,
  col : Int32,
  row : Int32,
  color : UInt32,
  vis : @math.Rect?,
) -> Unit {
  let raw = self.layer.raw(col, row)
  let gid = (raw & GID_MASK).reinterpret_as_int()
  guard self.map.tileset_index(gid) is Some((index, tile_id)) &&
    self.textures.get(index) is Some(tex) else {
    return
  }
  let ts = self.map.tilesets[index]
  let origin = self.map.cell_origin(col, row)
  // Tiles taller or wider than the grid extend up and right from their cell's
  // bottom-left corner, as Tiled draws them.
  let dest = @math.Rect(
    origin.x,
    origin.y,
    ts.tile_size.width,
    ts.tile_size.height,
  )
  if vis is Some(r) && !dest.intersects(r) {
    return
  }
  let display_id = if self.has_animations {
    ts.animated_tile(tile_id, self.elapsed)
  } else {
    tile_id
  }
  ctx.push(
    Quad(
      @render.Material(texture=tex, filter=self.filter),
      @render.quad_uv(
        ctx.world,
        dest,
        corners(ts.source(display_id), ts.image_size, raw),
        color~,
      ),
    ),
  )
}

///|
/// Compute inclusive `(c0, c1, r0, r1)` cell bounds overlapping `vis`
/// (in node-local coordinates).
fn TileLayerView::visible_bounds(
  self : TileLayerView,
  vis : @math.Rect,
) -> (Int32, Int32, Int32, Int32) {
  let w = self.layer.width
  let h = self.layer.height
  let tw = self.map.tile_size.width
  let th = self.map.tile_size.height
  let (extra_w, extra_h) = self.max_overhang()
  match self.map.orientation {
    Orthogonal => {
      let c0 = clamp_i(((vis.min_x() - extra_w) / tw).floor().to_int(), 0, w)
      let c1 = clamp_i((vis.max_x() / tw).ceil().to_int() - 1, -1, w - 1)
      let fb0 = ((vis.min_y() - extra_h) / th).floor().to_int()
      let fb1 = (vis.max_y() / th).ceil().to_int() - 1
      let r0 = clamp_i(self.map.height - 1 - fb1, 0, h)
      let r1 = clamp_i(self.map.height - 1 - fb0, -1, h - 1)
      (c0, c1, r0, r1)
    }
    Isometric => {
      let hw = tw / 2.0
      let hh = th / 2.0
      let mh = self.map.height
      let mw = self.map.width
      let a_min = (vis.min_x() - tw - extra_w) / hw - (mh - 1).to_double()
      let a_max = vis.max_x() / hw - (mh - 1).to_double()
      let b_min = (mw + mh - 2).to_double() - vis.max_y() / hh
      let b_max = (mw + mh - 2).to_double() - (vis.min_y() - th - extra_h) / hh
      let c0 = clamp_i(((a_min + b_min) / 2.0).floor().to_int(), 0, w)
      let c1 = clamp_i(((a_max + b_max) / 2.0).ceil().to_int(), -1, w - 1)
      let r0 = clamp_i(((b_min - a_max) / 2.0).floor().to_int(), 0, h)
      let r1 = clamp_i(((b_max - a_min) / 2.0).ceil().to_int(), -1, h - 1)
      (c0, c1, r0, r1)
    }
    Staggered(axis=Y, ..) => {
      let hh = th / 2.0
      let c0 = clamp_i(
        ((vis.min_x() - extra_w - tw / 2.0) / tw).floor().to_int(),
        0,
        w,
      )
      let c1 = clamp_i((vis.max_x() / tw).ceil().to_int() - 1, -1, w - 1)
      let fb0 = ((vis.min_y() - th - extra_h) / hh).floor().to_int()
      let fb1 = (vis.max_y() / hh).ceil().to_int() - 1
      let r0 = clamp_i(self.map.height - 1 - fb1, 0, h)
      let r1 = clamp_i(self.map.height - 1 - fb0, -1, h - 1)
      (c0, c1, r0, r1)
    }
    Staggered(axis=X, ..) => {
      let hw = tw / 2.0
      let c0 = clamp_i(
        ((vis.min_x() - tw - extra_w) / hw).floor().to_int(),
        0,
        w,
      )
      let c1 = clamp_i((vis.max_x() / hw).ceil().to_int() - 1, -1, w - 1)
      let fb0 = ((vis.min_y() - th - extra_h) / th).floor().to_int()
      let fb1 = ((vis.max_y() + th / 2.0) / th).ceil().to_int()
      let r0 = clamp_i(self.map.height - 1 - fb1, 0, h)
      let r1 = clamp_i(self.map.height - 1 - fb0, -1, h - 1)
      (c0, c1, r0, r1)
    }
  }
}

///|
pub impl @scene.Draw for TileLayerView with fn animated(self) {
  self.has_animations
}

///|
pub impl @scene.Draw for TileLayerView with fn update(self, ctx) {
  if ctx.dt > 0.0 && !ctx.dt.is_nan() {
    self.elapsed += ctx.dt
  }
}

///|
pub impl @scene.Draw for TileLayerView with fn draw(self, ctx) {
  let layer = self.layer
  if !layer.visible || layer.width <= 0 || layer.height <= 0 {
    return
  }
  let vis = ctx.visible_local()
  if vis is Some(r) && (r.size.width <= 0.0 || r.size.height <= 0.0) {
    return
  }
  let color = ctx.color
    .with_alpha(ctx.color.a * layer.opacity)
    .to_rgba8(premultiply=true)
  let (c0, c1, r0, r1) = match vis {
    Some(r) => self.visible_bounds(r)
    None => (0, layer.width - 1, 0, layer.height - 1)
  }
  if c0 > c1 || r0 > r1 {
    return
  }
  match self.map.orientation {
    Isometric =>
      // Painter's order: draw along increasing depth diagonals `d = col + row`
      // (back to front), left to right (`col` increasing) within each diagonal,
      // so overlapping wide tiles always paint in true depth order.
      for d in (c0 + r0)..<=(c1 + r1) {
        let col_lo = if c0 > d - r1 { c0 } else { d - r1 }
        let col_hi = if c1 < d - r0 { c1 } else { d - r0 }
        for col in col_lo..<=col_hi {
          let row = d - col
          self.draw_cell(ctx, col, row, color, vis)
        }
      }
    Staggered(axis=X, index~) =>
      // Painter's order: within each row, non-staggered columns sit higher
      // (further back) than staggered columns, so draw them first.
      for row in r0..<=r1 {
        for col in c0..<=c1 {
          if !is_staggered(col, index) {
            self.draw_cell(ctx, col, row, color, vis)
          }
        }
        for col in c0..<=c1 {
          if is_staggered(col, index) {
            self.draw_cell(ctx, col, row, color, vis)
          }
        }
      }
    _ =>
      for row in r0..<=r1 {
        for col in c0..<=c1 {
          self.draw_cell(ctx, col, row, color, vis)
        }
      }
  }
}

///|
/// Spawn one node per tile layer (in map order, so later layers draw on
/// top), under `parent`. Returns the layer nodes by name.
pub fn spawn_layers(
  scene : @scene.Scene,
  map : TileMap,
  textures : Array[@arena.Handle[@render.Texture]],
  parent? : @scene.NodeId,
  filter~ : @render.Filter = Nearest,
) -> Map[String, @scene.NodeId] {
  let out : Map[String, @scene.NodeId] = Map([])
  for l in map.layers {
    if l is Tiles(t) {
      let view = TileLayerView::new(map, t, textures, filter~)
      out[t.name] = scene.spawn(
        parent?,
        visual=Custom(view),
        size=map.pixel_size(),
        name=t.name,
      )
    }
  }
  out
}
