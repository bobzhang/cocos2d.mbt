///|
let curves : Array[@action.Curve] = [
  Quad,
  Cubic,
  Quart,
  Quint,
  Sine,
  Expo,
  Circ,
  Back(overshoot=1.70158),
  Elastic(period=0.3),
  Bounce,
]

///|
fn approx(a : Double, b : Double) -> Bool {
  (a - b).abs() < 1.0e-9
}

///|
test "every easing starts at 0 and ends at 1" {
  let eases : Array[@action.Ease] = [Linear, Bezier(0.25, 0.1, 0.25, 1.0)]
  for c in curves {
    eases.push(In(c))
    eases.push(Out(c))
    eases.push(InOut(c))
  }
  for e in eases {
    assert_true(approx(e.apply(0.0), 0.0), msg="\{Repr(e)} at 0")
    assert_true(approx(e.apply(1.0), 1.0), msg="\{Repr(e)} at 1")
  }
}

///|
test "invert is time reversal: invert(e)(t) = 1 - e(1 - t)" {
  let eases : Array[@action.Ease] = [Linear, Bezier(0.42, 0.0, 0.58, 1.0)]
  for c in curves {
    eases.push(In(c))
    eases.push(Out(c))
    eases.push(InOut(c))
  }
  for e in eases {
    for i in 0..<=10 {
      let t = i.to_double() / 10.0
      let lhs = e.invert().apply(t)
      let rhs = 1.0 - e.apply(1.0 - t)
      assert_true((lhs - rhs).abs() < 1.0e-6, msg="\{Repr(e)} at \{t}")
    }
    for i in 0..<=10 {
      let t = i.to_double() / 10.0
      assert_true((e.invert().invert().apply(t) - e.apply(t)).abs() < 1.0e-9)
    }
  }
}

///|
test "bezier(0,0,1,1) is linear" {
  let e = @action.Bezier(0.0, 0.0, 1.0, 1.0)
  for i in 0..<=8 {
    let t = i.to_double() / 8.0
    assert_true((e.apply(t) - t).abs() < 1.0e-6)
  }
}

///|
test "easing values" {
  let rows = curves.map(c => {
    let ins = [0.25, 0.5, 0.75].map(t => {
      @libm.round(@action.In(c).apply(t) * 1000.0) / 1000.0
    })
    "\{Repr(c)}: \{Repr(ins)}"
  })
  inspect(
    rows.join("\n"),
    content=(
      #|Quad: [0.063, 0.25, 0.563]
      #|Cubic: [0.016, 0.125, 0.422]
      #|Quart: [0.004, 0.063, 0.316]
      #|Quint: [0.001, 0.031, 0.237]
      #|Sine: [0.076, 0.293, 0.617]
      #|Expo: [0.006, 0.031, 0.177]
      #|Circ: [0.032, 0.134, 0.339]
      #|Back(overshoot=1.70158): [-0.064, -0.088, 0.183]
      #|Elastic(period=0.3): [-0.006, -0.016, 0.088]
      #|Bounce: [0.027, 0.234, 0.527]
    ),
  )
}

///|
test "back and elastic overshoot" {
  inspect(
    @action.Out(Back(overshoot=1.70158)).apply(0.6) > 1.0,
    content=(
      #|true
    ),
  )
  inspect(
    @action.In(Back(overshoot=1.70158)).apply(0.3) < 0.0,
    content=(
      #|true
    ),
  )
  inspect(
    @action.Out(Elastic(period=0.3)).apply(0.15) > 1.0,
    content=(
      #|true
    ),
  )
}
