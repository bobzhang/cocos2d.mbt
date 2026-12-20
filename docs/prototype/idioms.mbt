///|
#derive(Debug, Eq)
pub(all) struct Vec2 {
  x : Double
  y : Double
}

///|
pub impl Add for Vec2 with add(a, b) { { x: a.x + b.x, y: a.y + b.y } }

///|
pub impl Mul for Vec2 with mul(a, b) { { x: a.x * b.x, y: a.y * b.y } }

///|
fn v(x : Double, y : Double) -> Vec2 {
  { x, y }
}

///|
/// Phantom-typed asset handle.
#derive(Debug, Eq, Hash)
pub struct Handle[T] {
  priv id : Int
}

///|
pub struct Texture {}

///|
/// Generational node id: stale ids are detected instead of dangling.
#derive(Debug, Eq, Hash)
pub struct NodeId {
  index : Int
  gen : Int
}

///|
#derive(Debug)
pub(all) enum Ease {
  Linear
  QuadOut
  BackOut
}

///|
fn Ease::apply(self : Ease, t : Double) -> Double {
  match self {
    Linear => t
    QuadOut => 1.0 - (1.0 - t) * (1.0 - t)
    BackOut => {
      let c = 1.70158
      let u = t - 1.0
      1.0 + (c + 1.0) * u * u * u + c * u * u
    }
  }
}

///|
/// Actions are data: inspectable, comparable, composable.
#derive(Debug)
pub(all) enum Action {
  MoveBy(Vec2, dur~ : Double, ease~ : Ease)
  FadeTo(Double, dur~ : Double)
  Wait(Double)
  Seq(Array[Action])
  Par(Array[Action])
  Repeat(Action, Int)
  Emit(String) // event to the game, not a closure -> replayable
}

///|
/// `a + b` = sequence
pub impl Add for Action with add(a, b) {
  match (a, b) {
    (Seq(xs), Seq(ys)) => Seq([..xs, ..ys])
    (Seq(xs), y) => Seq([..xs, y])
    (x, Seq(ys)) => Seq([x, ..ys])
    (x, y) => Seq([x, y])
  }
}

///|
/// `a | b` = parallel
pub impl BitOr for Action with lor(a, b) { Par([a, b]) }

///|
/// `a * n` = repeat
pub fn Action::times(self : Action, n : Int) -> Action {
  Repeat(self, n)
}

///|
pub fn Action::duration(self : Action) -> Double {
  match self {
    MoveBy(_, dur~, ..) | FadeTo(_, dur~) => dur
    Wait(d) => d
    Seq(xs) => xs.fold(init=0.0, (acc, a) => acc + a.duration())
    Par(xs) => xs.fold(init=0.0, (acc, a) => @cmp.maximum(acc, a.duration()))
    Repeat(a, n) => a.duration() * n.to_double()
    Emit(_) => 0.0
  }
}

///|
/// Pure: total displacement produced by `a` after `t` seconds.
pub fn Action::offset_at(self : Action, t : Double) -> Vec2 {
  match self {
    MoveBy(d, dur~, ease~) => {
      let k = ease.apply(@cmp.minimum(1.0, @cmp.maximum(0.0, t / dur)))
      d * v(k, k)
    }
    FadeTo(_, ..) | Wait(_) | Emit(_) => v(0, 0)
    Par(xs) => xs.fold(init=v(0, 0), (acc, a) => acc + a.offset_at(t))
    Seq(xs) =>
      for a in xs; acc = v(0, 0), rem = t {
        continue acc + a.offset_at(rem), rem - a.duration()
      } nobreak {
        acc
      }
    Repeat(a, n) => {
      let d = a.duration()
      let full = if d == 0.0 { n } else { @cmp.minimum(n, (t / d).to_int()) }
      let once = a.offset_at(d)
      let partial = if full >= n { v(0, 0) } else { a.offset_at(t - d * full.to_double()) }
      once * v(full.to_double(), full.to_double()) + partial
    }
  }
}

///|
/// Custom behaviour without subclassing.
pub(open) trait Behavior {
  update(Self, World, NodeId, Double) -> Unit
}

///|
priv struct Slot {
  mut gen : Int
  mut alive : Bool
  mut pos : Vec2
  mut parent : NodeId?
  children : Array[NodeId]
  behaviors : Array[&Behavior]
}

///|
pub struct World {
  priv slots : Array[Slot]
  priv free : Array[Int]
}

///|
pub fn World::World() -> World {
  { slots: [], free: [] }
}

///|
pub fn World::spawn(self : World, parent? : NodeId) -> NodeId {
  let id = match self.free.pop() {
    Some(i) => {
      let s = self.slots[i]
      s.alive = true
      s.pos = v(0, 0)
      { index: i, gen: s.gen }
    }
    None => {
      self.slots.push({
        gen: 0,
        alive: true,
        pos: v(0, 0),
        parent: None,
        children: [],
        behaviors: [],
      })
      { index: self.slots.length() - 1, gen: 0 }
    }
  }
  if parent is Some(p) {
    self.slots[id.index].parent = Some(p)
    self.slots[p.index].children.push(id)
  }
  id
}

///|
fn World::slot(self : World, id : NodeId) -> Slot? {
  match self.slots.get(id.index) {
    Some(s) if s.alive && s.gen == id.gen => Some(s)
    _ => None
  }
}

///|
pub fn World::despawn(self : World, id : NodeId) -> Unit {
  guard self.slot(id) is Some(s) else { return }
  for c in s.children.copy() {
    self.despawn(c)
  }
  s.children.clear()
  s.alive = false
  s.gen += 1
  self.free.push(id.index)
}

///|
pub fn World::is_alive(self : World, id : NodeId) -> Bool {
  self.slot(id) is Some(_)
}

///|
pub fn World::set_pos(self : World, id : NodeId, p : Vec2) -> World {
  if self.slot(id) is Some(s) {
    s.pos = p
  }
  self
}

///|
pub fn World::add_behavior(self : World, id : NodeId, b : &Behavior) -> Unit {
  if self.slot(id) is Some(s) {
    s.behaviors.push(b)
  }
}

///|
pub fn World::tick(self : World, dt : Double) -> Unit {
  for i, s in self.slots {
    if s.alive {
      let id = { index: i, gen: s.gen }
      for b in s.behaviors {
        b.update(self, id, dt)
      }
    }
  }
}

///|
pub fn World::pos(self : World, id : NodeId) -> Vec2? {
  self.slot(id).map(s => s.pos)
}

///|
/// Draw commands are plain data -> snapshot-testable without a GPU.
#derive(Debug)
pub(all) enum DrawCmd {
  Quad(tex~ : Int, pos~ : Vec2)
}

///|
#derive(Debug)
pub(all) struct Batch {
  tex : Int
  count : Int
}

///|
pub fn batch(cmds : Array[DrawCmd]) -> Array[Batch] {
  let out : Array[Batch] = []
  for cmd in cmds {
    let Quad(tex~, ..) = cmd
    match out.last() {
      Some(b) if b.tex == tex => out[out.length() - 1] = { tex, count: b.count + 1 }
      _ => out.push({ tex, count: 1 })
    }
  }
  out
}
