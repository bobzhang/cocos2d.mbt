///|
pub suberror MapError {
  BadMap(String)
}

///|
pub impl Show for MapError with fn output(self, logger) {
  let BadMap(msg) = self
  logger.write_string("Tiled map: \{msg}")
}

///|
fn int_of(
  o : Map[String, Json],
  key : String,
  default? : Int32,
) -> Int32 raise MapError {
  match (o.get(key), default) {
    (Some(Number(n, ..)), _) => n.to_int()
    (None, Some(d)) => d
    _ => raise BadMap("`\{key}` is missing or not a number")
  }
}

///|
fn num_of(
  o : Map[String, Json],
  key : String,
  default~ : Double = 0.0,
) -> Double {
  match o.get(key) {
    Some(Number(n, ..)) => n
    _ => default
  }
}

///|
fn str_of(o : Map[String, Json], key : String) -> String {
  match o.get(key) {
    Some(String(s)) => s
    _ => ""
  }
}

///|
/// Tiled custom properties: `[{"name": …, "type": …, "value": …}]`.
fn props_of(o : Map[String, Json]) -> Map[String, Json] {
  let out : Map[String, Json] = Map([])
  if o.get("properties") is Some(Array(ps)) {
    for p in ps {
      if p is { "name": String(name), "value": value, .. } {
        out[name] = value
      }
    }
  }
  out
}

///|
fn tileset_of_json(o : Map[String, Json]) -> Tileset raise MapError {
  if o.contains("source") && !o.contains("image") {
    raise BadMap(
      "external tilesets (\"source\": …) aren't supported; embed the tileset in the map",
    )
  }
  let tile_props : Map[Int32, Map[String, Json]] = Map([])
  if o.get("tiles") is Some(Array(tiles)) {
    for t in tiles {
      if t is Object(to) && to.get("id") is Some(Number(id, ..)) {
        tile_props[id.to_int()] = props_of(to)
      }
    }
  }
  if num_of(o, "tilewidth") <= 0.0 ||
    num_of(o, "tileheight") <= 0.0 ||
    num_of(o, "imagewidth") <= 0.0 ||
    num_of(o, "imageheight") <= 0.0 {
    raise BadMap(
      "tileset \"\{str_of(o, "name")}\": tile and image sizes must be positive",
    )
  }
  {
    first_gid: int_of(o, "firstgid"),
    name: str_of(o, "name"),
    image: str_of(o, "image"),
    image_size: {
      width: num_of(o, "imagewidth"),
      height: num_of(o, "imageheight"),
    },
    tile_size: {
      width: num_of(o, "tilewidth"),
      height: num_of(o, "tileheight"),
    },
    columns: int_of(o, "columns", default=1),
    count: int_of(o, "tilecount", default=0),
    margin: int_of(o, "margin", default=0),
    spacing: int_of(o, "spacing", default=0),
    tile_props,
  }
}

///|
fn layer_of_json(o : Map[String, Json]) -> Layer? raise MapError {
  let name = str_of(o, "name")
  match str_of(o, "type") {
    "tilelayer" => {
      if o.get("encoding") is Some(String(enc)) && enc != "csv" {
        raise BadMap(
          "layer \"\{name}\": \{enc} tile data isn't supported; save the map with CSV layer format",
        )
      }
      guard o.get("data") is Some(Array(cells)) else {
        raise BadMap(
          "layer \"\{name}\" has no data (infinite maps aren't supported)",
        )
      }
      let width = int_of(o, "width")
      let height = int_of(o, "height")
      if width < 0 || height < 0 || cells.length() != width * height {
        raise BadMap(
          "layer \"\{name}\": \{cells.length()} cells for a \{width}x\{height} layer",
        )
      }
      let data = cells.map(c => {
        match c {
          // Global ids use all 32 bits (flip flags on top), beyond Int's range.
          Number(n, ..) => n.to_uint()
          _ => 0
        }
      })
      Some(
        Tiles({
          name,
          width,
          height,
          data,
          visible: !(o.get("visible") is Some(False)),
          opacity: num_of(o, "opacity", default=1.0),
        }),
      )
    }
    "objectgroup" => {
      let objs = []
      if o.get("objects") is Some(Array(list)) {
        for item in list {
          guard item is Object(ob) else { continue }
          objs.push({
            id: int_of(ob, "id", default=0),
            name: str_of(ob, "name"),
            kind: match str_of(ob, "class") {
              "" => str_of(ob, "type")
              k => k
            },
            x: num_of(ob, "x"),
            y: num_of(ob, "y"),
            width: num_of(ob, "width"),
            height: num_of(ob, "height"),
            point: ob.get("point") is Some(True),
            gid: match ob.get("gid") {
              Some(Number(g, ..)) =>
                Some((g.to_uint() & 0x0FFFFFFFU).reinterpret_as_int())
              _ => None
            },
            props: props_of(ob),
          })
        }
      }
      Some(Objects(name~, objs))
    }
    _ => None // image layers and groups aren't supported yet
  }
}

///|
/// Parse a map saved by Tiled as JSON (`.tmj`): orthogonal orientation,
/// embedded single-image tilesets, CSV (plain array) tile data.
pub fn parse_tiled(src : String) -> TileMap raise MapError {
  let json = @json.parse(src) catch {
    err => raise BadMap("not valid JSON (\{err})")
  }
  guard json is Object(root) else { raise BadMap("expected an object") }
  if str_of(root, "orientation")
    is ("isometric" | "staggered" | "hexagonal" as o) {
    raise BadMap("\{o} maps aren't supported yet")
  }
  let tilesets = []
  if root.get("tilesets") is Some(Array(list)) {
    for t in list {
      if t is Object(to) {
        tilesets.push(tileset_of_json(to))
      }
    }
  }
  tilesets.sort_by_key(t => t.first_gid)
  let layers = []
  if root.get("layers") is Some(Array(list)) {
    for l in list {
      if l is Object(lo) && layer_of_json(lo) is Some(layer) {
        layers.push(layer)
      }
    }
  }
  let width = int_of(root, "width")
  let height = int_of(root, "height")
  let tile_size : @math.Size = {
    width: num_of(root, "tilewidth"),
    height: num_of(root, "tileheight"),
  }
  if width < 0 ||
    height < 0 ||
    tile_size.width <= 0.0 ||
    tile_size.height <= 0.0 {
    raise BadMap("map size and tile size must be positive")
  }
  { width, height, tile_size, layers, tilesets, props: props_of(root), }
}
