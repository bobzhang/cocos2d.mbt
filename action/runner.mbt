// Playback model
// ==============
// Every cursor can `advance(dt)`: time only moves forward, and a finished
// cursor reports the time it did not use (`Done(leftover)`), which the parent
// hands to the next child. This makes instants fire exactly once and in order,
// lets one big `dt` run through many children or `Repeat` iterations, and is
// immune to floating-point drift at boundaries.
//
// Sub-trees made only of tweens (interval leaves, and `Seq`/`Par`/`Eased`/
// `Speed` of tweens) are additionally *seekable*: they can jump to any local
// time `t`, including `t < 0` or `t > duration`. `Eased` uses this so that
// overshooting curves (`Back`, `Elastic`, `Bounce`) really overshoot. Easing a
// sub-tree that contains instants or loops warps its time monotonically
// instead (the curve's backward swings are flattened), so events never re-fire.

///|
/// Time differences below this (1 ns) count as "arrived", so that e.g.
/// `Wait(0.1) + Wait(0.2) + Emit(..)` stepped by `0.3` emits even though
/// `0.3 - 0.1 < 0.2` in binary floating point.
const EPSILON : Double = 1.0e-9

///|
priv enum Status {
  Running
  Done(Double)
}

///|
priv struct LeafState[E] {
  recipe : Action[E]
  dur : Double
  mut apply : ((Double) -> Unit)?
  mut reset : (() -> Unit)?
  mut elapsed : Double
}

///|
priv struct SeqState[E] {
  recipes : Array[Action[E]]
  starts : Array[Double]
  durs : Array[Double]
  cursors : Array[Cursor[E]?]
  mut idx : Int32
}

///|
priv struct ParState[E] {
  cursors : Array[Cursor[E]]
  durs : Array[Duration]
  total : Duration
  done : Array[Bool]
}

///|
priv struct LoopState[E] {
  body : Action[E]
  count : Int32? // None = forever
  zero : Bool // the body takes no time
  mut k : Int32
  mut cur : Cursor[E]
}

///|
priv struct EasedState[E] {
  ease : Ease
  d : Double // finite, > 0
  seekable : Bool
  inner : Cursor[E]
  mut elapsed : Double
  mut high : Double // furthest warped time handed to a non-seekable inner
  mut finished : Bool
}

///|
priv enum Cursor[E] {
  Leaf(LeafState[E])
  Instant(Action[E], Ref[Bool])
  Seq(SeqState[E])
  Par(ParState[E])
  Loop(LoopState[E])
  Eased(EasedState[E])
  Speed(Double, Cursor[E])
  Through(Cursor[E]) // eased/sped sub-tree that can't be warped (infinite or zero length)
}

///|
fn finite_or_zero(d : Duration) -> Double {
  match d {
    Finite(x) => x
    Infinite => 0.0
  }
}

///|
/// True when the sub-tree consists of tweens only (see the playback model).
fn[E] is_seekable(a : Action[E]) -> Bool {
  match a {
    Wait(_)
    | MoveBy(_, ..)
    | MoveTo(_, ..)
    | RotateBy(_, ..)
    | RotateTo(_, ..)
    | ScaleBy(_, ..)
    | ScaleTo(_, ..)
    | FadeTo(_, ..)
    | TintTo(_, ..)
    | Animate(_, ..) => true
    Place(_) | SetVisible(_) | RemoveSelf | Emit(_) => false
    Repeat(_, _) | Forever(_) => false
    Seq(xs) | Par(xs) => xs.iter().all(is_seekable)
    Eased(_, x) => is_seekable(x)
    Speed(f, x) => f > 0.0 && is_seekable(x)
  }
}

///|
fn[E] Cursor::new(a : Action[E]) -> Cursor[E] {
  match a {
    Place(_) | SetVisible(_) | RemoveSelf | Emit(_) => Instant(a, Ref(false))
    Wait(_)
    | MoveBy(_, ..)
    | MoveTo(_, ..)
    | RotateBy(_, ..)
    | RotateTo(_, ..)
    | ScaleBy(_, ..)
    | ScaleTo(_, ..)
    | FadeTo(_, ..)
    | TintTo(_, ..)
    | Animate(_, ..) =>
      Leaf({
        recipe: a,
        dur: finite_or_zero(a.duration()),
        apply: None,
        reset: None,
        elapsed: 0.0,
      })
    Seq(xs) => {
      let durs = xs.map(x => finite_or_zero(x.duration()))
      let starts = []
      let _ = durs.fold(init=0.0, (acc, d) => {
        starts.push(acc)
        acc + d
      })
      Seq({ recipes: xs, starts, durs, cursors: xs.map(_ => None), idx: 0, })
    }
    Par(xs) =>
      Par({
        cursors: xs.map(Cursor::new),
        durs: xs.map(x => x.duration()),
        total: a.duration(),
        done: xs.map(_ => false),
      })
    Repeat(body, n) =>
      Loop({
        body,
        count: Some(n),
        zero: body.duration() == Finite(0.0),
        k: 0,
        cur: Cursor::new(body),
      })
    Forever(body) =>
      Loop({
        body,
        count: None,
        zero: body.duration() == Finite(0.0),
        k: 0,
        cur: Cursor::new(body),
      })
    Eased(e, x) =>
      match x.duration() {
        Finite(d) if d > 0.0 =>
          Eased({
            ease: e,
            d,
            seekable: is_seekable(x),
            inner: Cursor::new(x),
            elapsed: 0.0,
            high: 0.0,
            finished: false,
          })
        _ => Through(Cursor::new(x))
      }
    Speed(f, x) =>
      if f > 0.0 {
        Speed(f, Cursor::new(x))
      } else {
        Through(Cursor::new(Forever(Wait(1.0))))
      }
  }
}

///|
/// `x` wrapped into `(-pi, pi]`.
fn wrap_angle(x : Double) -> Double {
  let two_pi = 2.0 * @libm.PI
  x - two_pi * @libm.round(x / two_pi)
}

///|
/// Build the progress → property function for a tween, capturing start values
/// from the target now (i.e. when the tween first runs).
fn[E] make_apply(a : Action[E], t : &Target) -> ((Double) -> Unit, () -> Unit) {
  // Positional tweens apply deltas, so concurrent ones add up.
  fn stack_vec2(
    delta : @math.Vec2,
    get : () -> @math.Vec2,
    set : (@math.Vec2) -> Unit,
  ) -> (Double) -> Unit {
    let last = Ref(0.0)
    p => {
      set(get() + delta.scale(p - last.val))
      last.val = p
    }
  }
  fn stack_num(
    delta : Double,
    get : () -> Double,
    set : (Double) -> Unit,
  ) -> (Double) -> Unit {
    let last = Ref(0.0)
    p => {
      set(get() + delta * (p - last.val))
      last.val = p
    }
  }
  match a {
    MoveBy(d, ..) => {
      let apply = stack_vec2(d, () => t.pos(), v => t.set_pos(v))
      (apply, () => apply(0.0))
    }
    MoveTo(to, ..) => {
      let apply = stack_vec2(to - t.pos(), () => t.pos(), v => t.set_pos(v))
      (apply, () => apply(0.0))
    }
    RotateBy(r, ..) => {
      let apply = stack_num(r, () => t.rotation(), v => t.set_rotation(v))
      (apply, () => apply(0.0))
    }
    RotateTo(to, ..) => {
      let apply = stack_num(wrap_angle(to - t.rotation()), () => t.rotation(), v => {
        t.set_rotation(v)
      })
      (apply, () => apply(0.0))
    }
    ScaleBy(f, ..) => {
      let s = t.scale()
      let apply = stack_vec2(s * f - s, () => t.scale(), v => t.set_scale(v))
      (apply, () => apply(0.0))
    }
    ScaleTo(to, ..) => {
      let apply = stack_vec2(to - t.scale(), () => t.scale(), v => {
        t.set_scale(v)
      })
      (apply, () => apply(0.0))
    }
    // Opacity and color are absolute and clamped: overshoot past fully
    // opaque/transparent is meaningless.
    FadeTo(o, ..) => {
      let start = t.opacity()
      let apply = p => {
        t.set_opacity((start + (o - start) * p).clamp(min=0.0, max=1.0))
      }
      (apply, () => apply(0.0))
    }
    TintTo(c, ..) => {
      let start = t.color()
      let apply = p => {
        let x = start.lerp(c, p)
        t.set_color({
          r: x.r.clamp(min=0.0, max=1.0),
          g: x.g.clamp(min=0.0, max=1.0),
          b: x.b.clamp(min=0.0, max=1.0),
          a: x.a.clamp(min=0.0, max=1.0),
        })
      }
      (apply, () => apply(0.0))
    }
    Animate(frames, ..) => {
      let start = t.frame()
      let n = frames.length()
      let apply = p => {
        if n > 0 {
          let idx = @libm.floor(p * n.to_double() + 1.0e-9)
            .to_int()
            .clamp(min=0, max=n - 1)
          t.set_frame(frames[idx])
        }
      }
      let reset = () => {
        if start is Some(f) {
          t.set_frame(f)
        } else if n > 0 {
          t.set_frame(frames[0])
        }
      }
      (apply, reset)
    }
    _ => (_ => (), () => ())
  }
}

///|
fn[E] fire(a : Action[E], t : &Target, out : Array[E]) -> Unit {
  match a {
    Place(p) => t.set_pos(p)
    SetVisible(v) => t.set_visible(v)
    RemoveSelf => t.remove_self()
    Emit(e) => out.push(e)
    _ => ()
  }
}

///|
/// Rewind a previously entered seekable cursor back to before its start:
/// delta tweens undo to progress `0.0`, and `Animate` restores the frame it
/// captured before starting (`p = -1.0`).
fn[E] Cursor::reset(self : Cursor[E], t : &Target) -> Unit {
  match self {
    Leaf(s) => if s.reset is Some(reset) { reset() }
    Seq(s) =>
      for i = s.cursors.length() - 1; i >= 0; i = i - 1 {
        if s.cursors[i] is Some(c) {
          c.reset(t)
        }
      }
    Par(s) =>
      for c in s.cursors {
        c.reset(t)
      }
    Eased(s) => s.inner.reset(t)
    Speed(_, inner) => inner.reset(t)
    Instant(_) | Loop(_) | Through(_) => ()
  }
}

///|
/// Jump a seekable cursor to local time `time` (may lie outside its duration).
fn[E] Cursor::seek(self : Cursor[E], time : Double, t : &Target) -> Unit {
  match self {
    Leaf(s) => {
      let apply = match s.apply {
        Some(f) => f
        None => {
          let (f, r) = make_apply(s.recipe, t)
          s.apply = Some(f)
          s.reset = Some(r)
          f
        }
      }
      let p = if s.dur == 0.0 {
        if time >= 0.0 {
          1.0
        } else {
          0.0
        }
      } else {
        time / s.dur
      }
      apply(p)
    }
    Seq(s) => {
      let n = s.recipes.length()
      if n == 0 {
        return
      }
      // Find the furthest child reached at `time` (at least child 0 so
      // undershoot goes to the first child).
      let mut last_active = 0
      for i in 1..<n {
        if time >= s.starts[i] {
          last_active = i
        } else {
          break
        }
      }
      // Rewind any previously entered future children back before their start
      // so their deltas are undone and `Animate` restores its pre-start frame
      // before active/earlier tweens re-apply their values at `time`.
      for i = n - 1; i > last_active; i = i - 1 {
        if s.cursors[i] is Some(c) {
          c.reset(t)
        }
      }
      for i in 0..<=last_active {
        let lt = time - s.starts[i]
        let lo = if i == 0 { -@double.infinity } else { 0.0 }
        let hi = if i == n - 1 { @double.infinity } else { s.durs[i] }
        let c = match s.cursors[i] {
          Some(c) => c
          None => {
            let c = Cursor::new(s.recipes[i])
            s.cursors[i] = Some(c)
            c
          }
        }
        c.seek(lt.clamp(min=lo, max=hi), t)
      }
    }
    Par(s) =>
      for i, c in s.cursors {
        let hi = match (s.durs[i], s.total) {
          (Finite(d), Finite(total)) if d < total => d
          _ => @double.infinity
        }
        c.seek(@cmp.minimum(time, hi), t)
      }
    Eased(s) => {
      // Outside 0..d the curve is extended by the identity, which is continuous
      // because every easing maps 0 → 0 and 1 → 1.
      let warped = if time < 0.0 || time > s.d {
        time
      } else {
        s.ease.apply(time / s.d) * s.d
      }
      s.inner.seek(warped, t)
    }
    Speed(f, inner) => inner.seek(time * f, t)
    Instant(_) | Loop(_) | Through(_) => abort("cursor is not seekable")
  }
}

///|
/// Move time forward by `dt`; events emitted along the way go to `out`.
fn[E] Cursor::advance(
  self : Cursor[E],
  dt : Double,
  t : &Target,
  out : Array[E],
) -> Status {
  match self {
    Instant(a, fired) => {
      if !fired.val {
        fired.val = true
        fire(a, t, out)
      }
      Done(dt)
    }
    Leaf(s) => {
      s.elapsed += dt
      if s.elapsed >= s.dur - EPSILON {
        self.seek(s.dur, t)
        Done(@cmp.maximum(s.elapsed - s.dur, 0.0))
      } else {
        self.seek(s.elapsed, t)
        Running
      }
    }
    Seq(s) => {
      let n = s.recipes.length()
      for rem = dt {
        if s.idx >= n {
          break Done(rem)
        }
        let c = match s.cursors[s.idx] {
          Some(c) => c
          None => {
            let c = Cursor::new(s.recipes[s.idx])
            s.cursors[s.idx] = Some(c)
            c
          }
        }
        match c.advance(rem, t, out) {
          Running => break Running
          Done(r) => {
            s.idx += 1
            continue r
          }
        }
      }
    }
    Par(s) => {
      let mut leftover = dt
      for i, c in s.cursors {
        if !s.done[i] && c.advance(dt, t, out) is Done(r) {
          s.done[i] = true
          leftover = @cmp.minimum(leftover, r)
        }
      }
      if s.done.iter().all(x => x) {
        Done(leftover)
      } else {
        Running
      }
    }
    Loop(s) => {
      if s.count is Some(n) && s.k >= n {
        return Done(dt)
      }
      for rem = dt {
        match s.cur.advance(rem, t, out) {
          Running => break Running
          Done(r) => {
            s.k += 1
            s.cur = Cursor::new(s.body)
            match s.count {
              Some(n) if s.k >= n => break Done(r)
              // A zero-length body repeated forever would never let time
              // pass; run it once per frame instead.
              None if s.zero => break Running
              _ => continue r
            }
          }
        }
      }
    }
    Eased(s) => {
      if s.finished {
        return Done(dt)
      }
      s.elapsed += dt
      let at_end = s.elapsed >= s.d - EPSILON
      if s.seekable {
        self.seek(if at_end { s.d } else { s.elapsed }, t)
      } else {
        // Monotonic warp: never hand the inner cursor negative time.
        let target_time = if at_end {
          @double.infinity // run the inner sub-tree to completion
        } else {
          (s.ease.apply(s.elapsed / s.d) * s.d).clamp(min=0.0, max=s.d)
        }
        if target_time > s.high {
          let _ = s.inner.advance(target_time - s.high, t, out)
          s.high = target_time
        }
      }
      if at_end {
        s.finished = true
        Done(@cmp.maximum(s.elapsed - s.d, 0.0))
      } else {
        Running
      }
    }
    Speed(f, inner) =>
      match inner.advance(dt * f, t, out) {
        Running => Running
        Done(r) => Done(r / f)
      }
    Through(inner) => inner.advance(dt, t, out)
  }
}

///|
/// Plays an `Action` on one target. Create with `Action::run`.
pub struct Runner[E] {
  priv cursor : Cursor[E]
  priv target : &Target
  priv mut elapsed : Double
  priv mut done : Bool
}

///|
/// Start playing this action on `target`. Nothing happens until the first
/// `step`; `step(0)` fires leading instant actions immediately.
pub fn[E] Action::run(self : Action[E], target : &Target) -> Runner[E] {
  { cursor: Cursor::new(self), target, elapsed: 0.0, done: false, }
}

///|
/// Advance by `dt` seconds (negative values count as 0). Returns the events
/// emitted during this step, in timeline order. Any `dt` gives the same final
/// state as several smaller steps adding up to it.
pub fn[E] Runner::step(self : Runner[E], dt : Double) -> Array[E] {
  let out = []
  if self.done {
    return out
  }
  let dt = @cmp.maximum(dt, 0.0)
  self.elapsed += dt
  if self.cursor.advance(dt, self.target, out) is Done(_) {
    self.done = true
  }
  out
}

///|
pub fn[E] Runner::is_done(self : Runner[E]) -> Bool {
  self.done
}

///|
/// Seconds of (unscaled) time this runner has been stepped.
pub fn[E] Runner::elapsed(self : Runner[E]) -> Double {
  self.elapsed
}

///|
/// Pure sampling: the properties after running this action on a copy of
/// `from` for `at` seconds, and the events emitted on the way.
///
/// ```mbt check
/// test {
///   let a : @action.Action[String] = MoveBy(@math.Vec2(100, 0), dur=1.0) +
///     Emit("arrived")
///   let (p, events) = a.sample(@action.Props(), 0.25)
///   debug_inspect(p.pos, content="{ x: 25, y: 0 }")
///   debug_inspect(events, content="[]")
///   let (p, events) = a.sample(@action.Props(), 2.0)
///   debug_inspect(p.pos, content="{ x: 100, y: 0 }")
///   debug_inspect(
///     events,
///     content=(
///       #|["arrived"]
///     ),
///   )
/// }
/// ```
pub fn[E] Action::sample(
  self : Action[E],
  from : Props,
  at : Double,
) -> (Props, Array[E]) {
  let p = from.copy()
  let events = self.run(p).step(at)
  (p, events)
}
