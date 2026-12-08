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
/// An image of tiles (Tiled "tileset" with a single image).
#derive(Debug)
pub(all) struct Tileset {
  /// The global id of this tileset's first tile.
  first_gid : Int32
  name : String
  /// The tileset image file.
  image : String
  image_size : @math.Size
  tile_size : @math.Size
  columns : Int32
  count : Int32
  margin : Int32
  spacing : Int32
  /// Custom properties of individual tiles, by tile_id tile id.
  tile_props : Map[Int32, Map[String, Json]]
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
/// `x`, `y` are Tiled pixels (origin top-left, y down); use
/// `TileMap::object_pos` for world coordinates.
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
/// A Tiled map (orthogonal). World coordinates put the map's bottom-left
/// corner at the origin, y up, one world unit per pixel.
pub struct TileMap {
  /// Size in tiles.
  width : Int32
  height : Int32
  tile_size : @math.Size
  layers : Array[Layer]
  tilesets : Array[Tileset]
  props : Map[String, Json]
}

///|
/// The map's size in world units.
pub fn TileMap::pixel_size(self : TileMap) -> @math.Size {
  {
    width: self.width.to_double() * self.tile_size.width,
    height: self.height.to_double() * self.tile_size.height,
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
/// The cell `(col, row)` containing a world point, if inside the map.
pub fn TileMap::cell_at(self : TileMap, p : @math.Vec2) -> (Int32, Int32)? {
  let col = (p.x / self.tile_size.width).to_int()
  let from_bottom = (p.y / self.tile_size.height).to_int()
  if p.x < 0.0 || p.y < 0.0 || col >= self.width || from_bottom >= self.height {
    return None
  }
  Some((col, self.height - 1 - from_bottom))
}

///|
/// A cell's rectangle in world coordinates.
pub fn TileMap::cell_rect(
  self : TileMap,
  col : Int32,
  row : Int32,
) -> @math.Rect {
  @math.Rect(
    col.to_double() * self.tile_size.width,
    (self.height - 1 - row).to_double() * self.tile_size.height,
    self.tile_size.width,
    self.tile_size.height,
  )
}

///|
/// An object's position in world coordinates: its bottom-left corner (or
/// the point itself, for point objects). Tiled measures rectangles from
/// their top-left corner but tile objects from their bottom-left.
pub fn TileMap::object_pos(self : TileMap, o : MapObject) -> @math.Vec2 {
  let h = self.pixel_size().height
  match o.gid {
    Some(_) => { x: o.x, y: h - o.y, }
    None => { x: o.x, y: h - o.y - o.height, }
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
