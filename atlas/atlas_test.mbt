///|
let hash_json : String =
  #|{"frames": {
  #|  "hero.png": {"frame": {"x":2,"y":2,"w":32,"h":48}, "rotated": false, "trimmed": true,
  #|    "spriteSourceSize": {"x":4,"y":6,"w":32,"h":48}, "sourceSize": {"w":40,"h":64}},
  #|  "coin.png": {"frame": {"x":40,"y":2,"w":16,"h":24}, "rotated": true, "trimmed": false,
  #|    "spriteSourceSize": {"x":0,"y":0,"w":16,"h":24}, "sourceSize": {"w":16,"h":24}}
  #|},
  #|"meta": {"image": "sheet.png", "size": {"w":128,"h":64}, "scale": "1"}}

///|
test "TexturePacker hash format, with trimming and rotation" {
  let a = @atlas.parse_texturepacker(hash_json)
  debug_inspect(
    (a.image, a.size, a.names()),
    content=(
      #|("sheet.png", { width: 128, height: 64 }, ["hero.png", "coin.png"])
    ),
  )
  debug_inspect(
    a.frame("hero.png"),
    content=(
      #|Some(
      #|  {
      #|    rect: { origin: { x: 2, y: 2 }, size: { width: 32, height: 48 } },
      #|    rotated: false,
      #|    offset: { x: 4, y: 6 },
      #|    source_size: { width: 40, height: 64 },
      #|  },
      #|)
    ),
  )
  debug_inspect(
    a.frame("coin.png").map(f => f.rotated),
    content=(
      #|Some(true)
    ),
  )
}

///|
test "TexturePacker array format" {
  let src =
    #|{"frames": [
    #|  {"filename": "a", "frame": {"x":0,"y":0,"w":8,"h":8}, "rotated": false},
    #|  {"filename": "b", "frame": {"x":8,"y":0,"w":8,"h":8}, "rotated": false}
    #|], "meta": {"image": "x.png", "size": {"w":16,"h":8}}}
  debug_inspect(
    @atlas.parse_texturepacker(src).names(),
    content=(
      #|["a", "b"]
    ),
  )
}

///|
test "atlas errors" {
  let bad = [
    "not json", "{\"frames\": {}}", "{\"frames\": {\"a\": {\"frame\": {\"x\": 1}}}, \"meta\": {\"size\": {\"w\": 1, \"h\": 1}}}",
  ]
  for src in bad {
    try @atlas.parse_texturepacker(src) catch {
      err => println(err)
    } noraise {
      _ => fail("expected an error for \{src}")
    }
  }
}

///|
test "shelf packing" {
  let p = @atlas.pack(
    [(30, 10), (10, 40), (20, 20), (60, 5)],
    max_width=64,
    padding=2,
  )
  debug_inspect(
    p,
    content=(
      #|{
      #|  width: 64,
      #|  height: 63,
      #|  positions: [(2, 44), (2, 2), (14, 2), (2, 56)],
      #|}
    ),
  )
}

///|
test "compose copies pixels and extrudes edges" {
  // Two 2×1 images: red-green and blue-white.
  let rg : Bytes = [255, 0, 0, 255, 0, 255, 0, 255]
  let bw : Bytes = [0, 0, 255, 255, 255, 255, 255, 255]
  let (px, atlas) = @atlas.compose(
    [("rg", 2, 1, rg), ("bw", 2, 1, bw)],
    max_width=16,
  )
  debug_inspect(
    (
      atlas.size,
      atlas.frame("rg").map(f => f.rect),
      atlas.frame("bw").map(f => f.rect),
    ),
    content=(
      #|(
      #|  { width: 10, height: 5 },
      #|  Some({ origin: { x: 2, y: 2 }, size: { width: 2, height: 1 } }),
      #|  Some({ origin: { x: 6, y: 2 }, size: { width: 2, height: 1 } }),
      #|)
    ),
  )
  let w = atlas.size.width.to_int()
  let at = (x : Int32, y : Int32) => {
    let i = (y * w + x) * 4
    (px[i].to_int(), px[i + 1].to_int(), px[i + 2].to_int())
  }
  // "rg" sits at (2, 2): its left edge repeats into x = 1, its row into y = 1.
  debug_inspect(
    [at(1, 2), at(2, 2), at(3, 2), at(4, 2), at(2, 1), at(0, 0)],
    content=(
      #|[
      #|  (255, 0, 0),
      #|  (255, 0, 0),
      #|  (0, 255, 0),
      #|  (0, 255, 0),
      #|  (255, 0, 0),
      #|  (0, 0, 0),
      #|]
    ),
  )
}

///|
test "rotated + trimmed frames render in the right place with the right uvs" {
  let a = @atlas.parse_texturepacker(hash_json)
  let tex = @arena.Handle::from_raw(0)
  let s = @scene.Scene::new()
  let hero = a.image(tex, "hero.png").unwrap()
  let coin = a.image(tex, "coin.png").unwrap()
  let h = s.spawn(visual=Sprite(hero), anchor=@math.zero)
  let c = s.spawn(
    visual=Sprite(coin),
    anchor=@math.zero,
    pos=@math.Vec2(100, 0),
  )
  // The node is the untrimmed size; the trimmed frame sits inside it.
  debug_inspect(
    (s.node(h).size(), s.node(c).size()),
    content=(
      #|({ width: 40, height: 64 }, { width: 16, height: 24 })
    ),
  )
  let quads = s
    .draw_commands()
    .map(cmd => {
      match cmd {
        Quad(_, q) =>
          q.iter().map(v => (v.x, v.y, v.u * 128.0, v.v * 64.0)).collect()
        _ => []
      }
    })
  // Hero: x 4..36, y (64 - 6 - 48)..(64 - 6) = 10..58; uv = its frame.
  // Coin (rotated): bottom-left gets the region's top-left texel corner.
  debug_inspect(
    quads,
    content=(
      #|[
      #|  [(4, 10, 2, 50), (36, 10, 34, 50), (36, 58, 34, 2), (4, 58, 2, 2)],
      #|  [
      #|    (100, 0, 40, 2),
      #|    (116, 0, 40, 18),
      #|    (116, 24, 64, 18),
      #|    (100, 24, 64, 2),
      #|  ],
      #|]
    ),
  )
}

///|
test "pack and compose guard their inputs" {
  debug_inspect(
    @atlas.pack([]),
    content=(
      #|{ width: 0, height: 0, positions: [] }
    ),
  )
  try @atlas.compose([("bad", 2, 2, b"\x00\x00")]) catch {
    err =>
      inspect(
        err,
        content=(
          #|atlas frame "bad": needs 16 bytes of RGBA, got 2
        ),
      )
  } noraise {
    _ => fail("expected an error")
  }
}
