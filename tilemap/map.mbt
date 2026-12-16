///|
/// Bits Tiled stores in the top of a tile id.
const FLIP_H : UInt32 = 0x80000000

///|
const FLIP_V : UInt32 = 0x40000000

///|
const FLIP_D : UInt32 = 0x20000000

///|
const GID_MASK : UInt32 = 0x0FFFFFFF

///|
/// Which axis is staggered on a staggered isometric map.
#derive(Debug, Eq)
pub(all) enum StaggerAxis {
  X
  Y
}

///|
/// Whether odd or even rows/columns are shifted on a staggered map.
#derive(Debug, Eq)
pub(all) enum StaggerIndex {
  Odd
  Even
}

///|
/// Map grid geometry (Tiled's `orientation`, plus stagger parameters).
#derive(Debug, Eq)
pub(all) enum Orientation {
  Orthogonal
  Isometric
  Staggered(axis~ : StaggerAxis, index~ : StaggerIndex)
}

///|
/// One frame of a Tiled tile animation.
#derive(Debug, Eq)
pub(all) struct TileFrame {
  /// Local tile id within the same tileset.
  tile_id : Int32
  /// Frame duration in seconds.
  duration : Double
}

///|
/// An image of tiles (Tiled "tileset" with a single image).
#derive(Debug)
pub(all) struct Tileset {
  /// The global id of this tileset's first tile.
  first_gid : Int32
  name : String
  /// The tileset image file (normalized relative to the map for external `.tsj`
  /// tilesets parsed through `parse_tiled`).
  image : String
  image_size : @math.Size
  tile_size : @math.Size
  columns : Int32
  count : Int32
  margin : Int32
  spacing : Int32
  /// Custom properties of individual tiles, by local tile id.
  tile_props : Map[Int32, Map[String, Json]]
  /// Animations of individual tiles, by local tile id.
  animations : Map[Int32, Array[TileFrame]]
}

///|
/// A grid of tile ids. Row 0 is the *top* row, as in Tiled.
pub struct TileLayer {
  name : String
  width : Int32
  height : Int32
  /// Raw global ids, flip bits included; 0 = empty.
  priv data : Array[UInt32]
  visible : Bool
  opacity : Double
}

///|
/// Something placed on an object layer: a spawn point, a trigger area, …
/// `x`, `y` are Tiled coordinates; use `TileMap::object_pos` for world
/// coordinates.
#derive(Debug)
pub(all) struct MapObject {
  id : Int32
  name : String
  /// Tiled's `class` (or the older `type`).
  kind : String
  x : Double
  y : Double
  width : Double
  height : Double
  point : Bool
  /// For *tile objects* (an image placed freely): its global tile id.
  gid : Int32?
  props : Map[String, Json]
}

///|
pub(all) enum Layer {
  Tiles(TileLayer)
  Objects(name~ : String, Array[MapObject])
}

///|
/// A Tiled map (orthogonal, isometric, or staggered). World coordinates put
/// the map's bottom-left bounding corner at the origin, y up, one world unit
/// per pixel.
pub struct TileMap {
  /// Size in tiles.
  width : Int32
  height : Int32
  tile_size : @math.Size
  orientation : Orientation
  layers : Array[Layer]
  tilesets : Array[Tileset]
  props : Map[String, Json]
}

///|
fn is_staggered(n : Int32, index : StaggerIndex) -> Bool {
  match index {
    Odd => (n & 1) != 0
    Even => (n & 1) == 0
  }
}

///|
/// The map's bounding size in world units.
pub fn TileMap::pixel_size(self : TileMap) -> @math.Size {
  let w = self.width
  let h = self.height
  let tw = self.tile_size.width
  let th = self.tile_size.height
  if w <= 0 || h <= 0 {
    return { width: 0.0, height: 0.0, }
  }
  match self.orientation {
    Orthogonal => { width: w.to_double() * tw, height: h.to_double() * th, }
    Isometric => {
      let span = (w + h).to_double()
      { width: span * tw / 2.0, height: span * th / 2.0, }
    }
    Staggered(axis=Y, index~) => {
      let extra_x = if h > 1 || index is Even { tw / 2.0 } else { 0.0 }
      {
        width: w.to_double() * tw + extra_x,
        height: (h + 1).to_double() * th / 2.0,
      }
    }
    Staggered(axis=X, index~) => {
      let extra_y = if w > 1 || index is Even { th / 2.0 } else { 0.0 }
      {
        width: (w + 1).to_double() * tw / 2.0,
        height: h.to_double() * th + extra_y,
      }
    }
  }
}

///|
pub fn TileMap::tile_layer(self : TileMap, name : String) -> TileLayer? {
  for l in self.layers {
    if l is Tiles(t) && t.name == name {
      return Some(t)
    }
  }
  None
}

///|
pub fn TileMap::objects(self : TileMap, name : String) -> Array[MapObject] {
  for l in self.layers {
    if l is Objects(name=n, objs) && n == name {
      return objs
    }
  }
  []
}

///|
/// The global id at a cell (row 0 = top), without flip bits; 0 if empty or
/// outside the layer.
pub fn TileLayer::gid(self : TileLayer, col : Int32, row : Int32) -> Int32 {
  if col < 0 || row < 0 || col >= self.width || row >= self.height {
    return 0
  }
  (self.data[row * self.width + col] & GID_MASK).reinterpret_as_int()
}

///|
/// Change a cell (e.g. a collected coin, a broken wall). `gid` 0 empties it.
pub fn TileLayer::set_gid(
  self : TileLayer,
  col : Int32,
  row : Int32,
  gid : Int32,
) -> Unit {
  if col >= 0 && row >= 0 && col < self.width && row < self.height {
    self.data[row * self.width + col] = gid.reinterpret_as_uint()
  }
}

///|
fn TileLayer::raw(self : TileLayer, col : Int32, row : Int32) -> UInt32 {
  self.data[row * self.width + col]
}

///|
/// The tileset holding `gid`, and the tile's id within it.
pub fn TileMap::tileset_of(self : TileMap, gid : Int32) -> (Tileset, Int32)? {
  self.tileset_index(gid).map(p => (self.tilesets[p.0], p.1))
}

///|
/// Index of the tileset holding `gid` (tilesets are sorted by first gid),
/// and the tile's id within it.
fn TileMap::tileset_index(self : TileMap, gid : Int32) -> (Int32, Int32)? {
  if gid <= 0 {
    return None
  }
  for i = self.tilesets.length() - 1; i >= 0; i = i - 1 {
    let ts = self.tilesets[i]
    if gid >= ts.first_gid {
      let id = gid - ts.first_gid
      // Ids past the tileset's last tile would sample outside its image.
      return if ts.count > 0 && id >= ts.count { None } else { Some((i, id)) }
    }
  }
  None
}

///|
/// Resolve a local tile id at `time` (seconds) for animated tiles; static
/// tiles return `tile_id` unchanged.
pub fn Tileset::animated_tile(
  self : Tileset,
  tile_id : Int32,
  time : Double,
) -> Int32 {
  guard self.animations.get(tile_id) is Some(frames) && !frames.is_empty() else {
    return tile_id
  }
  let mut total = 0.0
  for f in frames {
    total += f.duration
  }
  if total <= 0.0 {
    return frames[0].tile_id
  }
  let mut t = time % total
  if t < 0.0 {
    t += total
  }
  let mut acc = 0.0
  for f in frames {
    acc += f.duration
    if t < acc {
      return f.tile_id
    }
  }
  frames[frames.length() - 1].tile_id
}

///|
/// A custom property of the tile `gid` (set in Tiled's tileset editor).
pub fn TileMap::tile_prop(self : TileMap, gid : Int32, name : String) -> Json? {
  guard self.tileset_of(gid) is Some((ts, tile_id)) else { return None }
  ts.tile_props.get(tile_id).bind(p => p.get(name))
}

///|
/// Is `prop` set to `true` on the tile at this cell? (e.g. `"solid"`)
pub fn TileMap::flag(
  self : TileMap,
  layer : TileLayer,
  col : Int32,
  row : Int32,
  prop : String,
) -> Bool {
  self.tile_prop(layer.gid(col, row), prop) is Some(True)
}

///|
/// Bottom-left corner of cell `(col, row)`'s tile box in world coordinates.
fn TileMap::cell_origin(self : TileMap, col : Int32, row : Int32) -> @math.Vec2 {
  let tw = self.tile_size.width
  let th = self.tile_size.height
  match self.orientation {
    Orthogonal =>
      { x: col.to_double() * tw, y: (self.height - 1 - row).to_double() * th, }
    Isometric =>
      {
        x: (col - row + self.height - 1).to_double() * (tw / 2.0),
        y: (self.width + self.height - 2 - col - row).to_double() * (th / 2.0),
      }
    Staggered(axis=Y, index~) => {
      let shift_x = if is_staggered(row, index) { tw / 2.0 } else { 0.0 }
      {
        x: col.to_double() * tw + shift_x,
        y: (self.height - 1 - row).to_double() * (th / 2.0),
      }
    }
    Staggered(axis=X, index~) => {
      let extra_y = if self.width > 1 || index is Even { th / 2.0 } else { 0.0 }
      let shift_y = if is_staggered(col, index) { th / 2.0 } else { 0.0 }
      {
        x: col.to_double() * (tw / 2.0),
        y: (self.height - 1 - row).to_double() * th + extra_y - shift_y,
      }
    }
  }
}

///|
/// A cell's bounding rectangle in world coordinates (width `tile_size.width`,
/// height `tile_size.height`; for isometric and staggered maps this is the
/// bounding box of the cell's diamond).
pub fn TileMap::cell_rect(
  self : TileMap,
  col : Int32,
  row : Int32,
) -> @math.Rect {
  let origin = self.cell_origin(col, row)
  @math.Rect(origin.x, origin.y, self.tile_size.width, self.tile_size.height)
}

///|
/// Normalized Manhattan distance from `p` to the center of cell `(col, row)`'s
/// diamond (`<= 1.0` means inside the diamond).
fn TileMap::diamond_dist(
  self : TileMap,
  col : Int32,
  row : Int32,
  p : @math.Vec2,
) -> Double {
  let o = self.cell_origin(col, row)
  let hw = self.tile_size.width / 2.0
  let hh = self.tile_size.height / 2.0
  let cx = o.x + hw
  let cy = o.y + hh
  (p.x - cx).abs() / hw + (p.y - cy).abs() / hh
}

///|
/// The cell `(col, row)` containing a world point, if inside the map.
/// Uses exact diamond hit-testing for isometric and staggered maps.
pub fn TileMap::cell_at(self : TileMap, p : @math.Vec2) -> (Int32, Int32)? {
  let w = self.width
  let h = self.height
  let tw = self.tile_size.width
  let th = self.tile_size.height
  if w <= 0 || h <= 0 {
    return None
  }
  match self.orientation {
    Orthogonal => {
      if p.x < 0.0 || p.y < 0.0 {
        return None
      }
      let col = (p.x / tw).floor().to_int()
      let from_bottom = (p.y / th).floor().to_int()
      if col < 0 || col >= w || from_bottom < 0 || from_bottom >= h {
        return None
      }
      Some((col, h - 1 - from_bottom))
    }
    Isometric => {
      // Top vertex of cell (0, 0) in world coordinates.
      let top_x = h.to_double() * (tw / 2.0)
      let top_y = (w + h).to_double() * (th / 2.0)
      let dx = (p.x - top_x) / (tw / 2.0)
      let dy = (top_y - p.y) / (th / 2.0)
      let col = ((dy + dx) / 2.0).floor().to_int()
      let row = ((dy - dx) / 2.0).floor().to_int()
      if col < 0 || col >= w || row < 0 || row >= h {
        return None
      }
      Some((col, row))
    }
    Staggered(axis=Y, index~) => {
      // Check candidate rows whose diamond vertical span covers `p.y`.
      let r_est = h - (2.0 * p.y / th).floor().to_int()
      let mut best : (Int32, Int32)? = None
      let mut best_d = 1.0 + 1.0e-9
      for dr in -2..<=2 {
        let row = r_est + dr
        if row < 0 || row >= h {
          continue
        }
        let shift_x = if is_staggered(row, index) { tw / 2.0 } else { 0.0 }
        let c_est = ((p.x - shift_x) / tw).floor().to_int()
        for dc in -1..<=1 {
          let col = c_est + dc
          if col < 0 || col >= w {
            continue
          }
          let d = self.diamond_dist(col, row, p)
          if d <= best_d {
            best_d = d
            best = Some((col, row))
          }
        }
      }
      best
    }
    Staggered(axis=X, index~) => {
      // Check candidate columns whose diamond horizontal span covers `p.x`.
      let c_est = (2.0 * p.x / tw).floor().to_int()
      let extra_y = if w > 1 || index is Even { th / 2.0 } else { 0.0 }
      let mut best : (Int32, Int32)? = None
      let mut best_d = 1.0 + 1.0e-9
      for dc in -2..<=2 {
        let col = c_est + dc
        if col < 0 || col >= w {
          continue
        }
        let shift_y = if is_staggered(col, index) { th / 2.0 } else { 0.0 }
        let fb = ((p.y - extra_y + shift_y) / th).floor().to_int()
        let r_est = h - 1 - fb
        for dr in -1..<=1 {
          let row = r_est + dr
          if row < 0 || row >= h {
            continue
          }
          let d = self.diamond_dist(col, row, p)
          if d <= best_d {
            best_d = d
            best = Some((col, row))
          }
        }
      }
      best
    }
  }
}

///|
/// An object's position in world coordinates: its bottom-left corner (or
/// the point itself, for point objects). Tiled measures orthogonal rectangles
/// from their top-left corner, orthogonal tile objects from their bottom-left,
/// and isometric tile objects from their bottom-center.
pub fn TileMap::object_pos(self : TileMap, o : MapObject) -> @math.Vec2 {
  let size = self.pixel_size()
  match self.orientation {
    Isometric => {
      let tw = self.tile_size.width
      let th = self.tile_size.height
      let top_x = self.height.to_double() * (tw / 2.0)
      let top_y = size.height
      let iso = (ox : Double, oy : Double) => {
        @math.Vec2(
          top_x + (ox - oy) * (tw / (2.0 * th)),
          top_y - (ox + oy) * 0.5,
        )
      }
      match o.gid {
        // Tiled anchors isometric tile objects at their bottom-center.
        Some(_) => {
          let p = iso(o.x, o.y)
          { x: p.x - o.width / 2.0, y: p.y, }
        }
        None =>
          if o.point || (o.width == 0.0 && o.height == 0.0) {
            iso(o.x, o.y)
          } else {
            // Bottom-left of the world bounding box of the isometric rectangle
            // spanning (o.x..o.x+o.width, o.y..o.y+o.height).
            let left = iso(o.x, o.y + o.height)
            let bottom = iso(o.x + o.width, o.y + o.height)
            { x: left.x, y: bottom.y, }
          }
      }
    }
    _ =>
      match o.gid {
        Some(_) => { x: o.x, y: size.height - o.y, }
        None => { x: o.x, y: size.height - o.y - o.height, }
      }
  }
}

///|
/// The source rectangle of a tile in its tileset image (pixels, top-left).
fn Tileset::source(self : Tileset, tile_id : Int32) -> @math.Rect {
  let cols = if self.columns > 0 { self.columns } else { 1 }
  let col = tile_id % cols
  let row = tile_id / cols
  @math.Rect(
    (self.margin + col * (self.tile_size.width.to_int() + self.spacing)).to_double(),
    (self.margin + row * (self.tile_size.height.to_int() + self.spacing)).to_double(),
    self.tile_size.width,
    self.tile_size.height,
  )
}
