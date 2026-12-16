///|
/// One step of the draw-order traversal, shared by rendering and hit-testing
/// so the two can never disagree.
priv enum Step {
  EnterClip(@math.Rect)
  LeaveClip
  Visit(
    id~ : NodeId,
    node~ : Node,
    world~ : @math.Affine,
    parent~ : @math.Affine,
    alpha~ : Double,
    clip~ : @math.Rect?,
  )
}

///|
/// Depth-first, back to front: children with `z < 0`, then the node, then
/// children with `z >= 0` (the cocos2d-x visit order). Hidden nodes and
/// fully clipped subtrees are skipped. Opacity multiplies down the tree.
fn Scene::walk(self : Scene) -> Array[Step] {
  let steps = []
  fn go(
    id : NodeId,
    parent_world : @math.Affine,
    parent_alpha : Double,
    clip : @math.Rect?,
  ) {
    guard self.get(id) is Some(n) && n.visible else { return }
    let world = parent_world * n.transform.to_affine()
    let alpha = parent_alpha * n.opacity
    let clip = if n.clip {
      let r = world.apply_rect(
        @math.Rect(0, 0, n.transform.size.width, n.transform.size.height),
      )
      let c = match clip {
        None => Some(r)
        Some(outer) => outer.intersection(r)
      }
      guard c is Some(_) else { return } // nothing visible inside
      steps.push(EnterClip(r))
      c
    } else {
      clip
    }
    let kids = self.sorted_children(n)
    for k in kids {
      if self.get(k) is Some(kn) && kn.z < 0 {
        go(k, world, alpha, clip)
      }
    }
    steps.push(Visit(id~, node=n, world~, parent=parent_world, alpha~, clip~))
    for k in kids {
      if self.get(k) is Some(kn) && kn.z >= 0 {
        go(k, world, alpha, clip)
      }
    }
    if n.clip {
      steps.push(LeaveClip)
    }
  }

  go(self.root, @math.identity, 1.0, None)
  steps
}

///|
/// The quad drawing this image into a box of `size` (the node's size: the
/// untrimmed source box is stretched to it), transformed by `world`, with a
/// premultiplied RGBA8 `color`. Handles trimmed, rotated and flipped frames.
pub fn Image::quad(
  s : Image,
  world : @math.Affine,
  size : @math.Size,
  color : UInt32,
) -> FixedArray[@render.Vertex] {
  let fw = s.frame.size.width
  let fh = s.frame.size.height
  let sw = s.source_size.width
  let sh = s.source_size.height
  // The node's size stretches the whole (untrimmed) source box.
  let kx = if sw > 0.0 { size.width / sw } else { 1.0 }
  let ky = if sh > 0.0 { size.height / sh } else { 1.0 }
  // Trim offset, mirrored along with the image when flipped.
  let ox = if s.flip_x { sw - s.offset.x - fw } else { s.offset.x }
  let oy_top = if s.flip_y { sh - s.offset.y - fh } else { s.offset.y }
  let rect = @math.Rect(ox * kx, (sh - oy_top - fh) * ky, fw * kx, fh * ky)
  // Texture corners of the region (which is fh × fw when rotated).
  let (rw, rh) = if s.rotated { (fh, fw) } else { (fw, fh) }
  // A texture of unknown size (0) maps to the frame itself instead of NaN.
  let tw = if s.texture_size.width > 0.0 { s.texture_size.width } else { rw }
  let th = if s.texture_size.height > 0.0 { s.texture_size.height } else { rh }
  let left = s.frame.min_x() / tw
  let right = (s.frame.min_x() + rw) / tw
  let top = s.frame.min_y() / th // v = 0 is the image's top row
  let bottom = (s.frame.min_y() + rh) / th
  // Corners in quad order: bottom-left, bottom-right, top-right, top-left.
  // A frame rotated clockwise has its image's bottom-left at the region's
  // top-left (as in cocos2d-x `Sprite::setTextureCoords`).
  let c : FixedArray[(Double, Double)] = if s.rotated {
    [(left, top), (left, bottom), (right, bottom), (right, top)]
  } else {
    [(left, bottom), (right, bottom), (right, top), (left, top)]
  }
  // Flips mirror the image: swap which texture corner each quad corner gets.
  let c : FixedArray[(Double, Double)] = if s.flip_x {
    [c[1], c[0], c[3], c[2]]
  } else {
    c
  }
  let c : FixedArray[(Double, Double)] = if s.flip_y {
    [c[3], c[2], c[1], c[0]]
  } else {
    c
  }
  @render.quad_uv(world, rect, c, color~)
}

///|
/// The frame as draw commands, in painter's order. When `visible` is given
/// (typically `camera.visible_rect()`), custom visuals receive it (intersected
/// with any enclosing clip) through `DrawContext::visible()` for culling.
pub fn Scene::draw_commands(
  self : Scene,
  visible? : @math.Rect,
) -> Array[@render.DrawCmd] {
  let out : Array[@render.DrawCmd] = []
  for step in self.walk() {
    match step {
      EnterClip(r) => out.push(PushClip(r))
      LeaveClip => out.push(PopClip)
      Visit(node=n, world~, parent~, alpha~, clip~, ..) => {
        let alpha = alpha * n.color.a
        if alpha <= 0.0 {
          continue
        }
        let color = { ..n.color, a: alpha, }
        let size = n.transform.size
        match n.visual {
          Empty => ()
          Solid =>
            out.push(
              Quad(
                @render.Material(),
                @render.quad(
                  world,
                  @math.Rect(0, 0, size.width, size.height),
                  color=color.to_rgba8(premultiply=true),
                ),
              ),
            )
          Sprite(s) =>
            out.push(
              Quad(
                @render.Material(
                  texture=s.texture,
                  blend=s.blend,
                  filter=s.filter,
                ),
                s.quad(world, size, color.to_rgba8(premultiply=true)),
              ),
            )
          Custom(d) => {
            let vis = match (visible, clip) {
              (Some(v), Some(c)) =>
                match v.intersection(c) {
                  Some(r) => Some(r)
                  None => Some(@math.Rect(0, 0, 0, 0))
                }
              (Some(v), None) => Some(v)
              (None, Some(c)) => Some(c)
              (None, None) => None
            }
            d.draw({ world, parent, size, color, visible: vis, out, })
          }
        }
      }
    }
  }
  out
}

///|
/// Render the scene through `camera` into a `RenderPlan`.
pub fn Scene::render(
  self : Scene,
  camera : @render.Camera2D,
  clear~ : @math.Color = @math.black,
) -> @render.RenderPlan {
  @render.batch(
    self.draw_commands(visible=camera.visible_rect()),
    clear~,
    view=camera.view(),
  )
}

///|
/// Nodes whose rectangle `(0, 0, size)` contains the world point `p`, front
/// to back — the exact reverse of draw order. Hidden nodes, nodes outside
/// their clip, and zero-size nodes are excluded.
pub fn Scene::nodes_at(self : Scene, p : @math.Vec2) -> Array[NodeId] {
  let hits = []
  for step in self.walk().rev() {
    guard step is Visit(id~, node=n, world~, clip~, ..) else { continue }
    if clip is Some(c) && !c.contains(p) {
      continue
    }
    let size = n.transform.size
    if size.width <= 0.0 || size.height <= 0.0 {
      continue
    }
    if world.inverse() is Some(inv) &&
      @math.Rect(0, 0, size.width, size.height).contains(inv.apply(p)) {
      hits.push(id)
    }
  }
  hits
}

///|
/// Visible nodes in draw order (back to front), as rendering visits them.
pub fn Scene::draw_order(self : Scene) -> Array[NodeId] {
  self
  .walk()
  .iter()
  .filter_map(step => {
    match step {
      Visit(id~, ..) => Some(id)
      _ => None
    }
  })
  .collect()
}
