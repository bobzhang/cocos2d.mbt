///|
/// A node of the scene tree. Nodes live in their `Scene`; game code refers to
/// them by `NodeId` and reads or edits them through `scene.node(id)`.
pub struct Node {
  priv mut parent : NodeId?
  priv children : Array[NodeId]
  priv mut children_sorted : Bool
  priv mut z : Int32
  priv mut order : Int64
  priv mut transform : @math.Transform2D
  priv mut opacity : Double
  priv mut color : @math.Color
  priv mut visible : Bool
  priv mut clip : Bool
  priv mut mask : Mask?
  priv mut parallax : ParallaxOffset?
  priv mut name : String
  priv mut visual : Visual
  priv mut frames : Array[Image]
  priv mut current_frame : Int32?
}

///|
/// A generational handle to a node. Stale ids (of destroyed nodes) are
/// detected rather than dangling: `scene.is_alive(id)` is false and edits
/// through them do nothing.
pub type NodeId = @arena.Handle[Node]

///|
/// The scene tree. Owns every node; parent/child links are ids, so there are
/// no reference cycles.
pub struct Scene {
  priv nodes : @arena.Arena[Node]
  priv root : NodeId
  priv mut next_order : Int64
  priv behaviors : BehaviorStore
}

///|
fn new_node(order : Int64, visual : Visual) -> Node {
  {
    parent: None,
    children: [],
    children_sorted: true,
    z: 0,
    order,
    transform: @math.Transform2D(anchor=@math.zero),
    opacity: 1.0,
    color: @math.white,
    visible: true,
    clip: false,
    mask: None,
    parallax: None,
    name: "",
    visual,
    frames: [],
    current_frame: None,
  }
}

///|
/// A new scene with an empty root node at the origin.
pub fn Scene::new() -> Scene {
  let nodes = @arena.Arena::new()
  let root = nodes.insert(new_node(0, Empty))
  { nodes, root, next_order: 1, behaviors: BehaviorStore::new(), }
}

///|
pub fn Scene::root(self : Scene) -> NodeId {
  self.root
}

///|
fn Scene::get(self : Scene, id : NodeId) -> Node? {
  self.nodes.get(id)
}

///|
pub fn Scene::is_alive(self : Scene, id : NodeId) -> Bool {
  self.nodes.contains(id)
}

///|
/// Number of live nodes, including the root.
pub fn Scene::count(self : Scene) -> Int32 {
  self.nodes.length()
}

///|
/// Create a node under `parent` (default: the root).
///
/// Sprites default to their frame's size and a centered anchor, like
/// cocos2d-x `Sprite`; other nodes default to anchor `(0, 0)`, like `Node`.
pub fn Scene::spawn(
  self : Scene,
  parent? : NodeId,
  visual~ : Visual = Empty,
  pos~ : @math.Vec2 = @math.zero,
  size? : @math.Size,
  anchor? : @math.Vec2,
  z~ : Int32 = 0,
  name~ : String = "",
  color~ : @math.Color = @math.white,
) -> NodeId {
  let parent = parent.unwrap_or(self.root)
  let (default_size, default_anchor) : (@math.Size, @math.Vec2) = match visual {
    Sprite(s) => (s.source_size, { x: 0.5, y: 0.5, })
    NineSlice(s, _) => (s.source_size, { x: 0.5, y: 0.5, })
    _ => ({ width: 0, height: 0, }, @math.zero)
  }
  let node = new_node(self.next_order, visual)
  self.next_order += 1
  node.transform = @math.Transform2D(
    pos~,
    size=size.unwrap_or(default_size),
    anchor=anchor.unwrap_or(default_anchor),
  )
  node.z = z
  node.name = name
  node.color = color
  let id = self.nodes.insert(node)
  self.attach(id, parent)
  id
}

///|
fn Scene::attach(self : Scene, id : NodeId, parent : NodeId) -> Unit {
  guard self.get(id) is Some(n) && self.get(parent) is Some(p) else { return }
  n.parent = Some(parent)
  p.children.push(id)
  p.children_sorted = false
}

///|
fn Scene::detach(self : Scene, id : NodeId) -> Unit {
  guard self.get(id) is Some(n) && n.parent is Some(pid) else { return }
  if self.get(pid) is Some(p) {
    p.children.retain(c => c != id)
    if p.mask is Some(m) && m.stencil == id {
      p.mask = None
    }
  }
  n.parent = None
}

///|
/// Remove a node and its whole subtree, immediately. Ids of removed nodes
/// become stale. Destroying the root (or a dead id) does nothing.
pub fn Scene::destroy(self : Scene, id : NodeId) -> Unit {
  if id == self.root || !self.is_alive(id) {
    return
  }
  let subtree : Array[NodeId] = []
  fn collect(cur : NodeId) {
    if self.get(cur) is Some(n) {
      for c in n.children {
        collect(c)
      }
      subtree.push(cur)
    }
  }

  collect(id)
  self.behaviors.exit_nodes(self, subtree)
  if !self.is_alive(id) {
    return
  }
  self.detach(id)
  let stack = [id]
  while stack.pop() is Some(cur) {
    if self.nodes.remove(cur) is Some(n) {
      stack.append(n.children)
    }
  }
  self.behaviors.prune(self)
}

///|
/// Move a node under a new parent, keeping its local transform. Refuses
/// (returns `false`) to create a cycle or to move the root.
pub fn Scene::reparent(self : Scene, id : NodeId, parent : NodeId) -> Bool {
  if id == self.root || !self.is_alive(id) || !self.is_alive(parent) {
    return false
  }
  // `parent` must not be inside `id`'s subtree.
  for cur = Some(parent); cur is Some(c); cur = self.get(c).bind(n => n.parent) {
    if c == id {
      return false
    }
  }
  if self.get(id) is Some(n) && n.parent == Some(parent) {
    return true
  }
  self.detach(id)
  self.attach(id, parent)
  true
}

///|
pub fn Scene::parent(self : Scene, id : NodeId) -> NodeId? {
  self.get(id).bind(n => n.parent)
}

///|
fn Scene::sorted_children(self : Scene, n : Node) -> Array[NodeId] {
  if !n.children_sorted {
    // Stable sort by (z, arrival order) — later siblings draw on top.
    n.children.sort_by_key(c => {
      match self.get(c) {
        Some(cn) => (cn.z, cn.order)
        None => (0, 0L)
      }
    })
    n.children_sorted = true
  }
  n.children
}

///|
/// Children in draw order (back to front).
pub fn Scene::children(self : Scene, id : NodeId) -> Array[NodeId] {
  match self.get(id) {
    Some(n) => self.sorted_children(n).copy()
    None => []
  }
}

///|
/// The first direct child with this name.
pub fn Scene::child_named(self : Scene, id : NodeId, name : String) -> NodeId? {
  guard self.get(id) is Some(n) else { return None }
  n.children
  .iter()
  .find_first(c => self.get(c).map(cn => cn.name) == Some(name))
}

///|
/// Follow a `/`-separated path of child names from `from` (default: root),
/// e.g. `scene.find("hud/score")`.
pub fn Scene::find(self : Scene, path : String, from? : NodeId) -> NodeId? {
  let mut cur = from.unwrap_or(self.root)
  for part in path.split("/") {
    if part.is_empty() {
      continue
    }
    match self.child_named(cur, part.to_owned()) {
      Some(c) => cur = c
      None => return None
    }
  }
  Some(cur)
}

///|
/// Node → world transform (walks up to the root).
pub fn Scene::world_transform(self : Scene, id : NodeId) -> @math.Affine {
  fn go(cur : NodeId) -> @math.Affine {
    match self.get(cur) {
      None => @math.identity
      Some(n) => {
        let pw = match n.parent {
          Some(p) => go(p)
          None => @math.identity
        }
        node_world(pw, n)
      }
    }
  }
  go(id)
}

///|
/// A point in node-local coordinates → world coordinates.
pub fn Scene::to_world(self : Scene, id : NodeId, p : @math.Vec2) -> @math.Vec2 {
  self.world_transform(id).apply(p)
}

///|
/// A world point → node-local coordinates, or `None` if the node is scaled
/// to zero.
pub fn Scene::to_local(
  self : Scene,
  id : NodeId,
  p : @math.Vec2,
) -> @math.Vec2? {
  self.world_transform(id).inverse().map(inv => inv.apply(p))
}

///|
/// Alive and visible, along with every ancestor — i.e. it would be drawn.
pub fn Scene::is_visible(self : Scene, id : NodeId) -> Bool {
  for cur = Some(id) {
    match cur {
      None => break true
      Some(c) =>
        match self.get(c) {
          Some(n) if n.visible => continue n.parent
          _ => break false
        }
    }
  }
}

///|
/// Advance every animated `Custom` visual (see `Draw::animated`) by `dt`
/// seconds of game time. Hidden nodes keep simulating, as in cocos2d-x.
/// The `Director` calls this every frame.
pub fn Scene::update(self : Scene, dt : Double) -> Unit {
  self.behaviors.update(self, dt)
  // Collect first, then update: updates must not see a half-iterated arena.
  let animated = []
  for entry in self.nodes.iter() {
    let (id, n) = entry
    if n.visual is Custom(d) && d.animated() {
      animated.push((id, n.parent, d))
    }
  }
  for a in animated {
    let (id, parent, d) = a
    if self.is_alive(id) {
      let parent_world = match parent {
        Some(p) => self.world_transform(p)
        None => @math.identity
      }
      let world = match self.get(id) {
        Some(n) => node_world(parent_world, n)
        None => parent_world
      }
      d.update({ dt, world, parent: parent_world, })
    }
  }
}
