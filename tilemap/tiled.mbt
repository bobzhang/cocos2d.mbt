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
fn split_query_frag(path : String) -> (String, String) {
  let mut cut = -1
  for i in 0..<path.length() {
    let c = path.code_unit_at(i)
    if c == '?' || c == '#' {
      cut = i
      break
    }
  }
  if cut < 0 {
    (path, "")
  } else {
    (path[:cut].to_owned(), path[cut:].to_owned())
  }
}

///|
fn split_url_prefix(path : String) -> (String, String)? {
  let scheme_len = if path.has_prefix("http://") {
    7
  } else if path.has_prefix("https://") {
    8
  } else {
    return None
  }
  let mut slash = -1
  for i in scheme_len..<path.length() {
    if path.code_unit_at(i) == '/' {
      slash = i
      break
    }
  }
  if slash < 0 {
    Some((path, ""))
  } else {
    Some((path[:slash].to_owned(), path[slash:].to_owned()))
  }
}

///|
fn normalize_path_segments(path : String) -> String {
  let norm = path.replace_all(old="\\", new="/")
  let rooted = norm.has_prefix("/")
  let parts : Array[String] = []
  for raw in norm.split("/") {
    let seg = raw.to_owned()
    if seg.is_empty() || seg == "." {
      continue
    }
    if seg == ".." {
      if !parts.is_empty() && parts[parts.length() - 1] != ".." {
        let _ = parts.pop()
      } else if !rooted {
        parts.push("..")
      }
    } else {
      parts.push(seg)
    }
  }
  let joined = parts.join("/")
  if rooted {
    "/" + joined
  } else {
    joined
  }
}

///|
/// Join a relative or root-relative path `rel` against `base_file` (used so
/// an external `.tsj` tileset resolves its image relative to the `.tsj` file
/// rather than the `.tmj` map). Preserves URL origins for root-relative `/...`
/// paths, strips `base_file`'s query/fragment, and preserves `rel`'s
/// query/fragment.
fn resolve_relative(base_file : String, rel : String) -> String {
  if rel.is_empty() ||
    rel.has_prefix("http://") ||
    rel.has_prefix("https://") ||
    rel.has_prefix("data:") {
    return rel
  }
  let (base_core, _) = split_query_frag(base_file)
  let (rel_core, rel_suffix) = split_query_frag(rel)
  match split_url_prefix(base_core) {
    Some((url_prefix, rest)) => {
      if rel_core.has_prefix("/") {
        return url_prefix + normalize_path_segments(rel_core) + rel_suffix
      }
      let base_dir = if rest.is_empty() {
        "/"
      } else {
        let parts = rest.replace_all(old="\\", new="/").split("/").collect()
        let dir_parts : Array[String] = []
        for i in 0..<(parts.length() - 1) {
          let seg = parts[i].to_owned()
          if !seg.is_empty() {
            dir_parts.push(seg)
          }
        }
        if dir_parts.is_empty() {
          "/"
        } else {
          "/" + dir_parts.join("/") + "/"
        }
      }
      url_prefix + normalize_path_segments(base_dir + rel_core) + rel_suffix
    }
    None => {
      if rel_core.has_prefix("/") {
        return normalize_path_segments(rel_core) + rel_suffix
      }
      let norm_base = base_core.replace_all(old="\\", new="/")
      let rooted = norm_base.has_prefix("/")
      let base_parts = norm_base.split("/").collect()
      let dir_parts : Array[String] = []
      for i in 0..<(base_parts.length() - 1) {
        let seg = base_parts[i].to_owned()
        if !seg.is_empty() {
          dir_parts.push(seg)
        }
      }
      let joined = if dir_parts.is_empty() {
        if rooted {
          "/" + rel_core
        } else {
          rel_core
        }
      } else if rooted {
        "/" + dir_parts.join("/") + "/" + rel_core
      } else {
        dir_parts.join("/") + "/" + rel_core
      }
      normalize_path_segments(joined) + rel_suffix
    }
  }
}

///|
fn tileset_of_object(
  o : Map[String, Json],
  first_gid : Int32,
  source_path? : String,
) -> Tileset raise MapError {
  let tile_props : Map[Int32, Map[String, Json]] = Map([])
  let animations : Map[Int32, Array[TileFrame]] = Map([])
  let count = int_of(o, "tilecount", default=0)
  if o.get("tiles") is Some(Array(tiles)) {
    for t in tiles {
      if t is Object(to) && to.get("id") is Some(Number(id_num, ..)) {
        let id = id_num.to_int()
        let props = props_of(to)
        if !props.is_empty() {
          tile_props[id] = props
        }
        if to.get("animation") is Some(Array(frames_json)) {
          let frames : Array[TileFrame] = []
          for fj in frames_json {
            guard fj is Object(fo) else {
              raise BadMap("tileset animation frame must be an object")
            }
            let tid = int_of(fo, "tileid")
            let dur_ms = num_of(fo, "duration")
            if tid < 0 || (count > 0 && tid >= count) {
              raise BadMap("tileset animation frame has invalid tileid \{tid}")
            }
            if dur_ms <= 0.0 {
              raise BadMap("tileset animation frame duration must be positive")
            }
            frames.push({ tile_id: tid, duration: dur_ms / 1000.0, })
          }
          if !frames.is_empty() {
            animations[id] = frames
          }
        }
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
  let raw_image = str_of(o, "image")
  let image = match source_path {
    Some(src) => resolve_relative(src, raw_image)
    None => raw_image
  }
  {
    first_gid,
    name: str_of(o, "name"),
    image,
    image_size: {
      width: num_of(o, "imagewidth"),
      height: num_of(o, "imageheight"),
    },
    tile_size: {
      width: num_of(o, "tilewidth"),
      height: num_of(o, "tileheight"),
    },
    columns: int_of(o, "columns", default=1),
    count,
    margin: int_of(o, "margin", default=0),
    spacing: int_of(o, "spacing", default=0),
    tile_props,
    animations,
  }
}

///|
/// Parse a standalone external Tiled JSON tileset file (`.tsj`).
pub fn parse_tileset(
  src : String,
  first_gid~ : Int32 = 1,
) -> Tileset raise MapError {
  let json = @json.parse(src) catch {
    err => raise BadMap("tileset is not valid JSON (\{err})")
  }
  guard json is Object(root) else {
    raise BadMap("tileset: expected a JSON object")
  }
  tileset_of_object(root, first_gid)
}

///|
/// List the `"source"` paths of all external tilesets referenced by a Tiled
/// JSON map (`.tmj`), in map order. Use this to pre-fetch `.tsj` files before
/// calling `parse_tiled(src, tilesets=...)`.
pub fn external_tilesets(src : String) -> Array[String] raise MapError {
  let json = @json.parse(src) catch {
    err => raise BadMap("not valid JSON (\{err})")
  }
  guard json is Object(root) else { raise BadMap("expected an object") }
  let out : Array[String] = []
  if root.get("tilesets") is Some(Array(list)) {
    for t in list {
      if t is Object(to) &&
        to.get("source") is Some(String(path)) &&
        !to.contains("image") {
        out.push(path)
      }
    }
  }
  out
}

///|
fn tileset_of_json(
  o : Map[String, Json],
  externals : Map[String, String]?,
) -> Tileset raise MapError {
  let first_gid = int_of(o, "firstgid")
  if o.get("source") is Some(String(source)) && !o.contains("image") {
    if source.has_suffix(".tsx") {
      raise BadMap(
        "external XML tileset \"\{source}\" isn't supported; export as JSON (.tsj)",
      )
    }
    guard externals is Some(map) && map.get(source) is Some(tsj_src) else {
      raise BadMap(
        "external tileset \"\{source}\" wasn't provided to parse_tiled",
      )
    }
    let json = @json.parse(tsj_src) catch {
      err =>
        raise BadMap(
          "external tileset \"\{source}\" is not valid JSON (\{err})",
        )
    }
    guard json is Object(tsj_root) else {
      raise BadMap("external tileset \"\{source}\": expected a JSON object")
    }
    return tileset_of_object(tsj_root, first_gid, source_path=source)
  }
  tileset_of_object(o, first_gid)
}

///|
fn decode_base64_layer(
  name : String,
  b64 : String,
  compression : String,
  expected_cells : Int32,
) -> Array[UInt32] raise MapError {
  let raw = decode_base64(b64)
  let expected_bytes = expected_cells * 4
  let bytes = match compression {
    "" | "none" => raw
    "zlib" => inflate_zlib(raw, max_output=expected_bytes)
    "gzip" => inflate_gzip(raw, max_output=expected_bytes)
    other =>
      raise BadMap(
        "layer \"\{name}\": \{other} compression isn't supported (use none, zlib, or gzip)",
      )
  }
  if bytes.length() != expected_bytes {
    raise BadMap(
      "layer \"\{name}\": decoded \{bytes.length()} bytes, expected \{expected_bytes}",
    )
  }
  Array::makei(expected_cells, i => {
    let j = i * 4
    let b0 = bytes[j].to_int().reinterpret_as_uint()
    let b1 = bytes[j + 1].to_int().reinterpret_as_uint()
    let b2 = bytes[j + 2].to_int().reinterpret_as_uint()
    let b3 = bytes[j + 3].to_int().reinterpret_as_uint()
    b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)
  })
}

///|
fn layer_of_json(o : Map[String, Json]) -> Layer? raise MapError {
  let name = str_of(o, "name")
  match str_of(o, "type") {
    "tilelayer" => {
      let width = int_of(o, "width")
      let height = int_of(o, "height")
      if width < 0 || height < 0 {
        raise BadMap("layer \"\{name}\": negative size \{width}x\{height}")
      }
      // Guard against Int32 overflow in width * height * 4 (cap at 16M cells).
      if width > 0 && height > 16 * 1024 * 1024 / width {
        raise BadMap(
          "layer \"\{name}\": dimensions \{width}x\{height} exceed limit",
        )
      }
      let encoding = str_of(o, "encoding")
      let data : Array[UInt32] = match encoding {
        "" | "csv" => {
          guard o.get("data") is Some(Array(cells)) else {
            raise BadMap(
              "layer \"\{name}\" has no data (infinite maps aren't supported)",
            )
          }
          if cells.length() != width * height {
            raise BadMap(
              "layer \"\{name}\": \{cells.length()} cells for a \{width}x\{height} layer",
            )
          }
          cells.map(c => {
            match c {
              // Global ids use all 32 bits (flip flags on top), beyond Int's range.
              Number(n, ..) => n.to_uint()
              _ => 0
            }
          })
        }
        "base64" => {
          guard o.get("data") is Some(String(b64)) else {
            raise BadMap(
              "layer \"\{name}\": base64 layer has no string data (infinite maps aren't supported)",
            )
          }
          let compression = str_of(o, "compression")
          decode_base64_layer(name, b64, compression, width * height)
        }
        other =>
          raise BadMap(
            "layer \"\{name}\": \{other} tile encoding isn't supported",
          )
      }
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
fn orientation_of_json(root : Map[String, Json]) -> Orientation raise MapError {
  match str_of(root, "orientation") {
    "" | "orthogonal" => Orthogonal
    "isometric" => Isometric
    "staggered" => {
      let axis : StaggerAxis = match str_of(root, "staggeraxis") {
        "" | "y" => Y
        "x" => X
        other => raise BadMap("unknown staggeraxis \"\{other}\"")
      }
      let index : StaggerIndex = match str_of(root, "staggerindex") {
        "" | "odd" => Odd
        "even" => Even
        other => raise BadMap("unknown staggerindex \"\{other}\"")
      }
      Staggered(axis~, index~)
    }
    other => raise BadMap("\{other} maps aren't supported yet")
  }
}

///|
/// Parse a map saved by Tiled as JSON (`.tmj`): orthogonal, isometric, or
/// staggered orientation; embedded or external `.tsj` single-image tilesets
/// (pass external tileset contents in `tilesets`, keyed by their `"source"`
/// path); CSV or Base64 (`none`, `zlib`, `gzip`) tile data; tile animations.
pub fn parse_tiled(
  src : String,
  tilesets? : Map[String, String],
) -> TileMap raise MapError {
  let json = @json.parse(src) catch {
    err => raise BadMap("not valid JSON (\{err})")
  }
  guard json is Object(root) else { raise BadMap("expected an object") }
  let orientation = orientation_of_json(root)
  let parsed_tilesets = []
  if root.get("tilesets") is Some(Array(list)) {
    for t in list {
      if t is Object(to) {
        parsed_tilesets.push(tileset_of_json(to, tilesets))
      }
    }
  }
  parsed_tilesets.sort_by_key(t => t.first_gid)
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
  {
    width,
    height,
    tile_size,
    orientation,
    layers,
    tilesets: parsed_tilesets,
    props: props_of(root),
  }
}
