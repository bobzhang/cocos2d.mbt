///|
/// The shape of an easing curve. Each curve is defined once, as its *ease-in*
/// form; the out and in-out variants are derived from it (see `Ease::apply`),
/// so an `In`/`Out` pair can never disagree.
#derive(Debug, Eq, Hash, ToJson)
pub(all) enum Curve {
  Quad
  Cubic
  Quart
  Quint
  Sine
  Expo
  Circ
  /// Overshoots backwards before moving; cocos2d-x uses `1.70158`.
  Back(overshoot~ : Double)
  /// Spring-like oscillation; cocos2d-x's default period is `0.3`.
  Elastic(period~ : Double)
  Bounce
}

///|
/// An easing function mapping normalized time `0..1` to progress. Progress
/// starts at 0 and ends at 1, but may leave `0..1` in between (`Back`,
/// `Elastic`).
#derive(Debug, Eq, Hash, ToJson)
pub(all) enum Ease {
  Linear
  In(Curve)
  Out(Curve)
  InOut(Curve)
  /// CSS-style `cubic-bezier(x1, y1, x2, y2)`.
  Bezier(Double, Double, Double, Double)
}

///|
fn bounce_out(t : Double) -> Double {
  let n = 7.5625
  let d = 2.75
  if t < 1.0 / d {
    n * t * t
  } else if t < 2.0 / d {
    let u = t - 1.5 / d
    n * u * u + 0.75
  } else if t < 2.5 / d {
    let u = t - 2.25 / d
    n * u * u + 0.9375
  } else {
    let u = t - 2.625 / d
    n * u * u + 0.984375
  }
}

///|
/// The ease-in form of the curve, for `t` in `0..1`.
pub fn Curve::ease_in(self : Curve, t : Double) -> Double {
  match self {
    Quad => t * t
    Cubic => t * t * t
    Quart => t * t * t * t
    Quint => t * t * t * t * t
    Sine => 1.0 - @libm.cos(t * @libm.PI / 2.0)
    Expo => if t == 0.0 { 0.0 } else { @libm.pow(2.0, 10.0 * (t - 1.0)) }
    Circ => 1.0 - (1.0 - t * t).clamp(min=0.0, max=1.0).sqrt()
    Back(overshoot=s) => t * t * ((s + 1.0) * t - s)
    Elastic(period~) =>
      if t == 0.0 || t == 1.0 {
        t
      } else {
        let s = period / 4.0
        let u = t - 1.0
        -@libm.pow(2.0, 10.0 * u) * @libm.sin((u - s) * 2.0 * @libm.PI / period)
      }
    Bounce => 1.0 - bounce_out(1.0 - t)
  }
}

///|
/// Evaluate the easing at normalized time `t`; `t` is clamped to `0..1`.
///
/// ```mbt check
/// test {
///   let e = @action.Out(Quad)
///   inspect(e.apply(0.5), content="0.75")
///   inspect(e.invert().apply(0.5), content="0.25")
/// }
/// ```
pub fn Ease::apply(self : Ease, t : Double) -> Double {
  let t = t.clamp(min=0.0, max=1.0)
  match self {
    Linear => t
    In(c) => c.ease_in(t)
    Out(c) => 1.0 - c.ease_in(1.0 - t)
    InOut(c) =>
      if t < 0.5 {
        c.ease_in(2.0 * t) / 2.0
      } else {
        1.0 - c.ease_in(2.0 - 2.0 * t) / 2.0
      }
    Bezier(x1, y1, x2, y2) => cubic_bezier(x1, y1, x2, y2, t)
  }
}

///|
/// The easing to use when the action runs backwards in time: `g(t) = 1 - f(1 - t)`.
/// `In` and `Out` swap, symmetric curves map to themselves. (cocos2d-x gets this
/// wrong for five curve families: `EaseQuadraticActionIn::reverse()` returns
/// another *In*, see `CCActionEase.cpp`.)
pub fn Ease::invert(self : Ease) -> Ease {
  match self {
    Linear => Linear
    In(c) => Out(c)
    Out(c) => In(c)
    InOut(c) => InOut(c)
    Bezier(x1, y1, x2, y2) => Bezier(1.0 - x2, 1.0 - y2, 1.0 - x1, 1.0 - y1)
  }
}

///|
/// Solve `x(s) = t` for the bezier parameter `s`, then return `y(s)`.
fn cubic_bezier(
  x1 : Double,
  y1 : Double,
  x2 : Double,
  y2 : Double,
  t : Double,
) -> Double {
  // Polynomial coefficients for B(s) = ((a*s + b)*s + c)*s with P0 = 0, P3 = 1.
  let cx = 3.0 * x1
  let bx = 3.0 * (x2 - x1) - cx
  let ax = 1.0 - cx - bx
  let cy = 3.0 * y1
  let by = 3.0 * (y2 - y1) - cy
  let ay = 1.0 - cy - by
  let x_at = (s : Double) => ((ax * s + bx) * s + cx) * s
  let dx_at = (s : Double) => (3.0 * ax * s + 2.0 * bx) * s + cx
  // Newton's method, falling back to bisection when the slope is flat.
  let s = for i = 0, s = t; i < 8; i = i + 1 {
    let err = x_at(s) - t
    if err.abs() < 1.0e-9 {
      break s
    }
    let d = dx_at(s)
    if d.abs() < 1.0e-6 {
      break -1.0
    }
    continue i + 1, s - err / d
  } nobreak {
    s
  }
  let s = if s >= 0.0 && s <= 1.0 && (x_at(s) - t).abs() < 1.0e-7 {
    s
  } else {
    for i = 0, lo = 0.0, hi = 1.0; i < 60; {
      let mid = (lo + hi) / 2.0
      if x_at(mid) < t {
        continue i + 1, mid, hi
      } else {
        continue i + 1, lo, mid
      }
    } nobreak {
      (lo + hi) / 2.0
    }
  }
  ((ay * s + by) * s + cy) * s
}
