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
    "{\"width\":1,\"height\":1,\"orientation\":\"hexagonal\"}", "{\"width\":1,\"height\":1,\"tilewidth\":10,\"tileheight\":10,\"layers\":[{\"type\":\"tilelayer\",\"name\":\"z\",\"width\":1,\"height\":1,\"encoding\":\"base64\",\"compression\":\"zstd\",\"data\":\"AAAA\"}]}",
    "{\"width\":1,\"height\":1,\"tilewidth\":10,\"tileheight\":10,\"tilesets\":[{\"firstgid\":1,\"source\":\"t.tsx\"}]}",
    "{\"width\":1,\"height\":1,\"tilewidth\":10,\"tileheight\":10,\"tilesets\":[{\"firstgid\":1,\"source\":\"missing.tsj\"}]}",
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

///|
test "base64 layers with none, zlib, and gzip match CSV" {
  let make_map = (compression : String, data : String) => {
    "{\"width\":4,\"height\":3,\"tilewidth\":10,\"tileheight\":10," +
    "\"tilesets\":[{\"firstgid\":1,\"name\":\"tiles\",\"image\":\"tiles.png\"," +
    "\"imagewidth\":20,\"imageheight\":20,\"tilewidth\":10,\"tileheight\":10,\"columns\":2,\"tilecount\":4}]," +
    "\"layers\":[{\"type\":\"tilelayer\",\"name\":\"ground\",\"width\":4,\"height\":3," +
    "\"encoding\":\"base64\",\"compression\":\"" +
    compression +
    "\",\"data\":\"" +
    data +
    "\"}]}"
  }
  let m_csv = @tilemap.parse_tiled(src)
  let m_raw = @tilemap.parse_tiled(
    make_map(
      "", "AQAAAAEAAAABAAAAAQAAAAIAAAAAAAAAAAAAAAIAAIACAAAAAgAAAAIAAAACAAAA",
    ),
  )
  let m_zlib = @tilemap.parse_tiled(
    make_map("zlib", "eJxjZGBgYETCTAwIAGQ3MEHFYBgAChAAkQ=="),
  )
  let m_gzip = @tilemap.parse_tiled(
    make_map("gzip", "H4sIAAAAAAAA/2NkYGBgRMJMDAgAZDcwQcVgGACC5RUUMAAAAA=="),
  )
  let cam = @render.Camera2D(@math.Size(40, 30))
  let render_of = (m : @tilemap.TileMap) => {
    let s = @scene.Scene::new()
    let _ = @tilemap.spawn_layers(s, m, [@arena.Handle::from_raw(0)])
    s.render(cam)
  }
  let plan_csv = render_of(m_csv)
  assert_eq(render_of(m_raw), plan_csv)
  assert_eq(render_of(m_zlib), plan_csv)
  assert_eq(render_of(m_gzip), plan_csv)
  // Flip bit on (3, 1) was preserved through base64 + compression.
  assert_eq(m_zlib.tile_layer("ground").unwrap().gid(3, 1), 2)
}

///|
test "external .tsj tilesets resolve relative images and properties" {
  let map_json =
    #|{"width":2,"height":1,"tilewidth":16,"tileheight":16,
    #| "tilesets":[{"firstgid":1,"source":"sub/terrain.tsj"}],
    #| "layers":[{"type":"tilelayer","name":"g","width":2,"height":1,"data":[1,2]}]}
  let tsj_json =
    #|{"name":"terrain","image":"../img/terrain.png","imagewidth":32,"imageheight":16,
    #| "tilewidth":16,"tileheight":16,"columns":2,"tilecount":2,
    #| "tiles":[{"id":1,"properties":[{"name":"solid","type":"bool","value":true}]}]}
  debug_inspect(
    @tilemap.external_tilesets(map_json),
    content=(
      #|["sub/terrain.tsj"]
    ),
  )
  let standalone = @tilemap.parse_tileset(tsj_json, first_gid=5)
  assert_eq(standalone.first_gid, 5)
  assert_eq(standalone.image, "../img/terrain.png")
  let m = @tilemap.parse_tiled(map_json, tilesets={
    "sub/terrain.tsj": tsj_json,
  })
  assert_eq(m.tilesets.length(), 1)
  // `../img/terrain.png` resolved relative to `sub/terrain.tsj` becomes `img/terrain.png`.
  assert_eq(m.tilesets[0].image, "img/terrain.png")
  let g = m.tile_layer("g").unwrap()
  assert_eq(m.flag(g, 0, 0, "solid"), false)
  assert_eq(m.flag(g, 1, 0, "solid"), true)
  // Leading `/` and URL scheme `https://` are preserved when resolving `.tsj` images.
  let abs_map =
    #|{"width":1,"height":1,"tilewidth":16,"tileheight":16,
    #| "tilesets":[
    #|   {"firstgid":1,"source":"/maps/sub/terrain.tsj"},
    #|   {"firstgid":10,"source":"https://cdn.example.com/maps/sub/terrain.tsj"}],
    #| "layers":[{"type":"tilelayer","name":"g","width":1,"height":1,"data":[1]}]}
  let m_abs = @tilemap.parse_tiled(abs_map, tilesets={
    "/maps/sub/terrain.tsj": tsj_json,
    "https://cdn.example.com/maps/sub/terrain.tsj": tsj_json,
  })
  assert_eq(m_abs.tilesets[0].image, "/maps/img/terrain.png")
  assert_eq(
    m_abs.tilesets[1].image,
    "https://cdn.example.com/maps/img/terrain.png",
  )
  // Root-relative image under a URL `.tsj` preserves URL origin; query/fragment
  // on `.tsj` is stripped while query/fragment on image is preserved.
  let root_rel_tsj =
    #|{"name":"terrain","image":"/tiles/ground.png?v=2#frag","imagewidth":32,"imageheight":16,
    #| "tilewidth":16,"tileheight":16,"columns":2,"tilecount":2}
  let q_tsj =
    #|{"name":"terrain","image":"../img/terrain.png?token=a/b","imagewidth":32,"imageheight":16,
    #| "tilewidth":16,"tileheight":16,"columns":2,"tilecount":2}
  let url_map =
    #|{"width":1,"height":1,"tilewidth":16,"tileheight":16,
    #| "tilesets":[
    #|   {"firstgid":1,"source":"https://cdn.example.com/maps/world.tsj?v=1#top"},
    #|   {"firstgid":10,"source":"https://cdn.example.com/maps/sub/q.tsj?v=1"}],
    #| "layers":[{"type":"tilelayer","name":"g","width":1,"height":1,"data":[1]}]}
  let m_url = @tilemap.parse_tiled(url_map, tilesets={
    "https://cdn.example.com/maps/world.tsj?v=1#top": root_rel_tsj,
    "https://cdn.example.com/maps/sub/q.tsj?v=1": q_tsj,
  })
  assert_eq(
    m_url.tilesets[0].image,
    "https://cdn.example.com/tiles/ground.png?v=2#frag",
  )
  assert_eq(
    m_url.tilesets[1].image,
    "https://cdn.example.com/maps/img/terrain.png?token=a/b",
  )
}

///|
test "animated tiles advance via Scene::update and wrap cleanly" {
  let anim_src =
    #|{"width":2,"height":1,"tilewidth":10,"tileheight":10,
    #| "tilesets":[{"firstgid":1,"name":"water","image":"w.png",
    #|   "imagewidth":30,"imageheight":10,"tilewidth":10,"tileheight":10,
    #|   "columns":3,"tilecount":3,
    #|   "tiles":[{"id":0,"animation":[{"tileid":0,"duration":250},{"tileid":2,"duration":250}]}]}],
    #| "layers":[{"type":"tilelayer","name":"g","width":2,"height":1,"data":[1,2]}]}
  let m = @tilemap.parse_tiled(anim_src)
  let s = @scene.Scene::new()
  let _ = @tilemap.spawn_layers(s, m, [@arena.Handle::from_raw(0)])
  let first_u0 = () => {
    for c in s.draw_commands() {
      if c is Quad(_, q) {
        return (q[0].u * 30.0).round()
      }
    }
    -1.0
  }
  assert_eq(first_u0(), 0.0) // frame 0: tileid 0 -> x = 0
  s.update(0.1)
  assert_eq(first_u0(), 0.0) // still frame 0 at t=0.1s
  s.update(0.2)
  assert_eq(first_u0(), 20.0) // frame 1: tileid 2 -> x = 20 at t=0.3s
  s.update(0.25)
  assert_eq(first_u0(), 0.0) // wrapped back to frame 0 at t=0.55s
}

///|
test "viewport culling draws only visible tiles and honors tall overhangs" {
  // 10×10 map of 10-px tiles, all filled with gid 1.
  let cells = Array::make(100, "1").join(",")
  let map_json = "{\"width\":10,\"height\":10,\"tilewidth\":10,\"tileheight\":10," +
    "\"tilesets\":[{\"firstgid\":1,\"name\":\"t\",\"image\":\"t.png\"," +
    "\"imagewidth\":10,\"imageheight\":20,\"tilewidth\":10,\"tileheight\":20,\"columns\":1,\"tilecount\":1}]," +
    "\"layers\":[{\"type\":\"tilelayer\",\"name\":\"g\",\"width\":10,\"height\":10,\"data\":[" +
    cells +
    "]}]}"
  let m = @tilemap.parse_tiled(map_json)
  let s = @scene.Scene::new()
  let world = s.spawn()
  let _ = @tilemap.spawn_layers(
    s,
    m,
    [@arena.Handle::from_raw(0)],
    parent=world,
  )
  // Without visible rect: all 100 tiles (200 tris).
  assert_eq(s.draw_commands().length(), 100)
  // Camera showing [20, 50] × [30, 50] (3 cols × 2 rows, plus 1 row below whose
  // 20-px tall tiles stick up 10 px into y=30..40 => 3 × 3 = 9 tiles = 18 tris).
  let cam = @render.Camera2D(@math.Size(30, 20), center=@math.Vec2(35, 40))
  inspect(
    s.render(cam).summary(),
    content=(
      #|verts=36 indices=54
      #|draw tex=#0 Normal Nearest tris=18
    ),
  )
  // Scrolling the world node completely off-screen culls every tile.
  s.node(world).set_pos(@math.Vec2(500, 500))
  inspect(
    s.render(cam).summary(),
    content=(
      #|verts=0 indices=0
    ),
  )
}

///|
test "isometric map geometry, cell_at round-trip, golden frame, and culling" {
  // 3×2 rectangular isometric map (tile 20×10): pixel_size = (50, 25).
  let iso_src =
    #|{"width":3,"height":2,"tilewidth":20,"tileheight":10,"orientation":"isometric",
    #| "tilesets":[{"firstgid":1,"name":"iso","image":"iso.png",
    #|   "imagewidth":20,"imageheight":10,"tilewidth":20,"tileheight":10,"columns":1,"tilecount":1}],
    #| "layers":[
    #|   {"type":"tilelayer","name":"ground","width":3,"height":2,
    #|    "data":[1, 1, 1,
    #|            1, 0, 1]},
    #|   {"type":"objectgroup","name":"objs","objects":[
    #|     {"id":1,"name":"center00","x":5,"y":5,"width":0,"height":0,"point":true}]}]}
  let m = @tilemap.parse_tiled(iso_src)
  debug_inspect(
    (m.orientation, m.pixel_size()),
    content=(
      #|(Isometric, { width: 50, height: 25 })
    ),
  )
  // Every cell's center round-trips through cell_at.
  for row in 0..<2 {
    for col in 0..<3 {
      let c = m.cell_rect(col, row).center()
      assert_eq(m.cell_at(c), Some((col, row)))
    }
  }
  // Outside the diamond (corner of the bounding box) is None.
  assert_eq(m.cell_at(@math.Vec2(1, 1)), None)
  assert_eq(m.cell_at(@math.Vec2(49, 24)), None)
  // Object at Tiled (th/2, th/2) maps to center of cell (0, 0).
  let o = m.objects("objs")[0]
  assert_eq(m.object_pos(o), m.cell_rect(0, 0).center())
  // Isometric tile object (anchored bottom-center) and rectangle object (dimensions).
  let iso_objs_src =
    #|{"width":3,"height":2,"tilewidth":20,"tileheight":10,"orientation":"isometric",
    #| "tilesets":[{"firstgid":1,"name":"iso","image":"iso.png",
    #|   "imagewidth":20,"imageheight":10,"tilewidth":20,"tileheight":10,"columns":1,"tilecount":1}],
    #| "layers":[{"type":"objectgroup","name":"objs","objects":[
    #|   {"id":1,"name":"tile","gid":1,"x":10,"y":10,"width":20,"height":10},
    #|   {"id":2,"name":"rect","x":0,"y":0,"width":10,"height":10}]}]}
  let mo = @tilemap.parse_tiled(iso_objs_src)
  let tile_obj = mo.objects("objs")[0]
  let rect_obj = mo.objects("objs")[1]
  // Both occupy cell (0, 0) whose origin is (10, 15).
  assert_eq(mo.object_pos(tile_obj), mo.cell_rect(0, 0).origin)
  assert_eq(mo.object_pos(rect_obj), mo.cell_rect(0, 0).origin)
  // Golden frame of the isometric map (5 non-empty tiles).
  let s = @scene.Scene::new()
  let _ = @tilemap.spawn_layers(s, m, [@arena.Handle::from_raw(0)])
  let full_cam = @render.Camera2D(@math.Size(50, 25))
  inspect(
    s.render(full_cam).to_ascii(cols=10, rows=5),
    content=(
      #|..AAAA....
      #|AAAAAAAA..
      #|AAAAAAAAAA
      #|....AAAAAA
      #|....AAAA..
    ),
  )
  // Overlapping wide isometric tiles draw in depth-diagonal order (`col + row`),
  // left-to-right within each diagonal: (0,0), (0,1), (1,0), (1,1), (2,0), (2,1).
  let wide_iso =
    #|{"width":3,"height":2,"tilewidth":20,"tileheight":10,"orientation":"isometric",
    #| "tilesets":[{"firstgid":1,"name":"wide","image":"w.png",
    #|   "imagewidth":40,"imageheight":10,"tilewidth":40,"tileheight":10,"columns":1,"tilecount":1}],
    #| "layers":[{"type":"tilelayer","name":"g","width":3,"height":2,"data":[1,1,1, 1,1,1]}]}
  let mw = @tilemap.parse_tiled(wide_iso)
  let sw = @scene.Scene::new()
  let _ = @tilemap.spawn_layers(sw, mw, [@arena.Handle::from_raw(0)])
  let draw_origins = sw
    .draw_commands()
    .filter_map(c => {
      match c {
        Quad(_, q) => Some((q[0].x, q[0].y))
        _ => None
      }
    })
  // Depth diagonals:
  // d=0: (0,0)=(10,15)
  // d=1: (0,1)=(0,10), (1,0)=(20,10)
  // d=2: (1,1)=(10,5), (2,0)=(30,5)
  // d=3: (2,1)=(20,0)
  debug_inspect(
    draw_origins,
    content=(
      #|[(10, 15), (0, 10), (20, 10), (10, 5), (30, 5), (20, 0)]
    ),
  )
  // Viewport culling on isometric map: top-left sub-viewport sees fewer tiles.
  let sub_cam = @render.Camera2D(@math.Size(20, 10), center=@math.Vec2(20, 20))
  inspect(
    s.render(sub_cam).summary(),
    content=(
      #|verts=12 indices=18
      #|draw tex=#0 Normal Nearest tris=6
    ),
  )
}

///|
test "staggered maps (Y-odd, Y-even, X-odd) geometry, cell_at, and golden frame" {
  let stag_y =
    #|{"width":2,"height":3,"tilewidth":20,"tileheight":10,
    #| "orientation":"staggered","staggeraxis":"y","staggerindex":"odd",
    #| "tilesets":[{"firstgid":1,"name":"s","image":"s.png",
    #|   "imagewidth":20,"imageheight":10,"tilewidth":20,"tileheight":10,"columns":1,"tilecount":1}],
    #| "layers":[{"type":"tilelayer","name":"g","width":2,"height":3,"data":[1,1, 1,1, 1,1]}]}
  let my = @tilemap.parse_tiled(stag_y)
  debug_inspect(
    (my.orientation, my.pixel_size()),
    content=(
      #|(Staggered(axis=Y, index=Odd), { width: 50, height: 20 })
    ),
  )
  for row in 0..<3 {
    for col in 0..<2 {
      let c = my.cell_rect(col, row).center()
      assert_eq(my.cell_at(c), Some((col, row)))
    }
  }
  assert_eq(my.cell_at(@math.Vec2(1, 1)), None)
  let s = @scene.Scene::new()
  let _ = @tilemap.spawn_layers(s, my, [@arena.Handle::from_raw(0)])
  inspect(
    s.render(@render.Camera2D(@math.Size(50, 20))).to_ascii(cols=10, rows=4),
    content=(
      #|AAAAAAAA..
      #|AAAAAAAAAA
      #|AAAAAAAAAA
      #|AAAAAAAA..
    ),
  )
  // Staggered X-odd: 3×2 map, pixel_size = (40, 25).
  let stag_x =
    #|{"width":3,"height":2,"tilewidth":20,"tileheight":10,
    #| "orientation":"staggered","staggeraxis":"x","staggerindex":"odd",
    #| "tilesets":[{"firstgid":1,"name":"s","image":"s.png",
    #|   "imagewidth":20,"imageheight":10,"tilewidth":20,"tileheight":10,"columns":1,"tilecount":1}],
    #| "layers":[{"type":"tilelayer","name":"g","width":3,"height":2,"data":[1,1,1, 1,1,1]}]}
  let mx = @tilemap.parse_tiled(stag_x)
  debug_inspect(
    (mx.orientation, mx.pixel_size()),
    content=(
      #|(Staggered(axis=X, index=Odd), { width: 40, height: 25 })
    ),
  )
  for row in 0..<2 {
    for col in 0..<3 {
      let c = mx.cell_rect(col, row).center()
      assert_eq(mx.cell_at(c), Some((col, row)))
    }
  }
  // Verify painter's order on X-odd: non-staggered cols (0, 2) precede staggered col (1) in row 0.
  let sx = @scene.Scene::new()
  let _ = @tilemap.spawn_layers(sx, mx, [@arena.Handle::from_raw(0)])
  let xs = sx
    .draw_commands()
    .filter_map(c => {
      match c {
        Quad(_, q) => Some(q[0].x)
        _ => None
      }
    })
  debug_inspect(
    xs,
    content=(
      #|[0, 20, 10, 0, 20, 10]
    ),
  )
}
