///|
/// A 4×3 map with 10-px tiles: a wall row on top, grass, and one tile
/// flipped horizontally (gid 2 | 0x80000000 = 2147483650).
let src : String =
  #|{"width": 4, "height": 3, "tilewidth": 10, "tileheight": 10, "orientation": "orthogonal",
  #| "properties": [{"name": "title", "type": "string", "value": "Test"}],
  #| "tilesets": [{"firstgid": 1, "name": "tiles", "image": "tiles.png",
  #|   "imagewidth": 20, "imageheight": 20, "tilewidth": 10, "tileheight": 10,
  #|   "columns": 2, "tilecount": 4, "margin": 0, "spacing": 0,
  #|   "tiles": [{"id": 0, "properties": [{"name": "solid", "type": "bool", "value": true}]}]}],
  #| "layers": [
  #|   {"type": "tilelayer", "name": "ground", "width": 4, "height": 3, "visible": true, "opacity": 1,
  #|    "data": [1, 1, 1, 1,
  #|             2, 0, 0, 2147483650,
  #|             2, 2, 2, 2]},
  #|   {"type": "objectgroup", "name": "things", "objects": [
  #|     {"id": 7, "name": "player", "class": "spawn", "x": 15, "y": 25, "width": 0, "height": 0, "point": true},
  #|     {"id": 8, "name": "gem", "type": "pickup", "x": 30, "y": 10, "width": 10, "height": 10,
  #|      "properties": [{"name": "value", "type": "int", "value": 5}]}]}]}

///|
test "parse a Tiled map" {
  let m = @tilemap.parse_tiled(src)
  debug_inspect(
    (m.width, m.height, m.tile_size, m.pixel_size(), m.props.get("title")),
    content=(
      #|(
      #|  4,
      #|  3,
      #|  { width: 10, height: 10 },
      #|  { width: 40, height: 30 },
      #|  Some(String("Test")),
      #|)
    ),
  )
  let ground = m.tile_layer("ground").unwrap()
  // Flip bits are stripped from gids.
  debug_inspect(
    [ground.gid(0, 0), ground.gid(1, 1), ground.gid(3, 1), ground.gid(9, 9)],
    content=(
      #|[1, 0, 2, 0]
    ),
  )
  debug_inspect(
    (m.flag(ground, 0, 0, "solid"), m.flag(ground, 0, 1, "solid")),
    content=(
      #|(true, false)
    ),
  )
  debug_inspect(
    m.tileset_of(2).map(p => (p.0.name, p.1)),
    content=(
      #|Some(("tiles", 1))
    ),
  )
}

///|
test "cells and objects in world coordinates (y up)" {
  let m = @tilemap.parse_tiled(src)
  debug_inspect(
    [
      m.cell_at(@math.Vec2(5, 25)),
      m.cell_at(@math.Vec2(35, 5)),
      m.cell_at(@math.Vec2(45, 5)),
    ],
    content=(
      #|[Some((0, 0)), Some((3, 2)), None]
    ),
  )
  debug_inspect(
    m.cell_rect(0, 0),
    content=(
      #|{ origin: { x: 0, y: 20 }, size: { width: 10, height: 10 } }
    ),
  )
  let objs = m.objects("things")
  debug_inspect(
    objs.map(o => (o.name, o.kind, m.object_pos(o), o.props.get("value"))),
    content=(
      #|[
      #|  ("player", "spawn", { x: 15, y: 5 }, None),
      #|  ("gem", "pickup", { x: 30, y: 10 }, Some(Number(5))),
      #|]
    ),
  )
}

///|
test "golden frame of a tile layer, and editing a cell" {
  let m = @tilemap.parse_tiled(src)
  let s = @scene.Scene::new()
  let nodes = @tilemap.spawn_layers(s, m, [@arena.Handle::from_raw(0)])
  let cam = @render.Camera2D(@math.Size(40, 30))
  inspect(
    s.render(cam).to_ascii(cols=8, rows=6),
    content=(
      #|AAAAAAAA
      #|AAAAAAAA
      #|AA....AA
      #|AA....AA
      #|AAAAAAAA
      #|AAAAAAAA
    ),
  )
  m.tile_layer("ground").unwrap().set_gid(1, 0, 0) // knock out a wall tile
  inspect(
    s.render(cam).to_ascii(cols=8, rows=6),
    content=(
      #|AA..AAAA
      #|AA..AAAA
      #|AA....AA
      #|AA....AA
      #|AAAAAAAA
      #|AAAAAAAA
    ),
  )
  debug_inspect(
    nodes.keys().collect(),
    content=(
      #|["ground"]
    ),
  )
}

///|
test "flip flags permute texture corners" {
  let m = @tilemap.parse_tiled(src)
  let s = @scene.Scene::new()
  let _ = @tilemap.spawn_layers(s, m, [@arena.Handle::from_raw(0)])
  let quads = s
    .draw_commands()
    .filter_map(c => {
      match c {
        Quad(_, q) =>
          Some(q.iter().map(v => (v.u * 20.0, v.v * 20.0)).collect())
        _ => None
      }
    })
  // Row 1: plain gid 2 at col 0, flipped gid 2 at col 3 (same source tile,
  // left/right swapped).
  debug_inspect(
    (quads[4], quads[5]),
    content=(
      #|(
      #|  [(10, 10), (20, 10), (20, 0), (10, 0)],
      #|  [(20, 10), (10, 10), (10, 0), (20, 0)],
      #|)
    ),
  )
}

///|
test "unsupported maps are rejected with a clear message" {
  let cases = [
    "{\"width\":1,\"height\":1,\"orientation\":\"isometric\"}", "{\"width\":1,\"height\":1,\"layers\":[{\"type\":\"tilelayer\",\"name\":\"z\",\"encoding\":\"base64\",\"data\":\"AAAA\"}]}",
    "{\"width\":1,\"height\":1,\"tilesets\":[{\"firstgid\":1,\"source\":\"t.tsx\"}]}",
  ]
  for c in cases {
    try @tilemap.parse_tiled(c) catch {
      err => println(err)
    } noraise {
      _ => fail("expected an error")
    }
  }
}

///|
test "tile objects are measured from their bottom-left; bad maps are rejected" {
  let src =
    #|{"width": 2, "height": 2, "tilewidth": 10, "tileheight": 10,
    #| "tilesets": [{"firstgid": 1, "name": "t", "image": "t.png", "imagewidth": 10, "imageheight": 10,
    #|   "tilewidth": 10, "tileheight": 10, "columns": 1, "tilecount": 1}],
    #| "layers": [{"type": "tilelayer", "name": "g", "width": 2, "height": 2, "data": [1, 0, 2, 1]},
    #|   {"type": "objectgroup", "name": "o", "objects": [
    #|     {"id": 1, "name": "crate", "gid": 1, "x": 0, "y": 20, "width": 10, "height": 10}]}]}
  let m = @tilemap.parse_tiled(src)
  let crate_ = m.objects("o")[0]
  debug_inspect(
    (crate_.gid, m.object_pos(crate_)),
    content=(
      #|(Some(1), { x: 0, y: 0 })
    ),
  )
  // gid 2 is past the tileset's single tile: treated as empty, not drawn.
  debug_inspect(
    m.tileset_of(2).map(p => p.1),
    content=(
      #|None
    ),
  )
  let short =
    #|{"width": 2, "height": 2, "tilewidth": 10, "tileheight": 10,
    #| "layers": [{"type": "tilelayer", "name": "g", "width": 2, "height": 2, "data": [1, 0, 2]}]}
  try @tilemap.parse_tiled(short) catch {
    err =>
      inspect(
        err,
        content=(
          #|Tiled map: layer "g": 3 cells for a 2x2 layer
        ),
      )
  } noraise {
    _ => fail("expected an error")
  }
}
