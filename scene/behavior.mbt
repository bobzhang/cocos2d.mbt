///|
/// Identifies an attached behavior, for `Scene::remove_behavior`.
#derive(Eq, Hash, Debug)
pub struct BehaviorId(Int32)

///|
/// A stateful behavior attached to a node (`on_enter`, `on_update`, `on_exit`).
/// Default implementations are no-ops, so you only implement the hooks you need.
pub(open) trait Behavior {
  fn on_enter(Self, Scene, NodeId) -> Unit = _
  fn on_update(Self, Scene, NodeId, Double) -> Unit = _
  fn on_exit(Self, Scene, NodeId) -> Unit = _
}

///|
impl Behavior with fn on_enter(_self, _scene, _node) {
  ()
}

///|
impl Behavior with fn on_update(_self, _scene, _node, _dt) {
  ()
}

///|
impl Behavior with fn on_exit(_self, _scene, _node) {
  ()
}

///|
priv struct BehaviorEntry {
  id : BehaviorId
  node : NodeId
  behavior : &Behavior
  mut removed : Bool
}

///|
priv struct BehaviorStore {
  entries : Array[BehaviorEntry]
  mut next : Int32
}

///|
fn BehaviorStore::BehaviorStore() -> BehaviorStore {
  { entries: [], next: 0, }
}

///|
fn BehaviorStore::exit_nodes(
  self : BehaviorStore,
  scene : Scene,
  nodes : Array[NodeId],
) -> Unit {
  if self.entries.is_empty() || nodes.is_empty() {
    return
  }
  let to_exit : Array[BehaviorEntry] = []
  for nid in nodes {
    for e in self.entries {
      if !e.removed && e.node == nid {
        e.removed = true
        to_exit.push(e)
      }
    }
  }
  for e in to_exit {
    e.behavior.on_exit(scene, e.node)
  }
}

///|
fn BehaviorStore::update(
  self : BehaviorStore,
  scene : Scene,
  dt : Double,
) -> Unit {
  if self.entries.is_empty() {
    return
  }
  let batch = self.entries.copy()
  for e in batch {
    if !e.removed && scene.is_alive(e.node) {
      e.behavior.on_update(scene, e.node, dt)
    }
  }
  self.prune(scene)
}

///|
fn BehaviorStore::prune(self : BehaviorStore, scene : Scene) -> Unit {
  self.entries.retain(e => !e.removed && scene.is_alive(e.node))
}

///|
/// Attach a `&Behavior` to `node` and call its `on_enter` immediately.
/// Does nothing if `node` is not alive.
pub fn Scene::add_behavior(
  self : Scene,
  node : NodeId,
  behavior : &Behavior,
) -> BehaviorId {
  let id = BehaviorId(self.behaviors.next)
  self.behaviors.next += 1
  if !self.is_alive(node) {
    return id
  }
  self.behaviors.entries.push({ id, node, behavior, removed: false, })
  behavior.on_enter(self, node)
  id
}

///|
/// Shorthand for `scene.add_behavior(node, behavior)`.
pub fn NodeRef::add_behavior(
  self : NodeRef,
  behavior : &Behavior,
) -> BehaviorId {
  self.scene.add_behavior(self.id, behavior)
}

///|
/// Detach a behavior by id, calling its `on_exit` immediately.
/// Safe to call from inside `on_update` or `on_exit`.
pub fn Scene::remove_behavior(self : Scene, id : BehaviorId) -> Unit {
  let mut found : BehaviorEntry? = None
  for e in self.behaviors.entries {
    if !e.removed && e.id == id {
      e.removed = true
      found = Some(e)
      break
    }
  }
  if found is Some(e) {
    e.behavior.on_exit(self, e.node)
  }
}

///|
/// Detach every behavior attached to `node`, calling each `on_exit`.
pub fn Scene::remove_behaviors(self : Scene, node : NodeId) -> Unit {
  self.behaviors.exit_nodes(self, [node])
}

///|
/// Number of active behaviors currently attached to live nodes.
pub fn Scene::behavior_count(self : Scene) -> Int32 {
  self.behaviors.entries
  .iter()
  .filter(e => !e.removed && self.is_alive(e.node))
  .count()
}

///|
/// Run `on_exit` on every remaining behavior in the scene and detach them.
/// Called by `Director` when a scene is replaced or popped.
pub fn Scene::exit(self : Scene) -> Unit {
  if self.behaviors.entries.is_empty() {
    return
  }
  let to_exit : Array[BehaviorEntry] = []
  for e in self.behaviors.entries {
    if !e.removed && self.is_alive(e.node) {
      e.removed = true
      to_exit.push(e)
    }
  }
  for e in to_exit {
    e.behavior.on_exit(self, e.node)
  }
  self.behaviors.entries.retain(e => !e.removed)
}
