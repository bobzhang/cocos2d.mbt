///|
/// Per-child parallax scrolling parameters (cocos `ParallaxNode`).
/// When the parent moves to world position `P`, the child's effective world
/// position moves by `P * ratio + offset` (plus the child's own `pos`).
#derive(Debug, Eq)
pub(all) struct ParallaxOffset {
  ratio : @math.Vec2
  offset : @math.Vec2
}

///|
pub fn ParallaxOffset::ParallaxOffset(
  ratio~ : @math.Vec2 = @math.one,
  offset~ : @math.Vec2 = @math.zero,
) -> ParallaxOffset {
  { ratio, offset, }
}

///|
/// Compute `n`'s world transform given its parent's world transform, applying
/// any parallax offset on `n`. Compensation is applied in world space so a
/// scaled or rotated parent/ancestor still honors `ratio` accurately (e.g.
/// `ratio = (0, 0)` stays fixed in world space).
fn node_world(parent_world : @math.Affine, n : Node) -> @math.Affine {
  match n.parallax {
    None => parent_world * n.transform.to_affine()
    Some(pl) => {
      let base_pos = n.transform.pos + pl.offset
      let base = parent_world * { ..n.transform, pos: base_pos, }.to_affine()
      {
        ..base,
        tx: base.tx + parent_world.tx * (pl.ratio.x - 1.0),
        ty: base.ty + parent_world.ty * (pl.ratio.y - 1.0),
      }
    }
  }
}

///|
/// A parallax container (cocos `ParallaxNode`): moving `node` (via `set_pos`,
/// `scene.node(p.node).set_pos(...)`, or actions) scrolls each child added with
/// `add` by its own `ratio` and `offset`.
pub struct Parallax {
  node : NodeId
  priv scene : Scene
}

///|
/// Spawn a new parallax container node under `parent` (default: root).
pub fn Parallax::Parallax(
  scene : Scene,
  parent? : NodeId,
  pos~ : @math.Vec2 = @math.zero,
  z~ : Int32 = 0,
  name~ : String = "",
) -> Parallax {
  let node = scene.spawn(parent?, pos~, z~, name~)
  { node, scene, }
}

///|
/// Attach `child` to this parallax container with the given scroll `ratio` and
/// base `offset`. A ratio of `(0, 0)` stays fixed on screen; `(1, 1)` scrolls
/// 1:1 with the container; `(0.5, 0)` scrolls horizontally at half speed.
pub fn Parallax::add(
  self : Parallax,
  child : NodeId,
  ratio~ : @math.Vec2 = @math.one,
  offset~ : @math.Vec2 = @math.zero,
  z? : Int32,
) -> Unit {
  if !self.scene.is_alive(self.node) || !self.scene.is_alive(child) {
    return
  }
  if self.scene.parent(child) != Some(self.node) {
    if !self.scene.reparent(child, self.node) {
      return
    }
  }
  if z is Some(zv) {
    self.scene.node(child).set_z(zv)
  }
  self.scene.node(child).set_parallax(Some({ ratio, offset, }))
}

///|
/// Clear `child`'s parallax parameters.
pub fn Parallax::remove(self : Parallax, child : NodeId) -> Unit {
  self.scene.node(child).set_parallax(None)
}

///|
pub fn Parallax::pos(self : Parallax) -> @math.Vec2 {
  self.scene.node(self.node).pos()
}

///|
pub fn Parallax::set_pos(self : Parallax, pos : @math.Vec2) -> Unit {
  self.scene.node(self.node).set_pos(pos)
}
