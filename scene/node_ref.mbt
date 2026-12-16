///|
/// A view of one node for reading and editing, from `scene.node(id)`.
/// Setters return `Unit`, so they chain with cascades:
///
/// ```mbt nocheck
/// scene.node(hero)..set_pos(@math.Vec2(10, 20))..set_z(2)..set_opacity(0.5)
/// ```
///
/// On a destroyed node, setters do nothing and getters return defaults.
/// `NodeRef` implements `@action.Target`, so actions can animate nodes.
pub struct NodeRef {
  priv scene : Scene
  id : NodeId
}

///|
pub fn Scene::node(self : Scene, id : NodeId) -> NodeRef {
  { scene: self, id, }
}

///|
fn NodeRef::edit(self : NodeRef, f : (Node) -> Unit) -> Unit {
  if self.scene.get(self.id) is Some(n) {
    f(n)
  }
}

///|
fn[T] NodeRef::read(self : NodeRef, f : (Node) -> T, default : T) -> T {
  match self.scene.get(self.id) {
    Some(n) => f(n)
    None => default
  }
}

///|
pub fn NodeRef::alive(self : NodeRef) -> Bool {
  self.scene.is_alive(self.id)
}

///|
pub fn NodeRef::transform(self : NodeRef) -> @math.Transform2D {
  self.read(n => n.transform, @math.Transform2D())
}

///|
pub fn NodeRef::set_transform(self : NodeRef, t : @math.Transform2D) -> Unit {
  self.edit(n => n.transform = t)
}

///|
pub fn NodeRef::pos(self : NodeRef) -> @math.Vec2 {
  self.transform().pos
}

///|
pub fn NodeRef::set_pos(self : NodeRef, p : @math.Vec2) -> Unit {
  self.edit(n => n.transform = { ..n.transform, pos: p, })
}

///|
pub fn NodeRef::rotation(self : NodeRef) -> Double {
  self.transform().rotation
}

///|
pub fn NodeRef::set_rotation(self : NodeRef, r : Double) -> Unit {
  self.edit(n => n.transform = { ..n.transform, rotation: r, })
}

///|
pub fn NodeRef::scale(self : NodeRef) -> @math.Vec2 {
  self.transform().scale
}

///|
pub fn NodeRef::set_scale(self : NodeRef, s : @math.Vec2) -> Unit {
  self.edit(n => n.transform = { ..n.transform, scale: s, })
}

///|
pub fn NodeRef::set_skew(self : NodeRef, s : @math.Vec2) -> Unit {
  self.edit(n => n.transform = { ..n.transform, skew: s, })
}

///|
pub fn NodeRef::anchor(self : NodeRef) -> @math.Vec2 {
  self.transform().anchor
}

///|
pub fn NodeRef::set_anchor(self : NodeRef, a : @math.Vec2) -> Unit {
  self.edit(n => n.transform = { ..n.transform, anchor: a, })
}

///|
pub fn NodeRef::size(self : NodeRef) -> @math.Size {
  self.transform().size
}

///|
pub fn NodeRef::set_size(self : NodeRef, s : @math.Size) -> Unit {
  self.edit(n => n.transform = { ..n.transform, size: s, })
}

///|
pub fn NodeRef::z(self : NodeRef) -> Int32 {
  self.read(n => n.z, 0)
}

///|
/// Draw order among siblings: lower first; negative draws behind the parent.
/// Changing it also moves the node last among siblings with the same `z`,
/// like cocos2d-x `reorderChild`.
pub fn NodeRef::set_z(self : NodeRef, z : Int32) -> Unit {
  let scene = self.scene
  self.edit(n => {
    if n.z == z {
      return
    }
    n.z = z
    n.order = scene.next_order
    scene.next_order += 1
    if n.parent.bind(p => scene.get(p)) is Some(p) {
      p.children_sorted = false
    }
  })
}

///|
pub fn NodeRef::opacity(self : NodeRef) -> Double {
  self.read(n => n.opacity, 0.0)
}

///|
/// `0..1`; multiplies down the tree (fading a parent fades its children).
pub fn NodeRef::set_opacity(self : NodeRef, o : Double) -> Unit {
  self.edit(n => n.opacity = o.clamp(min=0.0, max=1.0))
}

///|
pub fn NodeRef::color(self : NodeRef) -> @math.Color {
  self.read(n => n.color, @math.white)
}

///|
/// Tint for sprites, fill for `Solid`. Not inherited by children.
pub fn NodeRef::set_color(self : NodeRef, c : @math.Color) -> Unit {
  self.edit(n => n.color = c)
}

///|
pub fn NodeRef::visible(self : NodeRef) -> Bool {
  self.read(n => n.visible, false)
}

///|
/// Hidden nodes and their subtrees are neither drawn nor hit-tested.
pub fn NodeRef::set_visible(self : NodeRef, v : Bool) -> Unit {
  self.edit(n => n.visible = v)
}

///|
/// When on, the node and its subtree are clipped to the node's world-space
/// bounding box, like cocos2d-x `ClippingRectangleNode`. Nested clips
/// intersect.
pub fn NodeRef::set_clip(self : NodeRef, on : Bool) -> Unit {
  self.edit(n => n.clip = on)
}

///|
pub fn NodeRef::mask(self : NodeRef) -> Mask? {
  self.read(n => n.mask, None)
}

///|
pub fn NodeRef::parallax(self : NodeRef) -> ParallaxOffset? {
  self.read(n => n.parallax, None)
}

///|
/// Set (or with `None`, clear) per-child parallax scrolling parameters.
pub fn NodeRef::set_parallax(
  self : NodeRef,
  parallax : ParallaxOffset?,
) -> Unit {
  self.edit(n => n.parallax = parallax)
}

///|
/// Set (or with `None`, clear) a stencil mask on this node, like cocos2d-x
/// `ClippingNode`. The stencil node is reparented under this node so its
/// transform and lifetime follow it, and it is skipped during normal child
/// drawing. Clearing or replacing a mask hides the previous stencil node so it
/// does not suddenly render as normal content. Invalid or cyclic stencil
/// handles are ignored.
pub fn NodeRef::set_mask(self : NodeRef, mask : Mask?) -> Unit {
  let scene = self.scene
  let old_stencil = self.mask().map(m => m.stencil)
  match mask {
    None => {
      self.edit(n => n.mask = None)
      if old_stencil is Some(old_id) && scene.parent(old_id) == Some(self.id) {
        scene.node(old_id).set_visible(false)
      }
    }
    Some(m) => {
      if !scene.is_alive(self.id) || !scene.is_alive(m.stencil) {
        return
      }
      if scene.parent(m.stencil) != Some(self.id) {
        if !scene.reparent(m.stencil, self.id) {
          return
        }
      }
      if old_stencil is Some(old_id) &&
        old_id != m.stencil &&
        scene.parent(old_id) == Some(self.id) {
        scene.node(old_id).set_visible(false)
      }
      if old_stencil != Some(m.stencil) {
        scene.node(m.stencil).set_visible(true)
      }
      self.edit(n => n.mask = Some(m))
    }
  }
}

///|
pub fn NodeRef::name(self : NodeRef) -> String {
  self.read(n => n.name, "")
}

///|
pub fn NodeRef::set_name(self : NodeRef, name : String) -> Unit {
  self.edit(n => n.name = name)
}

///|
pub fn NodeRef::visual(self : NodeRef) -> Visual {
  self.read(n => n.visual, Empty)
}

///|
pub fn NodeRef::set_visual(self : NodeRef, v : Visual) -> Unit {
  self.edit(n => {
    n.visual = v
    n.current_frame = None
  })
}

///|
/// Sprite frames attached to this node for `@action.Animate`.
pub fn NodeRef::frames(self : NodeRef) -> Array[Image] {
  self.read(n => n.frames.copy(), [])
}

///|
/// Attach sprite frames so `set_frame` (and `@action.Animate`) can swap the
/// node's `Sprite` visual by index. If the node's current `Sprite` matches a
/// frame in `frames`, `frame()` is initialized to that index.
pub fn NodeRef::set_frames(self : NodeRef, frames : Array[Image]) -> Unit {
  self.edit(n => {
    n.frames = frames.copy()
    n.current_frame = match n.visual {
      Sprite(cur) => n.frames.search_by(f => f == cur)
      _ => None
    }
  })
}

///|
/// Current frame index in `frames()`, or `None` if no frame is active.
pub fn NodeRef::frame(self : NodeRef) -> Int32? {
  self.read(n => n.current_frame, None)
}

///|
/// Swap this node's visual to `frames[index]` if `index` is in bounds.
pub fn NodeRef::set_frame(self : NodeRef, index : Int32) -> Unit {
  self.edit(n => {
    if index >= 0 && index < n.frames.length() {
      n.visual = Sprite(n.frames[index])
      n.current_frame = Some(index)
    }
  })
}

///|
pub fn NodeRef::destroy(self : NodeRef) -> Unit {
  self.scene.destroy(self.id)
}

///|
pub impl @action.Target for NodeRef with fn pos(self) {
  NodeRef::pos(self)
}

///|
pub impl @action.Target for NodeRef with fn set_pos(self, p) {
  NodeRef::set_pos(self, p)
}

///|
pub impl @action.Target for NodeRef with fn rotation(self) {
  NodeRef::rotation(self)
}

///|
pub impl @action.Target for NodeRef with fn set_rotation(self, r) {
  NodeRef::set_rotation(self, r)
}

///|
pub impl @action.Target for NodeRef with fn scale(self) {
  NodeRef::scale(self)
}

///|
pub impl @action.Target for NodeRef with fn set_scale(self, s) {
  NodeRef::set_scale(self, s)
}

///|
pub impl @action.Target for NodeRef with fn opacity(self) {
  NodeRef::opacity(self)
}

///|
pub impl @action.Target for NodeRef with fn set_opacity(self, o) {
  NodeRef::set_opacity(self, o)
}

///|
pub impl @action.Target for NodeRef with fn color(self) {
  NodeRef::color(self)
}

///|
pub impl @action.Target for NodeRef with fn set_color(self, c) {
  NodeRef::set_color(self, c)
}

///|
pub impl @action.Target for NodeRef with fn set_visible(self, v) {
  NodeRef::set_visible(self, v)
}

///|
pub impl @action.Target for NodeRef with fn remove_self(self) {
  NodeRef::destroy(self)
}

///|
pub impl @action.Target for NodeRef with fn frame(self) {
  NodeRef::frame(self)
}

///|
pub impl @action.Target for NodeRef with fn set_frame(self, frame) {
  NodeRef::set_frame(self, frame)
}
