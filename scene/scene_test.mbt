///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
fn sprite(tex : Int32, w : Double, h : Double) -> @scene.Visual {
  Sprite(@scene.Image(@arena.Handle::from_raw(tex), @math.Size(w, h)))
}

///|
fn names(s : @scene.Scene, ids : Array[@scene.NodeId]) -> Array[String] {
  ids.map(id => s.node(id).name())
}

///|
test "spawn defaults follow cocos2d-x: sprites are centered and sized" {
  let s = @scene.Scene::new()
  let hero = s.spawn(visual=sprite(0, 32, 48), pos=v(100, 100))
  let box = s.spawn(visual=Solid, size=@math.Size(10, 10))
  debug_inspect(
    (s.node(hero).size(), s.node(hero).anchor()),
    content=(
      #|({ width: 32, height: 48 }, { x: 0.5, y: 0.5 })
    ),
  )
  debug_inspect(
    (s.node(box).size(), s.node(box).anchor()),
    content=(
      #|({ width: 10, height: 10 }, { x: 0, y: 0 })
    ),
  )
  debug_inspect(
    s.to_world(hero, v(0, 0)),
    content=(
      #|{ x: 84, y: 76 }
    ),
  ) // bottom-left corner
}

///|
test "children are ordered by z, then arrival; set_z moves to the back of its z" {
  let s = @scene.Scene::new()
  let a = s.spawn(name="a")
  let b = s.spawn(name="b", z=1)
  let _ = s.spawn(name="c")
  let _ = s.spawn(name="d", z=-1)
  debug_inspect(
    names(s, s.children(s.root())),
    content=(
      #|["d", "a", "c", "b"]
    ),
  )
  s.node(a).set_z(1) // now last among z = 1
  s.node(b).set_z(1) // unchanged z: no-op, keeps its place
  debug_inspect(
    names(s, s.children(s.root())),
    content=(
      #|["d", "c", "b", "a"]
    ),
  )
}

///|
test "names, paths, reparenting" {
  let s = @scene.Scene::new()
  let hud = s.spawn(name="hud")
  let score = s.spawn(parent=hud, name="score")
  debug_inspect(
    (s.find("hud/score") == Some(score), s.find("hud/lives")),
    content=(
      #|(true, None)
    ),
  )
  inspect(
    s.reparent(hud, score),
    content=(
      #|false
    ),
  ) // would create a cycle
  inspect(
    s.reparent(s.root(), hud),
    content=(
      #|false
    ),
  ) // root can't move
  let world = s.spawn(name="world")
  inspect(
    s.reparent(score, world),
    content=(
      #|true
    ),
  )
  debug_inspect(
    (s.parent(score) == Some(world), s.find("world/score") == Some(score)),
    content=(
      #|(true, true)
    ),
  )
}

///|
test "destroy removes the subtree; stale ids are safe" {
  let s = @scene.Scene::new()
  let a = s.spawn(name="a")
  let b = s.spawn(parent=a, name="b")
  let c = s.spawn(parent=b, name="c")
  let other = s.spawn(name="other")
  inspect(
    s.count(),
    content=(
      #|5
    ),
  )
  s.destroy(a)
  debug_inspect(
    (s.count(), s.is_alive(a), s.is_alive(c), s.is_alive(other)),
    content=(
      #|(2, false, false, true)
    ),
  )
  // Edits through stale ids do nothing; reads give defaults.
  s.node(c)..set_pos(v(1, 2))..set_z(3) |> ignore
  debug_inspect(
    (s.node(c).pos(), s.node(c).name(), s.node(b).alive()),
    content=(
      #|({ x: 0, y: 0 }, "", false)
    ),
  )
  s.destroy(s.root())
  inspect(
    s.count(),
    content=(
      #|2
    ),
  )
}

///|
test "world transforms compose down the tree" {
  let s = @scene.Scene::new()
  let parent = s.spawn(pos=v(100, 0))
  s.node(parent)..set_rotation(@libm.PI / 2.0)..set_scale(v(2, 2)) |> ignore
  let child = s.spawn(parent~, pos=v(10, 0))
  let p = s.to_world(child, v(0, 0))
  assert_true(p.approx_eq(v(100, 20)))
  guard s.to_local(child, p) is Some(back) else { fail("invertible") }
  assert_true(back.approx_eq(v(0, 0)))
}

///|
/// A small level used by the golden-frame tests.
fn level() -> (@scene.Scene, @scene.NodeId, @scene.NodeId) {
  let s = @scene.Scene::new()
  let _ = s.spawn(visual=Solid, size=@math.Size(320, 40), name="ground")
  let hero = s.spawn(visual=sprite(0, 40, 60), pos=v(80, 70), name="hero")
  // The shield is the hero's child but drawn behind it (z < 0).
  let _ = s.spawn(
    parent=hero,
    visual=sprite(1, 60, 30),
    pos=v(40, 30),
    z=-1,
    name="shield",
  )
  let panel = s.spawn(
    visual=Empty,
    pos=v(200, 60),
    size=@math.Size(80, 60),
    name="panel",
  )
  s.node(panel).set_clip(true)
  let _ = s.spawn(
    parent=panel,
    visual=sprite(2, 120, 40),
    pos=v(60, 30),
    name="banner",
  ) // wider than the panel: clipped
  (s, hero, panel)
}

///|
test "golden frame" {
  let (s, _, _) = level()
  let plan = s.render(@render.Camera2D(@math.Size(320, 160)))
  inspect(
    plan.summary(),
    content=(
      #|verts=16 indices=24
      #|draw solid Normal Linear tris=2
      #|draw tex=#1 Normal Linear tris=2
      #|draw tex=#0 Normal Linear tris=2
      #|clip 200,60 80x60
      #|draw tex=#2 Normal Linear tris=2
    ),
  )
  inspect(
    plan.to_ascii(cols=32, rows=16),
    content=(
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|....................CCCCCCCC....
      #|......AAAA..........CCCCCCCC....
      #|......AAAABBB.......CCCCCCCC....
      #|......AAAABBB.......CCCCCCCC....
      #|......AAAABBB...................
      #|......AAAABBB...................
      #|......AAAA......................
      #|################################
      #|################################
      #|################################
      #|################################
    ),
  )
}

///|
test "golden frame: hiding, fading out and moving the camera" {
  let (s, hero, panel) = level()
  s.node(panel).set_visible(false)
  s.node(hero).set_opacity(0.0) // children fade with it
  let cam = @render.Camera2D(@math.Size(320, 160), center=v(160, 100))
  inspect(
    s.render(cam).to_ascii(cols=32, rows=16),
    content=(
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|................................
      #|################################
      #|################################
    ),
  )
}

///|
test "opacity cascades, tint does not" {
  let s = @scene.Scene::new()
  let parent = s.spawn(
    visual=Solid,
    size=@math.Size(1, 1),
    color=@math.Color(1, 0, 0),
  )
  s.node(parent).set_opacity(0.5)
  let _ = s.spawn(parent~, visual=Solid, size=@math.Size(1, 1))
  let plan = s.render(@render.Camera2D(@math.Size(10, 10)))
  // Premultiplied RGBA8 as 0xAABBGGRR: red at half alpha, then white at half alpha.
  debug_inspect(
    [
      plan.vertices[0].color.to_string(radix=16),
      plan.vertices[4].color.to_string(radix=16),
    ],
    content=(
      #|["80000080", "80808080"]
    ),
  )
}

///|
test "sprite frames map to texture coordinates, with flips" {
  let s = @scene.Scene::new()
  let atlas = @scene.Image(
    @arena.Handle::from_raw(0),
    @math.Size(256, 128),
    frame=@math.Rect(64, 32, 32, 16),
  )
  let a = s.spawn(visual=Sprite(atlas), anchor=@math.zero)
  let _ = s.spawn(visual=Sprite({ ..atlas, flip_x: true, }), anchor=@math.zero)
  debug_inspect(
    s.node(a).size(),
    content=(
      #|{ width: 32, height: 16 }
    ),
  )
  let cmds = s.draw_commands()
  let uvs = cmds.map(c => {
    match c {
      Quad(_, q) => q.iter().map(vx => (vx.u, vx.v)).collect()
      _ => []
    }
  })
  // corners: bottom-left, bottom-right, top-right, top-left; v = 0 is the image top
  debug_inspect(
    uvs,
    content=(
      #|[
      #|  [(0.25, 0.375), (0.375, 0.375), (0.375, 0.25), (0.25, 0.25)],
      #|  [(0.375, 0.375), (0.25, 0.375), (0.25, 0.25), (0.375, 0.25)],
      #|]
    ),
  )
}

///|
test "same-texture sprites batch across nodes" {
  let s = @scene.Scene::new()
  for i in 0..<50 {
    let _ = s.spawn(visual=sprite(7, 8, 8), pos=v(i.to_double() * 4.0, 0))
  }
  let _ = s.spawn(visual=Solid, size=@math.Size(4, 4))
  let _ = s.spawn(visual=sprite(7, 8, 8))
  inspect(
    s.render(@render.Camera2D(@math.Size(200, 100))).summary(),
    content=(
      #|verts=208 indices=312
      #|draw tex=#7 Normal Linear tris=100
      #|draw solid Normal Linear tris=2
      #|draw tex=#7 Normal Linear tris=2
    ),
  )
}

///|
test "fully clipped subtrees produce no draws" {
  let s = @scene.Scene::new()
  let outer = s.spawn(size=@math.Size(10, 10))
  s.node(outer).set_clip(true)
  let inner = s.spawn(parent=outer, pos=v(50, 50), size=@math.Size(10, 10))
  s.node(inner).set_clip(true)
  let _ = s.spawn(parent=inner, visual=Solid, size=@math.Size(10, 10))
  inspect(
    s.render(@render.Camera2D(@math.Size(100, 100))).summary(),
    content=(
      #|verts=0 indices=0
    ),
  )
}

///|
struct Cross {
  thickness : Double
}

///|
impl @scene.Draw for Cross with fn draw(self, ctx) {
  let w = ctx.size.width
  let h = ctx.size.height
  let t = self.thickness
  ctx.fill_rect(@math.Rect(0, (h - t) / 2.0, w, t))
  ctx.fill_rect(@math.Rect((w - t) / 2.0, 0, t, h))
}

///|
test "custom visuals" {
  let s = @scene.Scene::new()
  let _ = s.spawn(
    visual=Custom(Cross::{ thickness: 20, }),
    size=@math.Size(100, 100),
  )
  inspect(
    s.render(@render.Camera2D(@math.Size(100, 100))).to_ascii(cols=10, rows=5),
    content=(
      #|....##....
      #|....##....
      #|##########
      #|....##....
      #|....##....
    ),
  )
}

///|
struct CaptureVisible {
  world : Ref[@math.Rect?]
  local_ : Ref[@math.Rect?]
}

///|
impl @scene.Draw for CaptureVisible with fn draw(self, ctx) {
  self.world.val = ctx.visible()
  self.local_.val = ctx.visible_local()
}

///|
test "DrawContext::visible exposes camera and clip bounds" {
  let s = @scene.Scene::new()
  let cap : CaptureVisible = { world: Ref(None), local_: Ref(None), }
  let parent = s.spawn(pos=v(10, 20), size=@math.Size(50, 40))
  let _ = s.spawn(parent~, visual=Custom(cap), pos=v(5, 5))
  // Without visible rect: None.
  let _ = s.draw_commands()
  debug_inspect(
    (cap.world.val, cap.local_.val),
    content=(
      #|(None, None)
    ),
  )
  // Camera visible rect (0, 0, 100, 80) maps into node-local (-15, -25, 100, 80).
  let cam = @render.Camera2D(@math.Size(100, 80))
  let _ = s.render(cam)
  debug_inspect(
    (cap.world.val, cap.local_.val),
    content=(
      #|(
      #|  Some({ origin: { x: 0, y: 0 }, size: { width: 100, height: 80 } }),
      #|  Some({ origin: { x: -15, y: -25 }, size: { width: 100, height: 80 } }),
      #|)
    ),
  )
  // Enclosing clip intersects with the camera visible rect.
  s.node(parent).set_clip(true)
  let _ = s.render(cam)
  debug_inspect(
    (cap.world.val, cap.local_.val),
    content=(
      #|(
      #|  Some({ origin: { x: 10, y: 20 }, size: { width: 50, height: 40 } }),
      #|  Some({ origin: { x: -5, y: -5 }, size: { width: 50, height: 40 } }),
      #|)
    ),
  )
}
