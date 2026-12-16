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

///|
test "nodes_at respects normal, inverted, nested stencil masks and clip+mask" {
  let s = @scene.Scene::new()
  // Normal mask: 80×80 square centered at (80, 80) rotated 45° (diamond).
  let clipper = s.spawn(
    pos=v(80, 80),
    size=@math.Size(120, 120),
    anchor=v(0.5, 0.5),
    name="clipper",
  )
  s.node(clipper).set_clip(true)
  let diamond = s.spawn(
    parent=clipper,
    visual=Solid,
    pos=v(60, 60),
    size=@math.Size(80, 80),
    anchor=v(0.5, 0.5),
    name="diamond",
  )
  s.node(diamond).set_rotation(@libm.PI / 4.0)
  s.node(clipper).set_mask(Some(@scene.Mask(diamond)))
  let _ = s.spawn(
    parent=clipper,
    visual=sprite(0, 160, 160),
    pos=v(60, 60),
    name="btn",
  )
  // Center (80, 80) is inside both clip and diamond -> hits btn and clipper.
  debug_inspect(
    names(s, s.nodes_at(v(80, 80))),
    content=(
      #|["btn", "clipper"]
    ),
  )
  // Corner (30, 30) is inside clipper's 120×120 clip rect [20..140] but OUTSIDE the rotated diamond!
  debug_inspect(names(s, s.nodes_at(v(30, 30))), content="[]")
  // Inverted mask: center (80, 80) is punched out (NOT hit), corner (30, 30) IS hit.
  s.node(clipper).set_mask(Some(@scene.Mask(diamond, inverted=true)))
  debug_inspect(names(s, s.nodes_at(v(80, 80))), content="[]")
  debug_inspect(
    names(s, s.nodes_at(v(30, 30))),
    content=(
      #|["btn", "clipper"]
    ),
  )
  // Outside the scissor clip (10, 10) is excluded even with inverted mask.
  debug_inspect(names(s, s.nodes_at(v(10, 10))), content="[]")
}

///|
test "reparenting stencil clears old mask; set_mask(None) hides old stencil" {
  let s = @scene.Scene::new()
  let clipper = s.spawn(name="clipper")
  let stencil = s.spawn(
    parent=clipper,
    visual=Solid,
    size=@math.Size(40, 40),
    name="stencil",
  )
  s.node(clipper).set_mask(Some(@scene.Mask(stencil)))
  // Reparenting stencil away invalidates clipper's mask so it won't double-act.
  let other = s.spawn(name="other")
  assert_true(s.reparent(stencil, other))
  debug_inspect(s.node(clipper).mask(), content="None")
  debug_inspect(
    names(s, s.draw_order()),
    content=(
      #|["", "clipper", "other", "stencil"]
    ),
  )
  // Re-attach as mask, then clear mask: old stencil is hidden so it doesn't leak.
  s.node(clipper).set_mask(Some(@scene.Mask(stencil)))
  s.node(clipper).set_mask(None)
  debug_inspect(
    (s.node(clipper).mask(), s.node(stencil).visible()),
    content="(None, false)",
  )
  debug_inspect(
    names(s, s.draw_order()),
    content=(
      #|["", "clipper", "other"]
    ),
  )
  // Toggling mask back on restores stencil visibility (None -> Some(stencil)).
  let _ = s.spawn(
    parent=clipper,
    visual=sprite(0, 80, 40),
    anchor=@math.zero,
    name="content",
  )
  let cam = @render.Camera2D(@math.Size(80, 40))
  s.node(clipper).set_mask(Some(@scene.Mask(stencil)))
  debug_inspect(s.node(stencil).visible(), content="true")
  inspect(
    s.render(cam).to_ascii(cols=8, rows=2),
    content=(
      #|AAAA....
      #|AAAA....
    ),
  )
  // Swapping stencils A -> B -> A hides displaced stencil and restores A when swapped back.
  let stencil_b = s.spawn(
    parent=clipper,
    visual=Solid,
    pos=v(40, 0),
    size=@math.Size(40, 40),
    name="stencil_b",
  )
  s.node(clipper).set_mask(Some(@scene.Mask(stencil_b)))
  debug_inspect(
    (s.node(stencil).visible(), s.node(stencil_b).visible()),
    content="(false, true)",
  )
  inspect(
    s.render(cam).to_ascii(cols=8, rows=2),
    content=(
      #|....AAAA
      #|....AAAA
    ),
  )
  s.node(clipper).set_mask(Some(@scene.Mask(stencil)))
  debug_inspect(
    (s.node(stencil).visible(), s.node(stencil_b).visible()),
    content="(true, false)",
  )
  inspect(
    s.render(cam).to_ascii(cols=8, rows=2),
    content=(
      #|AAAA....
      #|AAAA....
    ),
  )
}

///|
test "nodes_at tests exact geometry of Custom stencil with non-zero size" {
  let s = @scene.Scene::new()
  let clipper = s.spawn(name="clipper")
  // Cross visual (from scene_test.mbt): 100×100 with thickness 20 (corners are empty).
  let cross = s.spawn(
    parent=clipper,
    visual=Custom(Cross::{ thickness: 20, }),
    size=@math.Size(100, 100),
  )
  s.node(clipper).set_mask(Some(@scene.Mask(cross)))
  let _ = s.spawn(
    parent=clipper,
    visual=Solid,
    size=@math.Size(100, 100),
    name="target",
  )
  // Center (50, 50) is inside the cross -> hit.
  debug_inspect(
    names(s, s.nodes_at(v(50, 50))),
    content=(
      #|["target"]
    ),
  )
  // Corner (10, 10) is inside cross's 100×100 size box, but outside its drawn bars -> not hit.
  debug_inspect(names(s, s.nodes_at(v(10, 10))), content="[]")
}

///|
test "nested stencil-only child inside a stencil subtree does not leak into outer mask" {
  let s = @scene.Scene::new()
  let outer = s.spawn(name="outer")
  // Outer stencil occupies left half [0..80] × [0..80].
  let outer_stencil = s.spawn(
    parent=outer,
    visual=Solid,
    pos=v(0, 0),
    size=@math.Size(80, 80),
    name="outer_stencil",
  )
  // An inner stencil-only child attached as a mask on outer_stencil occupying
  // the right half [80..160]: it must NOT leak into outer's stencil geometry!
  let inner_stencil = s.spawn(
    parent=outer_stencil,
    visual=Solid,
    pos=v(80, 0),
    size=@math.Size(80, 80),
    name="inner_stencil",
  )
  s.node(outer_stencil).set_mask(Some(@scene.Mask(inner_stencil)))
  s.node(outer).set_mask(Some(@scene.Mask(outer_stencil)))
  let _ = s.spawn(
    parent=outer,
    visual=sprite(0, 160, 80),
    anchor=@math.zero,
    name="content",
  )
  let cam = @render.Camera2D(@math.Size(160, 80))
  // Only left half [0..80] should render and be hit-testable, never right half!
  inspect(
    s.render(cam).to_ascii(cols=8, rows=2),
    content=(
      #|AAAA....
      #|AAAA....
    ),
  )
  debug_inspect(
    (names(s, s.nodes_at(v(40, 40))), names(s, s.nodes_at(v(120, 40)))),
    content=(
      #|(["content"], [])
    ),
  )
}

///|
test "nodes_at mirrors render.max_mask_depth cap" {
  let s = @scene.Scene::new()
  let mut parent = s.root()
  for _ in 0..<@render.max_mask_depth {
    let m = s.spawn(parent~)
    let st = s.spawn(parent=m, visual=Solid, size=@math.Size(100, 100))
    s.node(m).set_mask(Some(@scene.Mask(st)))
    parent = m
  }
  // 33rd mask's stencil is far away [500..600], but since it exceeds max_mask_depth
  // it is ignored by both render::batch and nodes_at.
  let deep = s.spawn(parent~)
  let far_st = s.spawn(
    parent=deep,
    visual=Solid,
    pos=v(500, 500),
    size=@math.Size(10, 10),
  )
  s.node(deep).set_mask(Some(@scene.Mask(far_st)))
  let _ = s.spawn(
    parent=deep,
    visual=sprite(0, 100, 100),
    anchor=@math.zero,
    name="deep_target",
  )
  debug_inspect(
    names(s, s.nodes_at(v(50, 50))),
    content=(
      #|["deep_target"]
    ),
  )
}

///|
test "zero-alpha stencil geometry masks when alpha_threshold == 0, skipped when > 0" {
  let s = @scene.Scene::new()
  let clipper = s.spawn(name="clipper")
  let stencil = s.spawn(
    parent=clipper,
    visual=Solid,
    pos=v(0, 0),
    size=@math.Size(80, 80),
    color=@math.transparent,
  )
  s.node(clipper).set_mask(Some(@scene.Mask(stencil, alpha_threshold=0.0)))
  let _ = s.spawn(
    parent=clipper,
    visual=sprite(0, 160, 80),
    anchor=@math.zero,
    name="content",
  )
  let cam = @render.Camera2D(@math.Size(160, 80))
  inspect(
    s.render(cam).to_ascii(cols=8, rows=2),
    content=(
      #|AAAA....
      #|AAAA....
    ),
  )
  // With alpha_threshold > 0, zero-alpha stencil writes nothing.
  s.node(clipper).set_mask(Some(@scene.Mask(stencil, alpha_threshold=0.1)))
  inspect(
    s.render(cam).to_ascii(cols=8, rows=2),
    content=(
      #|........
      #|........
    ),
  )
}

///|
test "reparenting a stencil to its existing parent preserves the mask" {
  let s = @scene.Scene::new()
  let clipper = s.spawn(name="clipper")
  let stencil = s.spawn(
    parent=clipper,
    visual=Solid,
    pos=v(0, 0),
    size=@math.Size(80, 80),
  )
  s.node(clipper).set_mask(Some(@scene.Mask(stencil)))
  let _ = s.spawn(parent=clipper, visual=sprite(0, 160, 80), anchor=@math.zero)
  assert_true(s.reparent(stencil, clipper))
  assert_true(s.node(clipper).mask() is Some(_))
  let cam = @render.Camera2D(@math.Size(160, 80))
  inspect(
    s.render(cam).to_ascii(cols=8, rows=2),
    content=(
      #|AAAA....
      #|AAAA....
    ),
  )
}
