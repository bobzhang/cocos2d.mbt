///|
/// Identifies one running action, for `Actions::stop`.
#derive(Eq, Hash, Debug)
pub struct ActionId(Int32)

///|
priv struct Entry[E] {
  id : ActionId
  node : NodeId
  runner : @action.Runner[E]
  mut stopped : Bool
}

///|
/// Runs actions on scene nodes. A node can run any number of actions at
/// once (e.g. bobbing + a hit flash + a timed `RemoveSelf`). Events the
/// actions `Emit` are returned from `step` together with the node.
pub struct Actions[E] {
  priv entries : Array[Entry[E]]
  priv mut next : Int32
}

///|
pub fn[E] Actions::new() -> Actions[E] {
  { entries: [], next: 0, }
}

///|
/// Start `action` on `node`. It first advances on the next `step`.
pub fn[E] Actions::run(
  self : Actions[E],
  scene : Scene,
  node : NodeId,
  action : @action.Action[E],
) -> ActionId {
  let id = ActionId(self.next)
  self.next += 1
  self.entries.push({
    id,
    node,
    runner: action.run(scene.node(node)),
    stopped: false,
  })
  id
}

///|
pub fn[E] Actions::stop(self : Actions[E], id : ActionId) -> Unit {
  for e in self.entries {
    if e.id == id {
      e.stopped = true
    }
  }
}

///|
/// Stop every action running on `node`.
pub fn[E] Actions::stop_node(self : Actions[E], node : NodeId) -> Unit {
  for e in self.entries {
    if e.node == node {
      e.stopped = true
    }
  }
}

///|
pub fn[E] Actions::is_running(self : Actions[E], id : ActionId) -> Bool {
  self.entries.iter().any(e => e.id == id && !e.stopped)
}

///|
/// Number of actions still running.
pub fn[E] Actions::length(self : Actions[E]) -> Int32 {
  self.entries.iter().filter(e => !e.stopped).count()
}

///|
/// Advance every action by `dt`, in the order they were started. Actions on
/// destroyed nodes — including nodes destroyed earlier in this same step —
/// are dropped without running. Returns the emitted events in order.
pub fn[E] Actions::step(
  self : Actions[E],
  scene : Scene,
  dt : Double,
) -> Array[(NodeId, E)] {
  let out = []
  for e in self.entries {
    if e.stopped {
      continue
    }
    if !scene.is_alive(e.node) {
      e.stopped = true
      continue
    }
    for ev in e.runner.step(dt) {
      out.push((e.node, ev))
    }
    if e.runner.is_done() {
      e.stopped = true
    }
  }
  self.entries.retain(e => !e.stopped)
  out
}
