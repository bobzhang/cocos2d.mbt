///|
test "nodes_at: front to back, respecting z, visibility, clips and rotation" {
  let (s, hero, panel) = level()
  // The shield (z = -1, behind the hero) and the hero overlap here.
  debug_inspect(
    names(s, s.nodes_at(v(85, 80))),
    content=(
      #|["hero", "shield"]
    ),
  )
  // Ground only.
  debug_inspect(
    names(s, s.nodes_at(v(10, 10))),
    content=(
      #|["ground"]
    ),
  )
  // The banner sticks out of the clipping panel: outside, it isn't hit.
  debug_inspect(
    names(s, s.nodes_at(v(205, 70))),
    content=(
      #|["banner", "panel"]
    ),
  )
  debug_inspect(
    names(s, s.nodes_at(v(285, 70))),
    content=(
      #|[]
    ),
  )
  s.node(hero).set_visible(false) // hides its child too
  debug_inspect(
    names(s, s.nodes_at(v(85, 80))),
    content=(
      #|[]
    ),
  )
  // Rotated nodes are hit in their own frame.
  s.node(panel)..set_clip(false)..set_rotation(@libm.PI / 4.0) |> ignore
  debug_inspect(
    names(s, s.nodes_at(v(200, 120))),
    content=(
      #|["banner", "panel"]
    ),
  )
}
