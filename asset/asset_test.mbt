///|
/// A fake `AssetLoader` for headless unit tests. Supports both immediate mode
/// (like `NativeGpu`) and deferred/manual completion (like `WebGpu`), and logs
/// every load and texture destruction call.
struct FakeLoader {
  texts : Map[String, String]
  textures : Map[String, (Int32, Int32)]
  immediate : Bool
  mut next_tex_id : Int32
  text_calls : Array[String]
  texture_calls : Array[String]
  destroyed : Array[@arena.Handle[@render.Texture]]
  pending_texts : Array[(String, (String) -> Unit, (@asset.AssetError) -> Unit)]
  pending_textures : Array[
    (
      String,
      (@arena.Handle[@render.Texture], @render.Texture) -> Unit,
      (@asset.AssetError) -> Unit,
    ),
  ]
}

///|
fn FakeLoader::new(
  texts~ : Map[String, String] = Map([]),
  textures~ : Map[String, (Int32, Int32)] = Map([]),
  immediate~ : Bool = false,
) -> FakeLoader {
  {
    texts,
    textures,
    immediate,
    next_tex_id: 1,
    text_calls: [],
    texture_calls: [],
    destroyed: [],
    pending_texts: [],
    pending_textures: [],
  }
}

///|
fn FakeLoader::alloc_texture(
  self : FakeLoader,
  w : Int32,
  h : Int32,
) -> (@arena.Handle[@render.Texture], @render.Texture) {
  let id = self.next_tex_id
  self.next_tex_id += 1
  (@arena.Handle::from_raw(id), { width: w, height: h, })
}

///|
impl @asset.AssetLoader for FakeLoader with fn load_text(
  self,
  path,
  on_done,
  on_err,
) {
  self.text_calls.push(path)
  if self.immediate {
    match self.texts.get(path) {
      Some(s) => on_done(s)
      None => on_err(NotFound(path~))
    }
  } else {
    self.pending_texts.push((path, on_done, on_err))
  }
}

///|
impl @asset.AssetLoader for FakeLoader with fn load_texture(
  self,
  path,
  on_done,
  on_err,
) {
  self.texture_calls.push(path)
  if self.immediate {
    match self.textures.get(path) {
      Some((w, h)) => {
        let (handle, info) = self.alloc_texture(w, h)
        on_done(handle, info)
      }
      None => on_err(NotFound(path~))
    }
  } else {
    self.pending_textures.push((path, on_done, on_err))
  }
}

///|
impl @asset.AssetLoader for FakeLoader with fn destroy_texture(self, h) {
  self.destroyed.push(h)
}

///|
/// Resolve a single queued text request matching `path` (removing it from queue).
fn FakeLoader::complete_text(self : FakeLoader, path : String) -> Bool {
  for i, item in self.pending_texts {
    if item.0 == path {
      let (_, on_done, on_err) = self.pending_texts.remove(i)
      match self.texts.get(path) {
        Some(s) => on_done(s)
        None => on_err(NotFound(path~))
      }
      return true
    }
  }
  false
}

///|
/// Resolve a single queued texture request matching `path` (removing it from queue).
fn FakeLoader::complete_texture(self : FakeLoader, path : String) -> Bool {
  for i, item in self.pending_textures {
    if item.0 == path {
      let (_, on_done, on_err) = self.pending_textures.remove(i)
      match self.textures.get(path) {
        Some((w, h)) => {
          let (handle, info) = self.alloc_texture(w, h)
          on_done(handle, info)
        }
        None => on_err(NotFound(path~))
      }
      return true
    }
  }
  false
}

///|
/// Drain all currently queued text and texture callbacks until nothing remains.
fn FakeLoader::flush_all(self : FakeLoader) -> Unit {
  while !self.pending_texts.is_empty() || !self.pending_textures.is_empty() {
    while !self.pending_texts.is_empty() {
      let (path, on_done, on_err) = self.pending_texts.remove(0)
      match self.texts.get(path) {
        Some(s) => on_done(s)
        None => on_err(NotFound(path~))
      }
    }
    while !self.pending_textures.is_empty() {
      let (path, on_done, on_err) = self.pending_textures.remove(0)
      match self.textures.get(path) {
        Some((w, h)) => {
          let (handle, info) = self.alloc_texture(w, h)
          on_done(handle, info)
        }
        None => on_err(NotFound(path~))
      }
    }
  }
}

///|
test "path normalization and relative resolution" {
  debug_inspect(
    [
      @asset.normalize_path("./maps/level1/../level2/world.tmj"),
      @asset.normalize_path("tiles\\grass.png"),
      @asset.resolve_path("maps/level1.tmj", "tiles.png"),
      @asset.resolve_path("maps/sub/level1.tmj", "../shared/tiles.png"),
      @asset.resolve_path("world.tmj", "tiles.png"),
      @asset.resolve_path("maps/level1.tmj", "/abs/tiles.png"),
    ],
    content=(
      #|[
      #|  "maps/level2/world.tmj",
      #|  "tiles/grass.png",
      #|  "maps/tiles.png",
      #|  "maps/shared/tiles.png",
      #|  "tiles.png",
      #|  "/abs/tiles.png",
      #|]
    ),
  )
}

///|
test "concurrent load deduplication and shared-scope lifetimes" {
  let loader = FakeLoader::new(textures={
    "hero.png": (32, 32),
    "bg.png": (64, 64),
  })
  let assets = @asset.Assets::new(loader)
  let s1 = assets.scope("level_1")
  let s2 = assets.scope("ui")
  // Same path requested concurrently across two scopes (with `./` alias):
  // backend must only be called once.
  let a = assets.load_texture("hero.png", scope=s1)
  let b = assets.load_texture("./hero.png", scope=s2)
  let bg = assets.load_texture("bg.png", scope=s1)
  assert_eq(loader.texture_calls, ["hero.png", "bg.png"])
  assert_eq(assets.ready(s1), false)
  assert_eq(assets.progress(s1), 0.0)
  // Finish hero.png -> both scopes' loads resolve to the exact same handle.
  assert_true(loader.complete_texture("hero.png"))
  assert_eq(a.get(), b.get())
  assert_eq(assets.ready(s2), true)
  assert_eq(assets.progress(s2), 1.0)
  assert_eq(assets.ready(s1), false)
  assert_eq(assets.progress(s1), 0.5)
  // Finish bg.png -> s1 is now ready.
  assert_true(loader.complete_texture("bg.png"))
  assert_eq(assets.ready(s1), true)
  assert_eq(assets.progress(s1), 1.0)
  let hero_handle = a.get().unwrap().handle
  let bg_handle = bg.get().unwrap().handle
  // Unload s1: bg.png is destroyed, hero.png stays alive because s2 still holds it!
  assets.unload(s1)
  assert_eq(loader.destroyed, [bg_handle])
  assert_true(assets.texture("hero.png") is Some(_))
  assert_true(assets.texture("bg.png") is None)
  // Unloading s1 a second time is a safe no-op; recreating "level_1" gives a new scope.
  let s1_new = assets.scope("level_1")
  assert_true(s1_new != s1)
  assets.unload(s1)
  assert_true(assets.is_active(s1_new))
  // Unload s2: now hero.png has zero retaining scopes and is destroyed.
  assets.unload(s2)
  assert_eq(loader.destroyed, [bg_handle, hero_handle])
  assert_true(assets.texture("hero.png") is None)
}

///|
test "unloading a scope mid-flight frees cancelled textures and preserves shared ones" {
  let loader = FakeLoader::new(textures={
    "solo.png": (16, 16),
    "shared.png": (16, 16),
  })
  let assets = @asset.Assets::new(loader)
  let s1 = assets.scope("temp")
  let s2 = assets.scope("keep")
  let solo = assets.load_texture("solo.png", scope=s1)
  let sh1 = assets.load_texture("shared.png", scope=s1)
  let sh2 = assets.load_texture("shared.png", scope=s2)
  // Unload s1 before either backend callback arrives.
  assets.unload(s1)
  assert_eq(solo.error(), Some(@asset.AssetError::Unloaded(path="solo.png")))
  assert_eq(sh1.error(), Some(@asset.AssetError::Unloaded(path="shared.png")))
  assert_true(sh2.is_pending())
  // Now backend finishes both: solo.png must be immediately destroyed (no leak!),
  // while shared.png resolves for s2 and stays alive.
  loader.flush_all()
  assert_eq(loader.destroyed.length(), 1)
  assert_true(assets.texture("solo.png") is None)
  assert_true(sh2.is_ready())
  assert_true(assets.texture("shared.png") is Some(_))
  let shared_h = sh2.get().unwrap().handle
  assets.unload(s2)
  assert_eq(loader.destroyed.length(), 2)
  assert_eq(loader.destroyed[1], shared_h)
}

///|
test "load_atlas loads JSON + image, shares across scopes, and reports InvalidAtlas" {
  let atlas_json =
    #|{"frames":{"hero":{"frame":{"x":0,"y":0,"w":16,"h":16}}},
    #| "meta":{"image":"sprites.png","size":{"w":64,"h":64}}}
  let loader = FakeLoader::new(
    texts={ "art/ui.json": atlas_json, "art/bad.json": "{not json" },
    textures={ "art/sprites.png": (64, 64) },
  )
  let assets = @asset.Assets::new(loader)
  let s1 = assets.scope("s1")
  let s2 = assets.scope("s2")
  let l1 = assets.load_atlas("art/ui.json", scope=s1)
  // Progress starts at 0, advances to 0.5 after JSON arrives, 1.0 after texture.
  assert_eq(assets.progress(s1), 0.0)
  assert_true(loader.complete_text("art/ui.json"))
  assert_eq(assets.progress(s1), 0.5)
  assert_true(loader.complete_texture("art/sprites.png"))
  assert_eq(assets.progress(s1), 1.0)
  let a1 = l1.get().unwrap()
  assert_true(a1.image("hero") is Some(_))
  // Loading the same atlas in s2 is a cache hit and retains the underlying texture.
  let l2 = assets.load_atlas("art/ui.json", scope=s2)
  assert_true(l2.is_ready())
  assert_eq(loader.text_calls.length(), 1)
  assert_eq(loader.texture_calls.length(), 1)
  assets.unload(s1)
  assert_eq(loader.destroyed.length(), 0) // s2 still retains art/sprites.png!
  assets.unload(s2)
  assert_eq(loader.destroyed, [a1.texture.handle])
  // Malformed atlas raises InvalidAtlas.
  let s3 = assets.scope("s3")
  let bad = assets.load_atlas("art/bad.json", scope=s3)
  loader.flush_all()
  assert_true(bad.error() is Some(InvalidAtlas(path="art/bad.json", ..)))
}

///|
test "load_font loads multi-page BMFont in page order even when pages finish out of order" {
  let fnt =
    #|info face="Demo" size=16
    #|common lineHeight=20 base=16 scaleW=64 scaleH=64 pages=2
    #|page id=0 file="page0.png"
    #|page id=1 file="page1.png"
    #|char id=65 x=0 y=0 width=10 height=12 xoffset=0 yoffset=0 xadvance=10 page=0
    #|char id=66 x=0 y=0 width=10 height=12 xoffset=0 yoffset=0 xadvance=10 page=1
  let loader = FakeLoader::new(texts={ "fonts/ui.fnt": fnt }, textures={
    "fonts/page0.png": (64, 64),
    "fonts/page1.png": (64, 64),
  })
  let assets = @asset.Assets::new(loader)
  let scope = assets.scope("ui")
  let fl = assets.load_font("fonts/ui.fnt", scope~)
  assert_true(loader.complete_text("fonts/ui.fnt"))
  // Complete page 1 BEFORE page 0: resulting pages array must still be [page0, page1].
  assert_true(loader.complete_texture("fonts/page1.png"))
  assert_true(fl.is_pending())
  assert_true(loader.complete_texture("fonts/page0.png"))
  let font_asset = fl.get().unwrap()
  assert_eq(font_asset.pages.length(), 2)
  // page1 got id #1 (completed first), page0 got id #2 (completed second).
  // Order in FontAsset::pages MUST match page id [0, 1], i.e. [#2, #1]!
  debug_inspect(
    font_asset.pages.map(p => p.handle.index()),
    content=(
      #|[2, 1]
    ),
  )
  let face = font_asset.face()
  assert_eq(face.pages.length(), 2)
}

///|
test "load_tilemap resolves external .tsj tilesets, base64/zlib layers, and renders" {
  let map_json =
    #|{"width":4,"height":3,"tilewidth":10,"tileheight":10,"orientation":"orthogonal",
    #| "tilesets":[{"firstgid":1,"source":"tilesets/ground.tsj"}],
    #| "layers":[{"type":"tilelayer","name":"ground","width":4,"height":3,
    #|   "encoding":"base64","compression":"zlib",
    #|   "data":"eJxjZGBgYETCTAwIAGQ3MEHFYBgAChAAkQ=="}]}
  let tsj_json =
    #|{"name":"ground","image":"../img/ground.png","imagewidth":20,"imageheight":20,
    #| "tilewidth":10,"tileheight":10,"columns":2,"tilecount":4}
  let loader = FakeLoader::new(
    texts={ "maps/level1.tmj": map_json, "maps/tilesets/ground.tsj": tsj_json },
    textures={ "maps/img/ground.png": (20, 20) },
  )
  let assets = @asset.Assets::new(loader)
  let scope = assets.scope("level_1")
  let ml = assets.load_tilemap("maps/level1.tmj", scope~)
  loader.flush_all()
  let tm = ml.get().unwrap()
  assert_eq(tm.textures.length(), 1)
  assert_eq(loader.texture_calls, ["maps/img/ground.png"])
  let s = @scene.Scene::new()
  let _ = tm.spawn_layers(s)
  inspect(
    s.render(@render.Camera2D(@math.Size(40, 30))).to_ascii(cols=8, rows=6),
    content=(
      #|BBBBBBBB
      #|BBBBBBBB
      #|BB....BB
      #|BB....BB
      #|BBBBBBBB
      #|BBBBBBBB
    ),
  )
  assets.unload(scope)
  assert_eq(loader.destroyed, [tm.textures[0].handle])
}

///|
test "Director async script helpers (Load::wait and Assets::wait_scope)" {
  let loader = FakeLoader::new(texts={ "story.txt": "Once upon a time" }, textures={
    "hero.png": (32, 32),
  })
  let assets = @asset.Assets::new(loader)
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 100)),
  )
  let log : Array[String] = []
  let scope = assets.scope("intro")
  let _ = d.script(() => {
    let txt_load = assets.load_text("story.txt", scope~)
    let tex_load = assets.load_texture("hero.png", scope~)
    log.push("loading")
    assets.wait_scope(d, scope)
    let txt = txt_load.wait(d)
    let tex = tex_load.wait(d)
    log.push("ready:\{txt}:\{tex.size.width.to_int()}")
  })
  // Script started and suspended waiting for scope.
  assert_eq(log, ["loading"])
  let _ = d.tick(1.0 / 60.0)
  assert_eq(log, ["loading"])
  // Complete text only: still waiting.
  assert_true(loader.complete_text("story.txt"))
  let _ = d.tick(1.0 / 60.0)
  assert_eq(log, ["loading"])
  // Complete texture: next tick resumes the script and finishes!
  assert_true(loader.complete_texture("hero.png"))
  let _ = d.tick(1.0 / 60.0)
  assert_eq(log, ["loading", "ready:Once upon a time:32"])
  assert_eq(d.take_errors().length(), 0)
  // Synchronous loader (like NativeGpu) resolves immediately without hanging.
  let sync_loader = FakeLoader::new(
    texts={ "missing.txt": "ok" },
    immediate=true,
  )
  let sync_assets = @asset.Assets::new(sync_loader)
  let s2 = sync_assets.scope("sync")
  let caught : Array[String] = []
  let _ = d.script(() => {
    try {
      let _ = sync_assets.load_text("nope.txt", scope=s2).wait(d)
    } catch {
      err => caught.push("\{err}")
    }
  })
  assert_eq(caught, ["asset not found: nope.txt"])
}

///|
test "register_texture allows procedural textures in scopes without backend fetch" {
  let loader = FakeLoader::new(
    texts={
      "world.tmj": "{\"width\":1,\"height\":1,\"tilewidth\":16,\"tileheight\":16," +
      "\"tilesets\":[{\"firstgid\":1,\"name\":\"t\",\"image\":\"proc.png\"," +
      "\"imagewidth\":16,\"imageheight\":16,\"tilewidth\":16,\"tileheight\":16,\"columns\":1,\"tilecount\":1}]," +
      "\"layers\":[{\"type\":\"tilelayer\",\"name\":\"g\",\"width\":1,\"height\":1,\"data\":[1]}]}",
    },
    immediate=true,
  )
  let assets = @asset.Assets::new(loader)
  let scope = assets.scope("level")
  let h : @arena.Handle[@render.Texture] = @arena.Handle::from_raw(42)
  let _ = assets.register_texture("proc.png", h, @math.Size(16, 16), scope~)
  let tm = assets.load_tilemap("world.tmj", scope~).get().unwrap()
  // Backend load_texture was never called because proc.png was already registered.
  assert_eq(loader.texture_calls.length(), 0)
  assert_eq(tm.textures[0].handle, h)
  assets.unload(scope)
  assert_eq(loader.destroyed, [h])
}

///|
test "unloading a scope wakes waiting Director scripts with Unloaded; failed loads can retry" {
  let loader = FakeLoader::new()
  let assets = @asset.Assets::new(loader)
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 100)),
  )
  let scope = assets.scope("cutscene")
  let caught : Array[String] = []
  let _ = d.script(() => {
    try {
      let _ = assets.load_text("script.txt", scope~).wait(d)
    } catch {
      err => caught.push("\{err}")
    }
  })
  assert_eq(caught, [])
  // Unload scope before the backend resolves -> next tick wakes script with Unloaded.
  assets.unload(scope)
  let _ = d.tick(1.0 / 60.0)
  assert_eq(caught, ["asset scope unloaded while loading: script.txt"])
  // Retry after failure: first fails NotFound, then succeeds once file exists.
  let s2 = assets.scope("retry")
  let l1 = assets.load_text("late.txt", scope=s2)
  loader.flush_all()
  assert_eq(l1.error(), Some(@asset.AssetError::NotFound(path="late.txt")))
  loader.texts["late.txt"] = "arrived"
  let l2 = assets.load_text("late.txt", scope=s2)
  loader.flush_all()
  assert_eq(l2.get(), Some("arrived"))
}

///|
test "cross-manager scope isolation and Load::result Pending error" {
  let la = FakeLoader::new(texts={ "a.txt": "alpha" }, immediate=true)
  let lb = FakeLoader::new(texts={ "a.txt": "beta" })
  let a = @asset.Assets::new(la)
  let b = @asset.Assets::new(lb)
  let sa = a.scope("shared_name")
  let sb = b.scope("shared_name")
  let _ = a.load_text("a.txt", scope=sa)
  let pending_b = b.load_text("a.txt", scope=sb)
  // Pending Load::result raises Pending, not Unloaded.
  let pending_err = try {
    let _ = pending_b.result()
    ""
  } catch {
    err => "\{err}"
  }
  assert_eq(pending_err, "asset still loading: a.txt")
  // Foreign scope cannot inspect, load into, or unload another Assets manager.
  assert_eq(a.is_active(sb), false)
  assert_eq(a.ready(sb), false)
  assert_eq(a.progress(sb), 0.0)
  let foreign_load = a.load_text("a.txt", scope=sb)
  assert_eq(
    foreign_load.error(),
    Some(@asset.AssetError::Unloaded(path="a.txt")),
  )
  a.unload(sb) // must NOT unload sa!
  assert_eq(a.is_active(sa), true)
  assert_eq(a.text("a.txt"), Some("alpha"))
  lb.flush_all()
  assert_eq(pending_b.get(), Some("beta"))
}

///|
test "register_texture preserves handles retained by other scopes and frees inactive owned handles" {
  let atlas_json =
    #|{"frames":{"hero":{"frame":{"x":0,"y":0,"w":16,"h":16}}},
    #| "meta":{"image":"sprites.png","size":{"w":64,"h":64}}}
  let loader = FakeLoader::new(
    texts={ "ui.json": atlas_json },
    textures={ "sprites.png": (64, 64) },
    immediate=true,
  )
  let assets = @asset.Assets::new(loader)
  let s1 = assets.scope("s1")
  let s2 = assets.scope("s2")
  let a1 = assets.load_atlas("ui.json", scope=s1).get().unwrap()
  let old_h = a1.texture.handle
  // Replacing sprites.png in s2 must NOT destroy old_h while s1 is still active,
  // and must evict cached ui.json atlas so future loads see the new handle.
  let new_h : @arena.Handle[@render.Texture] = @arena.Handle::from_raw(99)
  let _ = assets.register_texture(
    "sprites.png",
    new_h,
    @math.Size(64, 64),
    scope=s2,
  )
  assert_eq(loader.destroyed, [])
  let a2 = assets.load_atlas("ui.json", scope=s2).get().unwrap()
  assert_eq(a2.texture.handle, new_h)
  // Unloading s1 now frees old_h; new_h stays alive for s2.
  assets.unload(s1)
  assert_eq(loader.destroyed, [old_h])
  // Registering an owned texture into an already-unloaded scope frees it immediately.
  let leaked_h : @arena.Handle[@render.Texture] = @arena.Handle::from_raw(77)
  let _ = assets.register_texture(
    "temp.png",
    leaked_h,
    @math.Size(8, 8),
    scope=s1,
    owned=true,
  )
  assert_eq(loader.destroyed, [old_h, leaked_h])
  assets.unload(s2)
  assert_eq(loader.destroyed, [old_h, leaked_h, new_h])
}

///|
test "compound parse failures evict bad descriptors so retries refetch fresh text" {
  let loader = FakeLoader::new(
    texts={
      "bad.json": "{broken",
      "map.tmj": "{\"width\":1,\"height\":1,\"tilewidth\":10,\"tileheight\":10,\"tilesets\":[{\"firstgid\":1,\"source\":\"ext.tsj\"}],\"layers\":[{\"type\":\"tilelayer\",\"name\":\"g\",\"width\":1,\"height\":1,\"data\":[1]}]}",
      "ext.tsj": "{broken tsj",
    },
    textures={ "sprites.png": (64, 64), "tiles.png": (10, 10) },
    immediate=true,
  )
  let assets = @asset.Assets::new(loader)
  let s = assets.scope("retry_compound")
  let bad_atlas = assets.load_atlas("bad.json", scope=s)
  assert_true(bad_atlas.error() is Some(InvalidAtlas(path="bad.json", ..)))
  // Fix bad.json and retry -> must refetch instead of reusing cached "{broken".
  loader.texts["bad.json"] = (
    #|{"frames":{"a":{"frame":{"x":0,"y":0,"w":8,"h":8}}},
    #| "meta":{"image":"sprites.png","size":{"w":64,"h":64}}}
  )
  let fixed_atlas = assets.load_atlas("bad.json", scope=s)
  assert_true(fixed_atlas.is_ready())
  // Same for external .tsj parse failure.
  let bad_map = assets.load_tilemap("map.tmj", scope=s)
  assert_true(bad_map.error() is Some(InvalidTilemap(path="map.tmj", ..)))
  loader.texts["ext.tsj"] = (
    #|{"name":"t","image":"tiles.png","imagewidth":10,"imageheight":10,
    #| "tilewidth":10,"tileheight":10,"columns":1,"tilecount":1}
  )
  let fixed_map = assets.load_tilemap("map.tmj", scope=s)
  assert_true(fixed_map.is_ready())
}

///|
test "normalize_path and resolve_path preserve URL origins, root-relative paths, and query/fragment" {
  debug_inspect(
    [
      @asset.normalize_path("https://cdn.example.com/maps/sub/../a.tmj?v=1#top"),
      @asset.normalize_path("maps/./a.png?token=a/b#frag"),
      @asset.resolve_path(
        "https://cdn.example.com/maps/sub/a.tmj?v=1#top", "../img/t.png?v=2#frag",
      ),
      @asset.resolve_path(
        "https://cdn.example.com/maps/world.tmj?v=1", "/tiles/ground.png?v=3",
      ),
      @asset.resolve_path("/maps/sub/a.tmj?v=1", "../img/t.png#sec"),
    ],
    content=(
      #|[
      #|  "https://cdn.example.com/maps/a.tmj?v=1#top",
      #|  "maps/a.png?token=a/b#frag",
      #|  "https://cdn.example.com/maps/img/t.png?v=2#frag",
      #|  "https://cdn.example.com/tiles/ground.png?v=3",
      #|  "/maps/img/t.png#sec",
      #|]
    ),
  )
}

///|
test "in-flight multi-page load_font picks up register_texture replacement without stale handles" {
  let fnt =
    #|info face="Demo" size=16
    #|common lineHeight=20 base=16 scaleW=64 scaleH=64 pages=2
    #|page id=0 file="page0.png"
    #|page id=1 file="page1.png"
    #|char id=65 x=0 y=0 width=10 height=12 xoffset=0 yoffset=0 xadvance=10 page=0
    #|char id=66 x=0 y=0 width=10 height=12 xoffset=0 yoffset=0 xadvance=10 page=1
  let loader = FakeLoader::new(texts={ "fonts/ui.fnt": fnt }, textures={
    "fonts/page0.png": (64, 64),
    "fonts/page1.png": (64, 64),
  })
  let assets = @asset.Assets::new(loader)
  let s1 = assets.scope("s1")
  let s2 = assets.scope("s2")
  let fl = assets.load_font("fonts/ui.fnt", scope=s1)
  assert_true(loader.complete_text("fonts/ui.fnt"))
  // Page 0 completes first (handle #1), page 1 is still pending.
  assert_true(loader.complete_texture("fonts/page0.png"))
  let old_h0 = assets.texture("fonts/page0.png").unwrap().handle
  // Replace page 0 while load_font is still in flight!
  let new_h0 : @arena.Handle[@render.Texture] = @arena.Handle::from_raw(50)
  let _ = assets.register_texture(
    "fonts/page0.png",
    new_h0,
    @math.Size(64, 64),
    scope=s2,
  )
  // Even if s2 unloads before page 1 completes, s1's in-flight load retains new_h0.
  assets.unload(s2)
  assert_eq(loader.destroyed, [])
  // Now page 1 finishes: font must resolve with new_h0, NOT stale old_h0!
  assert_true(loader.complete_texture("fonts/page1.png"))
  let fa = fl.get().unwrap()
  assert_eq(fa.pages[0].handle, new_h0)
  let h1 = fa.pages[1].handle
  // Unloading s1 destroys old_h0, new_h0, and h1 once each.
  assets.unload(s1)
  assert_eq(loader.destroyed.length(), 3)
  assert_true(loader.destroyed.contains(old_h0))
  assert_true(loader.destroyed.contains(new_h0))
  assert_true(loader.destroyed.contains(h1))
}

///|
test "re-registering a retired texture handle preserves ownership until all scopes unload" {
  let loader = FakeLoader::new(textures={ "a.png": (16, 16) }, immediate=true)
  let assets = @asset.Assets::new(loader)
  let s1 = assets.scope("s1")
  let s2 = assets.scope("s2")
  let s3 = assets.scope("s3")
  let handle_a = assets.load_texture("a.png", scope=s1).get().unwrap().handle
  let handle_b : @arena.Handle[@render.Texture] = @arena.Handle::from_raw(88)
  // Replace a.png with handle_b -> handle_a is retired (retained by s1).
  let _ = assets.register_texture(
    "a.png",
    handle_b,
    @math.Size(16, 16),
    scope=s2,
  )
  // Re-register handle_a under another path in s3.
  let _ = assets.register_texture(
    "alias.png",
    handle_a,
    @math.Size(16, 16),
    scope=s3,
  )
  // Unloading s1 must NOT destroy handle_a while s3 still holds it!
  assets.unload(s1)
  assert_eq(loader.destroyed, [])
  // Unloading s3 destroys handle_a exactly once.
  assets.unload(s3)
  assert_eq(loader.destroyed, [handle_a])
  assets.unload(s2)
  assert_eq(loader.destroyed, [handle_a, handle_b])
}

///|
test "load_font supports sparse BMFont page IDs" {
  let sparse_fnt =
    #|info face="Sparse" size=16
    #|common lineHeight=20 base=16 scaleW=64 scaleH=64 pages=3
    #|page id=2 file="c.png"
    #|char id=67 x=0 y=0 width=10 height=12 xoffset=0 yoffset=0 xadvance=10 page=2
  let loader = FakeLoader::new(
    texts={ "fonts/sparse.fnt": sparse_fnt },
    textures={ "fonts/c.png": (64, 64) },
    immediate=true,
  )
  let assets = @asset.Assets::new(loader)
  let scope = assets.scope("ui")
  let fa = assets.load_font("fonts/sparse.fnt", scope~).get().unwrap()
  assert_eq(loader.texture_calls, ["fonts/c.png"])
  assert_eq(fa.pages.length(), 3)
  assert_eq(fa.pages[0].handle.index(), -1)
  assert_eq(fa.pages[1].handle.index(), -1)
  assert_eq(fa.pages[2].handle.index(), 1)
}
