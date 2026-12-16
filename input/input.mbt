///|
/// Identifies a listener, for `Input::remove`.
#derive(Eq, Hash, Debug)
pub struct ListenerId(Int32)

///|
priv struct Listener {
  id : ListenerId
  priority : Priority
  order : Int32 // registration order, breaks ties
  handler : (InputEvent) -> Outcome
  while_paused : Bool
  mut removed : Bool
}

///|
/// Routes input events to listeners by priority and keeps a polling view of
/// the keyboard and pointers (`is_down`, `pressed`, `pointer`).
pub struct Input {
  priv listeners : Array[Listener]
  priv mut next : Int32
  priv claims : Map[Int32, ListenerId] // pointer id -> claiming listener
  priv down : Map[Key, Unit]
  priv pressed_now : Map[Key, Unit]
  priv released_now : Map[Key, Unit]
  priv pointers : Map[Int32, @math.Vec2]
}

///|
pub fn Input::new() -> Input {
  {
    listeners: [],
    next: 0,
    claims: Map([]),
    down: Map([]),
    pressed_now: Map([]),
    released_now: Map([]),
    pointers: Map([]),
  }
}

///|
/// Listen for events at `priority`. The handler returns `Consume` to stop
/// the event (and claim a pointer on `PointerDown`) or `Pass`.
///
/// While the game is paused only listeners registered with
/// `while_paused=true` hear events — use it for pause menus and the
/// un-pause key, so gameplay can't act while time stands still.
pub fn Input::on(
  self : Input,
  priority : Priority,
  handler : (InputEvent) -> Outcome,
  while_paused~ : Bool = false,
) -> ListenerId {
  let id = ListenerId(self.next)
  self.listeners.push({
    id,
    priority,
    order: self.next,
    handler,
    while_paused,
    removed: false,
  })
  self.next += 1
  id
}

///|
/// Shorthand for `on(Node(node), handler)`.
pub fn Input::on_node(
  self : Input,
  node : @scene.NodeId,
  handler : (InputEvent) -> Outcome,
  while_paused~ : Bool = false,
) -> ListenerId {
  self.on(Node(node), handler, while_paused~)
}

///|
/// Stop a listener. Safe to call from inside a handler.
pub fn Input::remove(self : Input, id : ListenerId) -> Unit {
  for l in self.listeners {
    if l.id == id {
      l.removed = true
    }
  }
}

///|
/// Remove every listener attached to `node`.
pub fn Input::remove_node(self : Input, node : @scene.NodeId) -> Unit {
  for l in self.listeners {
    if l.priority == Node(node) {
      l.removed = true
    }
  }
}

///|
/// Number of active listeners.
pub fn Input::length(self : Input) -> Int32 {
  self.listeners.iter().filter(l => !l.removed).count()
}

///|
/// Can `l` receive events right now? (Checked before *every* call, since an
/// earlier handler may have removed it or destroyed its node.)
fn Listener::active(
  self : Listener,
  scene : @scene.Scene,
  paused : Bool,
) -> Bool {
  if self.removed || (paused && !self.while_paused) {
    return false
  }
  match self.priority {
    Node(n) => scene.is_alive(n)
    _ => true
  }
}

///|
/// Listeners that should see `ev`, in order. Node listeners are ordered
/// front-most first; for pointer events only nodes under the pointer count.
fn Input::route(
  self : Input,
  scene : @scene.Scene,
  ev : InputEvent,
) -> Array[Listener] {
  let early = []
  let late = []
  let by_node : Map[@scene.NodeId, Array[Listener]] = Map([])
  for l in self.listeners {
    if l.removed {
      continue
    }
    match l.priority {
      Early(p) => early.push((p, l.order, l))
      Late(p) => late.push((p, l.order, l))
      Node(n) =>
        if scene.is_alive(n) {
          match by_node.get(n) {
            Some(ls) => ls.push(l)
            None => by_node[n] = [l]
          }
        } else {
          l.removed = true // its node is gone
        }
    }
  }
  early.sort_by_key(t => (t.0, t.1))
  late.sort_by_key(t => (t.0, t.1))
  let out = early.map(t => t.2)
  if !by_node.is_empty() {
    // Only walk the scene when some node is listening.
    let nodes = match ev.pos() {
      Some(p) => scene.nodes_at(p)
      None => scene.draw_order().rev()
    }
    for n in nodes {
      if by_node.get(n) is Some(ls) {
        out.append(ls)
      }
    }
  }
  out.append(late.map(t => t.2))
  out
}

///|
fn Input::find(self : Input, id : ListenerId) -> Listener? {
  self.listeners.iter().find_first(l => l.id == id && !l.removed)
}

///|
/// End pointer `pid`'s claim, telling the claimer with a `PointerCancel`.
fn Input::cancel_claim(self : Input, scene : @scene.Scene, pid : Int32) -> Unit {
  guard self.claims.get(pid) is Some(owner) else { return }
  self.claims.remove(pid)
  if self.find(owner) is Some(l) && l.active(scene, false) {
    ignore((l.handler)(PointerCancel(id=pid)))
  }
}

///|
/// Deliver one event (positions already in world space). Updates the polling
/// state, then calls listeners in priority order until one consumes it.
///
/// - `PointerDown`, `PointerHover`, `Wheel`: hit-tested routing.
/// - `PointerMove` / `PointerUp` / `PointerCancel`: only to the pointer's
///   claimer; a claimer whose node was hidden gets `PointerCancel` instead.
/// - Keys: every listener, nodes front to back.
///
/// While `paused`, only `while_paused` listeners are called.
pub fn Input::dispatch(
  self : Input,
  scene : @scene.Scene,
  ev : InputEvent,
  paused~ : Bool = false,
) -> Unit {
  self.track(ev)
  match ev {
    PointerMove(id~, ..) | PointerUp(id~, ..) | PointerCancel(id~) => {
      guard self.claims.get(id) is Some(owner) else { return }
      if ev is (PointerUp(_) | PointerCancel(_)) {
        self.claims.remove(id)
      }
      guard self.find(owner) is Some(l) && l.active(scene, paused) else {
        self.claims.remove(id) // its owner went away: the gesture ends
        return
      }
      match l.priority {
        Node(n) if !scene.is_visible(n) => {
          // The dragged node was hidden: end the gesture for it.
          self.claims.remove(id)
          if !(ev is PointerCancel(_)) {
            ignore((l.handler)(PointerCancel(id~)))
            return
          }
        }
        _ => ()
      }
      ignore((l.handler)(ev))
    }
    _ => {
      if ev is PointerDown(id~, ..) {
        // A new press on a pointer that's still claimed (a lost `up`):
        // the old gesture is over.
        self.cancel_claim(scene, id)
      }
      for l in self.route(scene, ev) {
        if !l.active(scene, paused) {
          continue
        }
        if (l.handler)(ev) is Consume {
          if ev is PointerDown(id~, ..) && l.active(scene, paused) {
            self.claims[id] = l.id
          }
          break
        }
      }
    }
  }
  self.listeners.retain(l => !l.removed)
}

///|
/// Cancel active pointer claims (sending `PointerCancel` to each claimer).
/// When `only_unpaused` is true, listeners marked `while_paused` keep their
/// claims.
pub fn Input::cancel_claims(
  self : Input,
  scene : @scene.Scene,
  only_unpaused~ : Bool = false,
) -> Unit {
  for pid in self.claims.keys().collect() {
    if only_unpaused {
      guard self.claims.get(pid) is Some(owner) else { continue }
      match self.find(owner) {
        Some(l) if l.while_paused => continue
        _ => ()
      }
    }
    self.cancel_claim(scene, pid)
  }
}

///|
/// The window lost focus: cancel every pointer gesture (claimers get
/// `PointerCancel`) and forget held keys and pointers, since their releases
/// will happen elsewhere.
pub fn Input::focus_lost(self : Input, scene : @scene.Scene) -> Unit {
  self.cancel_claims(scene)
  self.reset()
}

///|
fn Input::track(self : Input, ev : InputEvent) -> Unit {
  match ev {
    KeyDown(k, repeat~) => {
      if !repeat && !self.down.contains(k) {
        self.pressed_now[k] = ()
      }
      self.down[k] = ()
    }
    KeyUp(k) => {
      self.down.remove(k)
      self.released_now[k] = ()
    }
    PointerDown(id~, pos~) | PointerMove(id~, pos~) | PointerHover(id~, pos~) =>
      self.pointers[id] = pos
    PointerUp(id~, ..) | PointerCancel(id~) => self.pointers.remove(id)
    Wheel(_) => ()
  }
}

///|
/// Call once per frame after gameplay has polled: clears `pressed` and
/// `released`.
pub fn Input::end_frame(self : Input) -> Unit {
  self.pressed_now.clear()
  self.released_now.clear()
}

///|
/// Is the key held right now — or tapped (`KeyDown` + `KeyUp`) within this
/// frame? Sub-frame taps stay true until `end_frame()` so polling code and
/// `axis(...)` never miss a quick tap.
pub fn Input::is_down(self : Input, k : Key) -> Bool {
  self.down.contains(k) || self.pressed_now.contains(k)
}

///|
/// Did the key go down this frame? (Auto-repeat doesn't count.)
pub fn Input::pressed(self : Input, k : Key) -> Bool {
  self.pressed_now.contains(k)
}

///|
/// Did the key go up this frame?
pub fn Input::released(self : Input, k : Key) -> Bool {
  self.released_now.contains(k)
}

///|
/// Where pointer `id` is (world space), while it's down or hovering.
pub fn Input::pointer(self : Input, id : Int32) -> @math.Vec2? {
  self.pointers.get(id)
}

///|
/// `-1..1` axis from two keys, e.g. `axis(Left, Right)`.
pub fn Input::axis(self : Input, negative : Key, positive : Key) -> Double {
  (if self.is_down(positive) { 1.0 } else { 0.0 }) -
  (if self.is_down(negative) { 1.0 } else { 0.0 })
}

///|
/// Forget all held keys, pointers and claims, without telling anyone (see
/// `focus_lost` for the polite version).
pub fn Input::reset(self : Input) -> Unit {
  self.down.clear()
  self.pressed_now.clear()
  self.released_now.clear()
  self.pointers.clear()
  self.claims.clear()
}
