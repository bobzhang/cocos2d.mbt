///|
test "scene stencil mask clips children, excludes stencil from draw_order and hit tests" {
  let s = @scene.Scene::new()
  let clipper = s.spawn(pos=v(80, 80), name="clipper")
  let stencil = s.spawn(
    visual=Solid,
    size=@math.Size(80, 80),
    anchor=v(0.5, 0.5),
    name="stencil",
  )
  s.node(stencil).set_rotation(@libm.PI / 4.0)
  // Reparented automatically under clipper.
  s.node(clipper).set_mask(Some(@scene.Mask(stencil, alpha_threshold=0.5)))
  debug_inspect(s.parent(stencil) == Some(clipper), content="true")
  let content = s.spawn(
    parent=clipper,
    visual=sprite(0, 160, 160),
    name="avatar",
  )
  // Stencil is not listed in draw_order or hit-testing.
  debug_inspect(
    names(s, s.draw_order()),
    content=(
      #|["", "clipper", "avatar"]
    ),
  )
  debug_inspect(
    names(s, s.nodes_at(v(80, 80))),
    content=(
      #|["avatar"]
    ),
  )
  // Fading the masked parent below alpha_threshold must not erode its stencil.
  s.node(clipper).set_opacity(0.4)
  let plan = s.render(@render.Camera2D(@math.Size(160, 160)))
  inspect(
    plan.to_ascii(cols=16, rows=8),
    content=(
      #|................
      #|.......AA.......
      #|.....AAAAAA.....
      #|...AAAAAAAAAA...
      #|...AAAAAAAAAA...
      #|.....AAAAAA.....
      #|.......AA.......
      #|................
    ),
  )
  // Destroying the clipper destroys both content and stencil.
  s.destroy(clipper)
  debug_inspect(
    (s.is_alive(stencil), s.is_alive(content)),
    content="(false, false)",
  )
}

///|
test "scene nested and inverted stencil masks" {
  let s = @scene.Scene::new()
  let outer = s.spawn(name="outer")
  let hole = s.spawn(
    parent=outer,
    visual=Solid,
    pos=v(40, 40),
    size=@math.Size(80, 80),
    name="hole",
  )
  s.node(outer).set_mask(Some(@scene.Mask(hole, inverted=true)))
  let _ = s.spawn(
    parent=outer,
    visual=sprite(0, 160, 160),
    anchor=@math.zero,
    name="bg",
  )
  let inner = s.spawn(parent=outer, name="inner")
  let top_half = s.spawn(
    parent=inner,
    visual=Solid,
    pos=v(0, 80),
    size=@math.Size(160, 80),
  )
  s.node(inner).set_mask(Some(@scene.Mask(top_half)))
  let _ = s.spawn(
    parent=inner,
    visual=sprite(1, 160, 160),
    anchor=@math.zero,
    name="fg",
  )
  let plan = s.render(@render.Camera2D(@math.Size(160, 160)))
  inspect(
    plan.to_ascii(cols=16, rows=8),
    content=(
      #|BBBBBBBBBBBBBBBB
      #|BBBBBBBBBBBBBBBB
      #|BBBB........BBBB
      #|BBBB........BBBB
      #|AAAA........AAAA
      #|AAAA........AAAA
      #|AAAAAAAAAAAAAAAA
      #|AAAAAAAAAAAAAAAA
    ),
  )
}
