///|
fn w(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
/// Run `a` on fresh props in steps of `dt` until done (or `limit` seconds).
fn play(
  a : @action.Action[String],
  dt : Double,
  limit~ : Double = 100.0,
) -> (@action.Props, Array[String]) {
  let p = @action.Props()
  let r = a.run(p)
  let events = []
  for elapsed = 0.0; !r.is_done() && elapsed < limit; elapsed = elapsed + dt {
    events.append(r.step(dt))
  }
  (p, events)
}

///|
fn same(a : @action.Props, b : @action.Props) -> Bool {
  a.pos.approx_eq(b.pos, eps=1.0e-6) &&
  a.scale.approx_eq(b.scale, eps=1.0e-6) &&
  (a.rotation - b.rotation).abs() < 1.0e-6 &&
  (a.opacity - b.opacity).abs() < 1.0e-6 &&
  a.visible == b.visible &&
  a.removed == b.removed &&
  a.frame == b.frame
}

///|
test "move, then emit" {
  let a : @action.Action[String] = @action.MoveBy(w(100, 0), dur=1.0) +
    @action.Emit("done")
  let p = @action.Props()
  let r = a.run(p)
  debug_inspect(
    r.step(0.5),
    content=(
      #|[]
    ),
  )
  debug_inspect(
    p.pos,
    content=(
      #|{ x: 50, y: 0 }
    ),
  )
  debug_inspect(
    r.step(0.5),
    content=(
      #|["done"]
    ),
  )
  debug_inspect(
    (p.pos, r.is_done()),
    content=(
      #|({ x: 100, y: 0 }, true)
    ),
  )
  debug_inspect(
    r.step(1.0),
    content=(
      #|[]
    ),
  ) // finished runners do nothing
}

///|
test "step(0) fires leading instants" {
  let a : @action.Action[String] = @action.Emit("start") +
    @action.Place(w(5, 5)) +
    @action.Wait(1.0)
  let p = @action.Props()
  let r = a.run(p)
  debug_inspect(
    (r.step(0.0), p.pos),
    content=(
      #|(["start"], { x: 5, y: 5 })
    ),
  )
}

///|
test "one big step equals many small steps" {
  let actions : Array[@action.Action[String]] = [
    @action.MoveBy(w(100, 50), dur=1.0) +
    @action.Emit("a") +
    @action.RotateBy(2.0, dur=0.3),
    (@action.MoveTo(w(10, 10), dur=0.7) | @action.FadeTo(0.25, dur=1.3)) +
    @action.Emit("b"),
    (@action.MoveBy(w(1, 0), dur=0.1) + @action.Emit("tick")).times(7),
    @action.ScaleBy(w(2, 2), dur=0.4).ease(InOut(Sine)) +
    @action.SetVisible(false) +
    RemoveSelf,
    (@action.Emit("s") + @action.MoveBy(w(0, 10), dur=0.5) + @action.Emit("e")).ease(
      Out(Back(overshoot=1.7)),
    ),
    @action.MoveBy(w(30, 0), dur=0.6).ease(Out(Elastic(period=0.3))) +
    @action.Emit("z"),
    (@action.RotateTo(3.0, dur=0.2) + @action.Wait(0.1)).speed(0.5).times(2),
  ]
  for a in actions {
    let (big, e1) = play(a, 1000.0)
    let (small, e2) = play(a, 1.0 / 60.0)
    let (odd, e3) = play(a, 0.0371)
    assert_true(same(big, small), msg="\{Repr(a)}")
    assert_true(same(big, odd), msg="\{Repr(a)}")
    assert_eq(e1, e2)
    assert_eq(e1, e3)
  }
}

///|
test "a big dt runs every skipped repeat iteration" {
  let a : @action.Action[String] = (@action.MoveBy(w(1, 0), dur=0.1) +
  @action.Emit("tick")).times(5)
  let (p, events) = play(a, 10.0)
  debug_inspect(
    (p.pos, events),
    content=(
      #|({ x: 5, y: 0 }, ["tick", "tick", "tick", "tick", "tick"])
    ),
  )
}

///|
test "trailing emit survives floating-point drift" {
  let a : @action.Action[String] = @action.Wait(0.1) +
    @action.Wait(0.2) +
    @action.Emit("done")
  let r = a.run(@action.Props())
  debug_inspect(
    r.step(0.3),
    content=(
      #|["done"]
    ),
  ) // 0.1 + 0.2 != 0.3 in binary floating point
}

///|
test "forever" {
  let a : @action.Action[String] = (@action.Wait(0.25) + @action.Emit("beat")).forever()
  let r = a.run(@action.Props())
  debug_inspect(
    r.step(1.0),
    content=(
      #|["beat", "beat", "beat", "beat"]
    ),
  ) // four beats in one step
  debug_inspect(
    r.is_done(),
    content=(
      #|false
    ),
  )
  // A zero-length body runs once per step instead of hanging.
  let z : @action.Action[String] = @action.Emit("frame").forever()
  let r = z.run(@action.Props())
  debug_inspect(
    (r.step(1.0), r.step(1.0)),
    content=(
      #|(["frame"], ["frame"])
    ),
  )
}

///|
test "concurrent relative actions add up; MoveTo stacks too" {
  let p = @action.Props()
  let r1 = (@action.MoveBy(w(100, 0), dur=1.0) : @action.Action[Unit]).run(p)
  let r2 = (@action.MoveBy(w(0, 50), dur=1.0) : @action.Action[Unit]).run(p)
  let r3 = (@action.MoveTo(w(10, 10), dur=1.0) : @action.Action[Unit]).run(p)
  for _ in 0..<4 {
    let _ = r1.step(0.25)
    let _ = r2.step(0.25)
    let _ = r3.step(0.25)
  }
  debug_inspect(
    p.pos,
    content=(
      #|{ x: 85, y: 47.5 }
    ),
  )
}

///|
test "one recipe, many targets" {
  let hop : @action.Action[String] = @action.MoveBy(w(0, 10), dur=0.5) +
    @action.MoveBy(w(0, -10), dur=0.5)
  let a = @action.Props(pos=w(0, 0))
  let b = @action.Props(pos=w(100, 0))
  let ra = hop.run(a)
  let rb = hop.run(b)
  let _ = ra.step(0.5)
  let _ = rb.step(0.25)
  debug_inspect(
    (a.pos, b.pos),
    content=(
      #|({ x: 0, y: 10 }, { x: 100, y: 5 })
    ),
  )
}

///|
test "easing a tween overshoots" {
  let a : @action.Action[String] = @action.MoveBy(w(100, 0), dur=1.0).ease(
    Out(Back(overshoot=1.70158)),
  )
  let (mid, _) = a.sample(@action.Props(), 0.6)
  inspect(
    mid.pos.x > 100.0,
    content=(
      #|true
    ),
  )
  let (end, _) = a.sample(@action.Props(), 1.0)
  debug_inspect(
    end.pos,
    content=(
      #|{ x: 100, y: 0 }
    ),
  )
}

///|
test "easing a sequence of tweens overshoots at the ends" {
  let a : @action.Action[String] = (@action.MoveBy(w(50, 0), dur=0.5) +
  @action.MoveBy(w(0, 50), dur=0.5)).ease(Out(Back(overshoot=1.70158)))
  let (mid, _) = a.sample(@action.Props(), 0.7)
  inspect(
    mid.pos.y > 50.0,
    content=(
      #|true
    ),
  ) // overshoot goes to the last child
  let b : @action.Action[String] = (@action.MoveBy(w(50, 0), dur=0.5) +
  @action.MoveBy(w(0, 50), dur=0.5)).ease(In(Back(overshoot=1.70158)))
  let (mid, _) = b.sample(@action.Props(), 0.2)
  inspect(
    mid.pos.x < 0.0,
    content=(
      #|true
    ),
  ) // undershoot goes to the first child
}

///|
test "elastic easing rewinds a sequence cleanly" {
  let a : @action.Action[String] = (@action.MoveBy(w(50, 0), dur=0.5) +
  @action.MoveBy(w(0, 50), dur=0.5)).ease(InOut(Elastic(period=0.45)))
  let (p, _) = play(a, 1.0 / 120.0)
  assert_true(p.pos.approx_eq(w(50, 50), eps=1.0e-6))
}

///|
test "easing a sequence with events fires each event once" {
  let a : @action.Action[String] = (@action.Emit("start") +
  @action.MoveBy(w(100, 0), dur=1.0) +
  @action.Emit("mid") +
  @action.MoveBy(w(0, 100), dur=1.0) +
  @action.Emit("end")).ease(InOut(Elastic(period=0.3)))
  let (p, events) = play(a, 1.0 / 60.0)
  assert_true(p.pos.approx_eq(w(100, 100), eps=1.0e-6))
  debug_inspect(
    events,
    content=(
      #|["start", "mid", "end"]
    ),
  )
}

///|
test "rotate_to takes the shortest arc" {
  let pi = @libm.PI
  let start = @action.Props(rotation=0.9 * pi)
  let a : @action.Action[String] = @action.RotateTo(-0.9 * pi, dur=1.0)
  let (half, _) = a.sample(start, 0.5)
  assert_true((half.rotation - pi).abs() < 1.0e-9) // through pi, not through 0
}

///|
test "scale_by is multiplicative and reversible" {
  let start = @action.Props(scale=w(2, 2))
  let a : @action.Action[String] = @action.ScaleBy(w(0.5, 3), dur=1.0)
  let (end, _) = a.sample(start, 1.0)
  debug_inspect(
    end.scale,
    content=(
      #|{ x: 1, y: 6 }
    ),
  )
  let (back, _) = (a + a.reversed()).sample(start, 2.0)
  debug_inspect(
    back.scale,
    content=(
      #|{ x: 2, y: 2 }
    ),
  )
}

///|
test "opacity is clamped under overshoot" {
  let a : @action.Action[String] = @action.FadeTo(1.0, dur=1.0).ease(
    Out(Back(overshoot=3.0)),
  )
  let (mid, _) = a.sample(@action.Props(opacity=0.0), 0.6)
  inspect(
    mid.opacity,
    content=(
      #|1
    ),
  )
}

///|
test "speed" {
  let a : @action.Action[String] = (@action.MoveBy(w(10, 0), dur=1.0) +
  @action.Emit("x")).speed(4.0)
  debug_inspect(
    a.duration(),
    content=(
      #|Finite(0.25)
    ),
  )
  let r = a.run(@action.Props())
  debug_inspect(
    (r.step(0.2), r.is_done(), r.step(0.05), r.is_done()),
    content=(
      #|([], false, ["x"], true)
    ),
  )
  let frozen : @action.Action[String] = @action.MoveBy(w(10, 0), dur=1.0).speed(
    0.0,
  )
  let r = frozen.run(@action.Props())
  let _ = r.step(100.0)
  inspect(
    r.is_done(),
    content=(
      #|false
    ),
  )
}

///|
test "par finishes with its longest child" {
  let a : @action.Action[String] = (
      (@action.MoveBy(w(10, 0), dur=0.2) + @action.Emit("short")) |
      (@action.MoveBy(w(0, 10), dur=1.0) + @action.Emit("long"))
    ) +
    @action.Emit("after")
  let r = a.run(@action.Props())
  debug_inspect(
    r.step(0.5),
    content=(
      #|["short"]
    ),
  )
  debug_inspect(
    r.step(0.5),
    content=(
      #|["long", "after"]
    ),
  )
}
