///|
test "vec2 arithmetic" {
  let a = @math.Vec2(3, 4)
  let b = @math.Vec2(1, -2)
  debug_inspect(
    a + b,
    content=(
      #|{ x: 4, y: 2 }
    ),
  )
  debug_inspect(
    a - b,
    content=(
      #|{ x: 2, y: 6 }
    ),
  )
  debug_inspect(
    -a,
    content=(
      #|{ x: -3, y: -4 }
    ),
  )
  debug_inspect(
    a * b,
    content=(
      #|{ x: 3, y: -8 }
    ),
  )
  debug_inspect(
    a.scale(2),
    content=(
      #|{ x: 6, y: 8 }
    ),
  )
  inspect(
    a.length(),
    content=(
      #|5
    ),
  )
  inspect(
    a.dot(b),
    content=(
      #|-5
    ),
  )
  inspect(
    a.cross(b),
    content=(
      #|-10
    ),
  )
  debug_inspect(
    a.normalize(),
    content=(
      #|{ x: 0.6000000000000001, y: 0.8 }
    ),
  )
  debug_inspect(
    @math.zero.normalize(),
    content=(
      #|{ x: 0, y: 0 }
    ),
  )
  debug_inspect(
    a.lerp(b, 1.5),
    content=(
      #|{ x: 0, y: -5 }
    ),
  ) // overshoot is preserved
}

///|
test "vec2 rotate" {
  let r = @math.Vec2(1, 0).rotate(@libm.PI / 2.0)
  assert_true(r.approx_eq(@math.Vec2(0, 1)))
  inspect(
    @math.Vec2(0, 1).angle() == @libm.PI / 2.0,
    content=(
      #|true
    ),
  )
}

///|
test "rect" {
  let r = @math.Rect(0, 0, 10, 20)
  inspect(
    r.contains(@math.Vec2(0, 0)),
    content=(
      #|true
    ),
  )
  inspect(
    r.contains(@math.Vec2(10, 5)),
    content=(
      #|false
    ),
  ) // max edge is exclusive
  debug_inspect(
    r.center(),
    content=(
      #|{ x: 5, y: 10 }
    ),
  )
  let s = @math.Rect(5, 15, 10, 10)
  debug_inspect(
    r.intersection(s),
    content=(
      #|Some({ origin: { x: 5, y: 15 }, size: { width: 5, height: 5 } })
    ),
  )
  debug_inspect(
    r.intersection(@math.Rect(10, 0, 5, 5)),
    content=(
      #|None
    ),
  ) // touching ≠ overlapping
  debug_inspect(
    r.union(s),
    content=(
      #|{ origin: { x: 0, y: 0 }, size: { width: 15, height: 25 } }
    ),
  )
}

///|
test "color" {
  let c = @math.Color::rgb8(255, 0, 0, a=128)
  inspect(
    c.to_rgba8().to_string(radix=16),
    content=(
      #|800000ff
    ),
  )
  inspect(
    c.to_rgba8(premultiply=true).to_string(radix=16),
    content=(
      #|80000080
    ),
  )
  debug_inspect(
    @math.black.lerp(@math.white, 0.25),
    content=(
      #|{ r: 0.25, g: 0.25, b: 0.25, a: 1 }
    ),
  )
  debug_inspect(
    @math.white * @math.Color(1, 0.5, 0, a=0.5),
    content=(
      #|{ r: 1, g: 0.5, b: 0, a: 0.5 }
    ),
  )
}

///|
test "affine compose / inverse" {
  let m = @math.Affine::translation(@math.Vec2(10, 0)) *
    @math.Affine::rotation(@libm.PI / 2.0) *
    @math.Affine::scaling(@math.Vec2(2, 2))
  // scale, then rotate, then translate
  let p = m.apply(@math.Vec2(1, 0))
  assert_true(p.approx_eq(@math.Vec2(10, 2)))
  guard m.inverse() is Some(inv) else { fail("should be invertible") }
  assert_true(inv.apply(p).approx_eq(@math.Vec2(1, 0)))
  assert_true((m * inv).approx_eq(@math.identity))
  debug_inspect(
    @math.Affine::scaling(@math.Vec2(0, 1)).inverse(),
    content=(
      #|None
    ),
  )
}

///|
test "affine apply_rect gives the bounding box" {
  let m = @math.Affine::rotation(@libm.PI / 4.0)
  let r = m.apply_rect(@math.Rect(0, 0, 2, 2))
  let h = 2.0 * 2.0.sqrt()
  assert_true(
    (r.size.width - h).abs() < 1.0e-9 && (r.size.height - h).abs() < 1.0e-9,
  )
}

///|
test "transform2d matches cocos2d-x anchor semantics" {
  // 100x50 sprite, anchor at center, placed at (200, 100):
  // its bottom-left corner lands at (150, 75).
  let t = @math.Transform2D(pos=@math.Vec2(200, 100), size=@math.Size(100, 50))
  debug_inspect(
    t.to_affine().apply(@math.zero),
    content=(
      #|{ x: 150, y: 75 }
    ),
  )
  // anchor (0,0): local origin sits exactly at pos
  let t0 = { ..t, anchor: @math.zero, }
  debug_inspect(
    t0.to_affine().apply(@math.zero),
    content=(
      #|{ x: 200, y: 100 }
    ),
  )
  // rotating 90° about the anchor keeps the anchor fixed
  let tr = { ..t, rotation: @libm.PI / 2.0, }
  assert_true(
    tr.to_affine().apply(@math.Vec2(50, 25)).approx_eq(@math.Vec2(200, 100)),
  )
}
