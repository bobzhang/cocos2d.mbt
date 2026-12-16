///|
/// An action is an immutable *recipe*: plain data describing an animation.
/// It holds no playback state, so one value can run on any number of nodes at
/// once (no `clone()`), be compared, printed and reversed structurally.
/// Playback state lives in a `Runner`.
///
/// `E` is the type of game events the action can `Emit` — usually a game's
/// own enum, which keeps timelines inspectable and replayable.
///
/// Durations are in seconds; angles in radians (counter-clockwise).
#derive(Debug, Eq)
pub(all) enum Action[E] {
  // -- instant
  /// Set the position.
  Place(@math.Vec2)
  SetVisible(Bool)
  /// Ask the target to remove itself (deferred by the scene).
  RemoveSelf
  /// Report a game event; `Runner::step` returns it.
  Emit(E)
  // -- interval
  Wait(Double)
  /// Relative move. Concurrent relative actions add up.
  MoveBy(@math.Vec2, dur~ : Double)
  MoveTo(@math.Vec2, dur~ : Double)
  /// Relative rotation.
  RotateBy(Double, dur~ : Double)
  /// Rotate to an absolute angle along the shortest arc.
  RotateTo(Double, dur~ : Double)
  /// Multiply the scale captured at start by a factor.
  ScaleBy(@math.Vec2, dur~ : Double)
  ScaleTo(@math.Vec2, dur~ : Double)
  FadeTo(Double, dur~ : Double)
  TintTo(@math.Color, dur~ : Double)
  /// Step through sprite frame indices evenly over `dur` seconds.
  Animate(Array[Int32], dur~ : Double)
  // -- combinators
  /// One after another. Also `a + b`.
  Seq(Array[Action[E]])
  /// All at once; finishes with the longest. Also `a | b`.
  Par(Array[Action[E]])
  Repeat(Action[E], Int32)
  Forever(Action[E])
  /// Remap the inner action's time through an easing curve.
  Eased(Ease, Action[E])
  /// Play the inner action `factor` times faster.
  Speed(Double, Action[E])
}

///|
/// `a + b` runs `a`, then `b`. Nested sequences are flattened.
pub impl[E] Add for Action[E] with fn add(a, b) {
  match (a, b) {
    (Seq(xs), Seq(ys)) => Seq([..xs, ..ys])
    (Seq(xs), y) => Seq([..xs, y])
    (x, Seq(ys)) => Seq([x, ..ys])
    (x, y) => Seq([x, y])
  }
}

///|
/// `a | b` runs `a` and `b` together. Nested parallels are flattened.
pub impl[E] BitOr for Action[E] with fn lor(a, b) {
  match (a, b) {
    (Par(xs), Par(ys)) => Par([..xs, ..ys])
    (Par(xs), y) => Par([..xs, y])
    (x, Par(ys)) => Par([x, ..ys])
    (x, y) => Par([x, y])
  }
}

///|
/// Build an `Animate` action over `count` consecutive frames starting at
/// `start` (`start, start + 1, ..., start + count - 1`).
pub fn[E] animate(
  count : Int32,
  dur~ : Double,
  start~ : Int32 = 0,
) -> Action[E] {
  let frames = []
  for i in 0..<count {
    frames.push(start + i)
  }
  Animate(frames, dur~)
}

///|
pub fn[E] Action::times(self : Action[E], n : Int32) -> Action[E] {
  Repeat(self, n)
}

///|
pub fn[E] Action::forever(self : Action[E]) -> Action[E] {
  Forever(self)
}

///|
pub fn[E] Action::ease(self : Action[E], e : Ease) -> Action[E] {
  Eased(e, self)
}

///|
pub fn[E] Action::speed(self : Action[E], factor : Double) -> Action[E] {
  Speed(factor, self)
}

///|
/// How long an action runs.
#derive(Debug, Eq, Compare)
pub(all) enum Duration {
  Finite(Double)
  Infinite
}

///|
pub impl Add for Duration with fn add(a, b) {
  match (a, b) {
    (Finite(x), Finite(y)) => Finite(x + y)
    _ => Infinite
  }
}

///|
fn Duration::max(a : Duration, b : Duration) -> Duration {
  match (a, b) {
    (Finite(x), Finite(y)) => Finite(@cmp.maximum(x, y))
    _ => Infinite
  }
}

///|
/// Total running time, computed from the structure.
///
/// ```mbt check
/// test {
///   let a : @action.Action[Unit] = MoveBy(@math.Vec2(10, 0), dur=1.0) + Wait(0.5)
///   debug_inspect(a.times(3).duration(), content="Finite(4.5)")
///   debug_inspect(a.forever().duration(), content="Infinite")
/// }
/// ```
pub fn[E] Action::duration(self : Action[E]) -> Duration {
  match self {
    Place(_) | SetVisible(_) | RemoveSelf | Emit(_) => Finite(0.0)
    Wait(d) => Finite(@cmp.maximum(d, 0.0))
    MoveBy(_, dur~)
    | MoveTo(_, dur~)
    | RotateBy(_, dur~)
    | RotateTo(_, dur~)
    | ScaleBy(_, dur~)
    | ScaleTo(_, dur~)
    | FadeTo(_, dur~)
    | TintTo(_, dur~)
    | Animate(_, dur~) => Finite(@cmp.maximum(dur, 0.0))
    Seq(xs) => xs.fold(init=Finite(0.0), (acc, a) => acc + a.duration())
    Par(xs) => xs.fold(init=Finite(0.0), (acc, a) => acc.max(a.duration()))
    Repeat(a, n) =>
      match a.duration() {
        _ if n <= 0 => Finite(0.0)
        Finite(d) => Finite(d * n.to_double())
        Infinite => Infinite
      }
    Forever(_) => Infinite
    Eased(_, a) => a.duration()
    Speed(f, a) =>
      match a.duration() {
        Finite(0.0) => Finite(0.0)
        Finite(d) if f > 0.0 => Finite(d / f)
        _ => Infinite
      }
  }
}

///|
/// Raised by `Action::reversed` for actions that have no inverse because they
/// target an absolute value (the start value is only known at run time).
#derive(Debug, Eq)
pub suberror NotReversible {
  NotReversible(String)
}

///|
/// The action that undoes this one when run afterwards — structurally:
/// sequences run backwards, relative deltas are negated, easings inverted.
///
/// Absolute actions (`MoveTo`, `FadeTo`, …) raise `NotReversible`.
///
/// ```mbt check
/// test {
///   let step : @action.Action[Unit] = MoveBy(@math.Vec2(10, 0), dur=1.0)
///   let a = step.ease(In(Quad)) + SetVisible(false)
///   debug_inspect(
///     a.reversed(),
///     content=(
///       #|Seq([SetVisible(true), Eased(Out(Quad), MoveBy({ x: -10, y: 0 }, dur=1))])
///     ),
///   )
/// }
/// ```
pub fn[E] Action::reversed(self : Action[E]) -> Action[E] raise NotReversible {
  match self {
    Place(_) => raise NotReversible("Place")
    MoveTo(_) => raise NotReversible("MoveTo")
    RotateTo(_) => raise NotReversible("RotateTo")
    ScaleTo(_) => raise NotReversible("ScaleTo")
    FadeTo(_) => raise NotReversible("FadeTo")
    TintTo(_) => raise NotReversible("TintTo")
    SetVisible(v) => SetVisible(!v)
    RemoveSelf | Emit(_) | Wait(_) => self
    MoveBy(d, dur~) => MoveBy(-d, dur~)
    RotateBy(r, dur~) => RotateBy(-r, dur~)
    ScaleBy(f, dur~) => {
      if f.x == 0.0 || f.y == 0.0 {
        raise NotReversible("ScaleBy(0)")
      }
      ScaleBy({ x: 1.0 / f.x, y: 1.0 / f.y, }, dur~)
    }
    Animate(frames, dur~) => Animate(frames.rev(), dur~)
    Seq(xs) => Seq(xs.rev().map(a => a.reversed()))
    Par(xs) => {
      // Children that finish early must *start* late when reversed.
      let total = self.duration()
      Par(
        xs.map(a => {
          let r = a.reversed()
          match (total, a.duration()) {
            (Finite(t), Finite(d)) if d < t => Wait(t - d) + r
            _ => r
          }
        }),
      )
    }
    Repeat(a, n) => Repeat(a.reversed(), n)
    Forever(a) => Forever(a.reversed())
    Eased(e, a) => Eased(e.invert(), a.reversed())
    Speed(f, a) => Speed(f, a.reversed())
  }
}
