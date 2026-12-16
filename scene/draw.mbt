///|
/// One step of the draw-order traversal, shared by rendering and hit-testing
/// so the two can never disagree.
priv enum Step {
  EnterClip(@math.Rect)
  LeaveClip
  EnterMask(alpha_threshold~ : Double, inverted~ : Bool)
  UseMask
  LeaveMask
  Visit(
    id~ : NodeId,
    node~ : Node,
    world~ : @math.Affine,
    parent~ : @math.Affine,
    alpha~ : Double,
    clip~ : @math.Rect?,
    stencil~ : Bool,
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
    in_stencil : Bool,
  ) {
    guard self.get(id) is Some(n) && n.visible else { return }
    let world = node_world(parent_world, n)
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
    let owned_stencil : Mask? = match n.mask {
      Some(m) if self.is_alive(m.stencil) && self.parent(m.stencil) == Some(id) =>
        Some(m)
      _ => None
    }
    let active_mask : Mask? = if !in_stencil {
      match owned_stencil {
        Some(m) => {
          steps.push(
            EnterMask(alpha_threshold=m.alpha_threshold, inverted=m.inverted),
          )
          // Stencil uses alpha=1.0 so fading the masked parent does not erode
          // its own stencil's alpha threshold.
          go(m.stencil, world, 1.0, clip, true)
          steps.push(UseMask)
          Some(m)
        }
        None => None
      }
    } else {
      None
    }
    // Always skip this node's own stencil child during normal child traversal,
    // even inside an enclosing stencil subtree, so nested stencil-only nodes
    // never leak into the outer mask geometry.
    let stencil_id = owned_stencil.map(m => m.stencil)
    let kids = self.sorted_children(n)
    for k in kids {
      if stencil_id == Some(k) {
        continue
      }
      if self.get(k) is Some(kn) && kn.z < 0 {
        go(k, world, alpha, clip, in_stencil)
      }
    }
    steps.push(
      Visit(
        id~,
        node=n,
        world~,
        parent=parent_world,
        alpha~,
        clip~,
        stencil=in_stencil,
      ),
    )
    for k in kids {
      if stencil_id == Some(k) {
        continue
      }
      if self.get(k) is Some(kn) && kn.z >= 0 {
        go(k, world, alpha, clip, in_stencil)
      }
    }
    if active_mask is Some(_) {
      steps.push(LeaveMask)
    }
    if n.clip {
      steps.push(LeaveClip)
    }
  }

  go(self.root, @math.identity, 1.0, None, false)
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
  @render.quad_uv(world, rect, s.uv_corners(), color~)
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
  let mut stencil_threshold : Double = 0.0
  for step in self.walk() {
    match step {
      EnterClip(r) => out.push(PushClip(r))
      LeaveClip => out.push(PopClip)
      EnterMask(alpha_threshold~, inverted~) => {
        stencil_threshold = alpha_threshold
        out.push(BeginMask(alpha_threshold~, inverted~))
      }
      UseMask => out.push(UseMask)
      LeaveMask => out.push(EndMask)
      Visit(node=n, world~, parent~, alpha~, clip~, stencil~, ..) => {
        let alpha = alpha * n.color.a
        if alpha <= 0.0 && !(stencil && stencil_threshold <= 0.0) {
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
          NineSlice(s, insets) => {
            let mat = @render.Material(
              texture=s.texture,
              blend=s.blend,
              filter=s.filter,
            )
            let rgba = color.to_rgba8(premultiply=true)
            for q in s.nine_slice_quads(insets, world, size, rgba) {
              out.push(Quad(mat, q))
            }
          }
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
priv struct HitMask {
  inverted : Bool
  alpha_threshold : Double
  mut defining : Bool
  mut hit : Bool
}

///|
fn point_in_tri(
  a : @math.Vec2,
  b : @math.Vec2,
  c : @math.Vec2,
  p : @math.Vec2,
) -> Bool {
  let area = (b - a).cross(c - a)
  if area == 0.0 {
    return false
  }
  let w0 = (c - b).cross(p - b) * area
  let w1 = (a - c).cross(p - c) * area
  let w2 = (b - a).cross(p - a) * area
  w0 >= 0.0 && w1 >= 0.0 && w2 >= 0.0
}

///|
fn node_covers_stencil(
  n : Node,
  world : @math.Affine,
  parent : @math.Affine,
  alpha : Double,
  p : @math.Vec2,
) -> Bool {
  let size = n.transform.size
  match n.visual {
    Empty => false
    Solid | Sprite(_) | NineSlice(_, _) =>
      size.width > 0.0 &&
      size.height > 0.0 &&
      world.inverse() is Some(inv) &&
      @math.Rect(0, 0, size.width, size.height).contains(inv.apply(p))
    Custom(d) => {
      let cmds : Array[@render.DrawCmd] = []
      let color = { ..n.color, a: alpha, }
      d.draw({ world, parent, size, color, visible: None, out: cmds, })
      for cmd in cmds {
        match cmd {
          Quad(_, q) if q.length() == 4 => {
            let v0 : @math.Vec2 = { x: q[0].x, y: q[0].y, }
            let v1 : @math.Vec2 = { x: q[1].x, y: q[1].y, }
            let v2 : @math.Vec2 = { x: q[2].x, y: q[2].y, }
            let v3 : @math.Vec2 = { x: q[3].x, y: q[3].y, }
            if point_in_tri(v0, v1, v2, p) || point_in_tri(v0, v2, v3, p) {
              return true
            }
          }
          Triangles(_, vs, idx) =>
            for k = 0; k + 2 < idx.length(); k = k + 3 {
              let (i0, i1, i2) = (idx[k], idx[k + 1], idx[k + 2])
              if i0 >= 0 &&
                i0 < vs.length() &&
                i1 >= 0 &&
                i1 < vs.length() &&
                i2 >= 0 &&
                i2 < vs.length() {
                let a : @math.Vec2 = { x: vs[i0].x, y: vs[i0].y, }
                let b : @math.Vec2 = { x: vs[i1].x, y: vs[i1].y, }
                let c : @math.Vec2 = { x: vs[i2].x, y: vs[i2].y, }
                if point_in_tri(a, b, c, p) {
                  return true
                }
              }
            }
          _ => ()
        }
      }
      false
    }
  }
}

///|
/// Nodes whose rectangle `(0, 0, size)` contains the world point `p`, front
/// to back — the exact reverse of draw order. Hidden nodes, nodes outside
/// their clip or stencil mask, stencil nodes themselves, and zero-size nodes
/// are excluded.
pub fn Scene::nodes_at(self : Scene, p : @math.Vec2) -> Array[NodeId] {
  let hits = []
  let masks : Array[HitMask] = []
  // Mirror `render::batch`'s depth cap (`@render.max_mask_depth`) so hit-testing
  // agrees with rendering on masks deeper than 32.
  let ignored_masks : Array[Bool] = []
  for step in self.walk() {
    match step {
      EnterClip(_) | LeaveClip => ()
      EnterMask(alpha_threshold~, inverted~) =>
        if !ignored_masks.is_empty() ||
          (masks.last() is Some(m) && m.defining) ||
          masks.length() >= @render.max_mask_depth {
          ignored_masks.push(true)
        } else {
          masks.push({ inverted, alpha_threshold, defining: true, hit: false, })
        }
      UseMask =>
        if !ignored_masks.is_empty() {
          ignored_masks[ignored_masks.length() - 1] = false
        } else if masks.last() is Some(m) {
          m.defining = false
        }
      LeaveMask =>
        if !ignored_masks.is_empty() {
          ignore(ignored_masks.pop())
        } else {
          ignore(masks.pop())
        }
      Visit(id~, node=n, world~, parent~, alpha~, clip~, stencil~) => {
        if clip is Some(c) && !c.contains(p) {
          continue
        }
        if stencil {
          if ignored_masks.is_empty() &&
            masks.last() is Some(m) &&
            m.defining &&
            !m.hit {
            let a = alpha * n.color.a
            if (m.alpha_threshold <= 0.0 || a >= m.alpha_threshold) &&
              node_covers_stencil(n, world, parent, a, p) {
              m.hit = true
            }
          }
          continue
        }
        if ignored_masks.last() == Some(true) {
          continue
        }
        let mut masked_out = false
        for m in masks {
          if !m.defining {
            let allowed = if m.inverted { !m.hit } else { m.hit }
            if !allowed {
              masked_out = true
              break
            }
          }
        }
        if masked_out {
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
    }
  }
  hits.rev()
}

///|
/// Visible nodes in draw order (back to front), as rendering visits them.
pub fn Scene::draw_order(self : Scene) -> Array[NodeId] {
  self
  .walk()
  .iter()
  .filter_map(step => {
    match step {
      Visit(id~, stencil=false, ..) => Some(id)
      _ => None
    }
  })
  .collect()
}
