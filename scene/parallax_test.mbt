///|
test "parallax shifts children by their ratios in to_world, render and hit-test" {
  let s = @scene.Scene::new()
  let bg = @scene.Parallax::new(s, name="bg")
  let sky = s.spawn(visual=sprite(0, 20, 20), anchor=@math.zero, name="sky")
  let hills = s.spawn(visual=sprite(1, 20, 20), anchor=@math.zero, name="hills")
  let fg = s.spawn(visual=sprite(2, 20, 20), anchor=@math.zero, name="fg")
  bg.add(sky, ratio=v(0.0, 0.0), offset=v(0, 40), z=0)
  bg.add(hills, ratio=v(0.5, 0.0), offset=v(0, 20), z=1)
  bg.add(fg, ratio=v(1.0, 1.0), offset=v(0, 0), z=2)
  // Scroll right by +80 horizontally and +20 vertically.
  bg.set_pos(v(80, 20))
  debug_inspect(
    (
      s.to_world(sky, v(0, 0)),
      s.to_world(hills, v(0, 0)),
      s.to_world(fg, v(0, 0)),
    ),
    content="({ x: 0, y: 40 }, { x: 40, y: 20 }, { x: 80, y: 20 })",
  )
  // Hit-testing matches the parallax-shifted world positions.
  debug_inspect(
    (
      names(s, s.nodes_at(v(10, 50))),
      names(s, s.nodes_at(v(50, 30))),
      names(s, s.nodes_at(v(90, 30))),
    ),
    content=(
      #|(["sky"], ["hills"], ["fg"])
    ),
  )
  // ASCII golden frame verifies render matches.
  let cam = @render.Camera2D(@math.Size(100, 60))
  inspect(
    s.render(cam).to_ascii(cols=10, rows=3),
    content=(
      #|AA........
      #|....BB..CC
      #|..........
    ),
  )
}

///|
test "parallax works with MoveBy action and child local pos" {
  let s = @scene.Scene::new()
  let bg = @scene.Parallax::new(s)
  let cloud = s.spawn(pos=v(10, 5))
  bg.add(cloud, ratio=v(0.25, 0.5), offset=v(100, 20))
  let acts : @scene.Actions[Unit] = @scene.Actions::new()
  let _ = acts.run(s, bg.node, @action.MoveBy(v(200, 40), dur=1.0))
  let _ = acts.step(s, 1.0)
  // World pos = (200 * 0.25 + 100 + 10, 40 * 0.5 + 20 + 5) = (160, 45).
  debug_inspect(s.to_world(cloud, v(0, 0)), content="{ x: 160, y: 45 }")
}

///|
test "parallax compensates in world space under scaled and rotated parent" {
  let s = @scene.Scene::new()
  let bg = @scene.Parallax::new(s, pos=v(100, 0))
  s.node(bg.node).set_scale(v(2, 2))
  let sky = s.spawn()
  bg.add(sky, ratio=v(0.0, 0.0), offset=v(0, 0))
  // Ratio (0, 0) stays fixed at world origin even with 2x scale on parent.
  assert_true(s.to_world(sky, v(0, 0)).approx_eq(v(0, 0)))
  // Rotated 90° parent moved to (100, 0): ratio (0.3, 0) moves along world X to (30, 0).
  s.node(bg.node)..set_scale(v(1, 1))..set_rotation(@libm.PI / 2.0) |> ignore
  let hills = s.spawn()
  bg.add(hills, ratio=v(0.3, 0.0), offset=v(0, 0))
  assert_true(s.to_world(hills, v(0, 0)).approx_eq(v(30, 0)))
}
