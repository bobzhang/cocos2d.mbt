///|
/// Draws one tile layer as a node's `Custom` visual. `textures` holds one
/// texture per tileset, in the map's tileset order. Changes to the layer
/// (`set_gid`) show up on the next frame.
pub struct TileLayerView {
  priv map : TileMap
  priv layer : TileLayer
  priv textures : Array[@arena.Handle[@render.Texture]]
  priv filter : @render.Filter
}

///|
pub fn TileLayerView::new(
  map : TileMap,
  layer : TileLayer,
  textures : Array[@arena.Handle[@render.Texture]],
  filter~ : @render.Filter = Nearest,
) -> TileLayerView {
  { map, layer, textures, filter, }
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
pub impl @scene.Draw for TileLayerView with fn draw(self, ctx) {
  let layer = self.layer
  if !layer.visible {
    return
  }
  let color = ctx.color
    .with_alpha(ctx.color.a * layer.opacity)
    .to_rgba8(premultiply=true)
  let th = self.map.tile_size.height
  for row in 0..<layer.height {
    for col in 0..<layer.width {
      let raw = layer.raw(col, row)
      let gid = (raw & GID_MASK).reinterpret_as_int()
      guard self.map.tileset_index(gid) is Some((index, tile_id)) &&
        self.textures.get(index) is Some(tex) else {
        continue
      }
      let ts = self.map.tilesets[index]
      // Tiles taller than the grid stick up from their cell's bottom edge,
      // as Tiled draws them.
      let dest = @math.Rect(
        col.to_double() * self.map.tile_size.width,
        (layer.height - 1 - row).to_double() * th,
        ts.tile_size.width,
        ts.tile_size.height,
      )
      ctx.push(
        Quad(
          @render.Material(texture=tex, filter=self.filter),
          @render.quad_uv(
            ctx.world,
            dest,
            corners(ts.source(tile_id), ts.image_size, raw),
            color~,
          ),
        ),
      )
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
