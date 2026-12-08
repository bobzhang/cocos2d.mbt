///|
type A = @action.Action[String]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
test "operators build flat trees" {
  let a : A = @action.MoveBy(v(1, 0), dur=1.0)
  let b : A = @action.Wait(0.5)
  let c : A = @action.Emit("c")
  debug_inspect(
    a + b + c,
    content=(
      #|Seq([MoveBy({ x: 1, y: 0 }, dur=1), Wait(0.5), Emit("c")])
    ),
  )
  debug_inspect(
    a | b | c,
    content=(
      #|Par([MoveBy({ x: 1, y: 0 }, dur=1), Wait(0.5), Emit("c")])
    ),
  )
  debug_inspect(
    (a + b) | c,
    content=(
      #|Par([Seq([MoveBy({ x: 1, y: 0 }, dur=1), Wait(0.5)]), Emit("c")])
    ),
  )
}

///|
test "duration" {
  let a : A = @action.MoveBy(v(1, 0), dur=1.0)
  debug_inspect(
    (a + @action.Wait(0.5)).duration(),
    content=(
      #|Finite(1.5)
    ),
  )
  debug_inspect(
    (a | @action.Wait(2.5)).duration(),
    content=(
      #|Finite(2.5)
    ),
  )
  debug_inspect(
    a.times(4).speed(2.0).duration(),
    content=(
      #|Finite(2)
    ),
  )
  debug_inspect(
    a.times(0).duration(),
    content=(
      #|Finite(0)
    ),
  )
  debug_inspect(
    (a + a.forever()).duration(),
    content=(
      #|Infinite
    ),
  )
  debug_inspect(
    a.speed(0.0).duration(),
    content=(
      #|Infinite
    ),
  )
  debug_inspect(
    (@action.Wait(-1.0) : A).duration(),
    content=(
      #|Finite(0)
    ),
  )
}

///|
test "reversed: sequences run backwards, parallels end-align" {
  let a : A = @action.MoveBy(v(10, 0), dur=1.0).ease(In(Cubic)) +
    (@action.RotateBy(1.0, dur=2.0) | @action.ScaleBy(v(2, 4), dur=0.5)) +
    @action.Emit("x")
  debug_inspect(
    a.reversed(),
    content=(
      #|Seq(
      #|  [
      #|    Emit("x"),
      #|    Par(
      #|      [
      #|        RotateBy(-1, dur=2),
      #|        Seq([Wait(1.5), ScaleBy({ x: 0.5, y: 0.25 }, dur=0.5)]),
      #|      ],
      #|    ),
      #|    Eased(Out(Cubic), MoveBy({ x: -10, y: 0 }, dur=1)),
      #|  ],
      #|)
    ),
  )
}

///|
test "reversed: absolute actions are rejected" {
  let a : A = @action.MoveBy(v(10, 0), dur=1.0) + @action.FadeTo(0.0, dur=1.0)
  try a.reversed() catch {
    err =>
      debug_inspect(
        err,
        content=(
          #|NotReversible("FadeTo")
        ),
      )
  } noraise {
    _ => fail("expected NotReversible")
  }
}

///|
test "a reversed action undoes the original" {
  let a : A = @action.MoveBy(v(10, 5), dur=1.0).ease(Out(Back(overshoot=1.7))) +
    (@action.RotateBy(1.0, dur=2.0) | @action.ScaleBy(v(2, 4), dur=0.5)) +
    @action.MoveBy(v(-3, 0), dur=0.3)
  let p = @action.Props()
  let _ = (a + a.reversed()).run(p).step(100.0)
  assert_true(p.pos.approx_eq(@math.zero))
  assert_true(p.scale.approx_eq(@math.one))
  assert_true(p.rotation.abs() < 1.0e-9)
}
