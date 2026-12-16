///|
/// Maximum number of simultaneously nested stencil masks honored by `batch`
/// (matches the Metal/sokol backend's pipeline cache). Deeper masks degrade
/// gracefully: their stencil geometry is dropped and their content renders
/// under the enclosing mask.
pub let max_mask_depth : Int32 = 32

///|
priv struct MaskFrame {
  depth : Int32
  alpha_threshold : Double
  inverted : Bool
  mut defining : Bool
  // Draws to replay with `Erase` on `EndMask`: (clip, material, first, count).
  erase_draws : Array[(@math.Rect?, Material, Int32, Int32)]
}

///|
/// A world-space quad covering NDC `[-1, 1] × [-1, 1]` under `view`.
fn fullscreen_quad(view : @math.Affine) -> FixedArray[Vertex] {
  let inv = view.inverse().unwrap_or(@math.identity)
  let corner = (nx : Double, ny : Double) => {
    let p = inv.apply({ x: nx, y: ny, })
    ({ x: p.x, y: p.y, u: 0.0, v: 0.0, color: 0xFFFFFFFF, } : Vertex)
  }
  [corner(-1.0, -1.0), corner(1.0, -1.0), corner(1.0, 1.0), corner(-1.0, 1.0)]
}

///|
/// Turn draw commands into a `RenderPlan`: consecutive draws with the same
/// material, clip and stencil state become one `Draw` op. Pure — golden-testable.
///
/// ```mbt check
/// test {
///   let tex = @render.Material(texture=@arena.Handle::from_raw(1))
///   let r = @math.Rect(0, 0, 10, 10)
///   let plan = @render.batch([
///     Quad(tex, @render.quad(@math.identity, r)),
///     Quad(tex, @render.quad(@math.Affine::translation(@math.Vec2(20, 0)), r)),
///     Quad(@render.Material(), @render.quad(@math.identity, r)),
///   ])
///   inspect(
///     plan.summary(),
///     content=(
///       #|verts=12 indices=18
///       #|draw tex=#1 Normal Linear tris=4
///       #|draw solid Normal Linear tris=2
///     ),
///   )
/// }
/// ```
pub fn batch(
  cmds : ArrayView[DrawCmd],
  clear~ : @math.Color = @math.black,
  view~ : @math.Affine = @math.identity,
) -> RenderPlan {
  let vertices : Array[Vertex] = []
  let indices : Array[Int32] = []
  let ops : Array[GpuOp] = []
  let clips : Array[@math.Rect?] = [None] // stack; top is the active clip
  let mut emitted_clip : @math.Rect? = None
  let masks : Array[MaskFrame] = []
  // Stack of ignored masks (too deep or nested inside a stencil definition).
  // `true` = between BeginMask and UseMask (suppress stencil draws);
  // `false` = between UseMask and EndMask (let content draw under outer mask).
  let ignored_masks : Array[Bool] = []
  let mut emitted_stencil : StencilState = Off
  let active_stencil = () => {
    match masks.last() {
      None => Off
      Some(m) if m.defining =>
        if m.inverted {
          Erase(level=m.depth + 1, alpha_threshold=m.alpha_threshold)
        } else {
          Write(level=m.depth, alpha_threshold=m.alpha_threshold)
        }
      Some(m) => Test(level=m.depth + 1)
    }
  }
  let record_erase = (
    frame : MaskFrame,
    clip : @math.Rect?,
    material : Material,
    first : Int32,
    count : Int32,
  ) => {
    match frame.erase_draws.last() {
      Some((c, m, f, n)) if c == clip && m == material && f + n == first =>
        frame.erase_draws[frame.erase_draws.length() - 1] = (c, m, f, n + count)
      _ => frame.erase_draws.push((clip, material, first, count))
    }
  }
  let emit_with = (
    st : StencilState,
    material : Material,
    idx : ArrayView[Int32],
    record_on : MaskFrame?,
  ) => {
    let active = clips[clips.length() - 1]
    if active is Some(r) && (r.size.width <= 0.0 || r.size.height <= 0.0) {
      return false // fully clipped away
    }
    if active != emitted_clip {
      ops.push(SetClip(active))
      emitted_clip = active
    }
    if st != emitted_stencil {
      ops.push(SetStencil(st))
      emitted_stencil = st
    }
    let base = vertices.length()
    let first = indices.length()
    for i in idx {
      indices.push(base + i)
    }
    if record_on is Some(frame) {
      record_erase(frame, active, material, first, idx.length())
    }
    match ops.last() {
      Some(Draw(material=m, first=f, count=c)) if m == material &&
        f + c == first =>
        ops[ops.length() - 1] = Draw(
          material=m,
          first=f,
          count=c + idx.length(),
        )
      _ => ops.push(Draw(material~, first~, count=idx.length()))
    }
    true
  }
  let emit = (material : Material, idx : ArrayView[Int32]) => {
    if ignored_masks.last() == Some(true) {
      return false
    }
    let record_on = match masks.last() {
      Some(m) if m.defining && !m.inverted => Some(m)
      _ => None
    }
    emit_with(active_stencil(), material, idx, record_on)
  }
  for cmd in cmds {
    match cmd {
      Quad(material, verts) =>
        if verts.length() == 4 && emit(material, [0, 1, 2, 0, 2, 3]) {
          for v in verts {
            vertices.push(v)
          }
        }
      Triangles(material, verts, idx) => {
        // Drop a trailing partial triangle and any triangle with an
        // out-of-range index.
        let valid = []
        for k = 0; k + 2 < idx.length(); k = k + 3 {
          let tri = [idx[k], idx[k + 1], idx[k + 2]]
          if tri.iter().all(i => i >= 0 && i < verts.length()) {
            valid.append(tri)
          }
        }
        if !valid.is_empty() && emit(material, valid) {
          vertices.append(verts)
        }
      }
      PushClip(r) => {
        let top = match clips[clips.length() - 1] {
          None => r
          // Disjoint clips leave an empty rectangle: nothing draws.
          Some(c) =>
            c.intersection(r).unwrap_or(@math.Rect(r.min_x(), r.min_y(), 0, 0))
        }
        clips.push(Some(top))
      }
      PopClip => if clips.length() > 1 { ignore(clips.pop()) }
      BeginMask(alpha_threshold~, inverted~) => {
        // Ignore masks nested inside a stencil definition, inside an already
        // ignored mask, or exceeding `max_mask_depth`.
        if !ignored_masks.is_empty() ||
          (masks.last() is Some(m) && m.defining) ||
          masks.length() >= max_mask_depth {
          ignored_masks.push(true)
          continue
        }
        let depth = masks.length()
        let threshold = alpha_threshold.clamp(min=0.0, max=1.0)
        let frame : MaskFrame = {
          depth,
          alpha_threshold: threshold,
          inverted,
          defining: true,
          erase_draws: [],
        }
        if inverted {
          // Inverted mask: fill the active region (depth -> depth + 1), then
          // punch holes with the stencil draws (depth + 1 -> depth).
          let fs = fullscreen_quad(view)
          if emit_with(
              Write(level=depth, alpha_threshold=0.0),
              Material(),
              [0, 1, 2, 0, 2, 3],
              Some(frame),
            ) {
            for v in fs {
              vertices.push(v)
            }
          }
        }
        masks.push(frame)
      }
      UseMask =>
        if !ignored_masks.is_empty() {
          ignored_masks[ignored_masks.length() - 1] = false
        } else if masks.last() is Some(frame) && frame.defining {
          frame.defining = false
        }
      EndMask =>
        if !ignored_masks.is_empty() {
          ignore(ignored_masks.pop())
        } else if masks.pop() is Some(frame) {
          // Restore stencil pixels from `depth + 1` back to `depth` so outer
          // masks remain intact and sibling masks start clean.
          let erase_threshold = if frame.inverted {
            0.0
          } else {
            frame.alpha_threshold
          }
          let erase_st = Erase(
            level=frame.depth + 1,
            alpha_threshold=erase_threshold,
          )
          for d in frame.erase_draws {
            let (dclip, mat, first, count) = d
            if dclip != emitted_clip {
              ops.push(SetClip(dclip))
              emitted_clip = dclip
            }
            if erase_st != emitted_stencil {
              ops.push(SetStencil(erase_st))
              emitted_stencil = erase_st
            }
            ops.push(Draw(material=mat, first~, count~))
          }
        }
    }
  }
  { clear, view, vertices, indices, ops, }
}

///|
/// A compact, stable description of the plan for snapshot tests.
pub fn RenderPlan::summary(self : RenderPlan) -> String {
  let sb = StringBuilder()
  sb <+ "verts=\{self.vertices.length()} indices=\{self.indices.length()}"
  for op in self.ops {
    match op {
      Draw(material~, count~, ..) => {
        let tex = match material.texture {
          Some(h) => "tex=\{h}"
          None => "solid"
        }
        sb <+
          "\ndraw \{tex} \{Repr(material.blend)} \{Repr(material.filter)} tris=\{count / 3}"
      }
      SetClip(None) => sb <+ "\nclip off"
      SetClip(Some(r)) =>
        sb <+
          "\nclip \{r.min_x()},\{r.min_y()} \{r.size.width}x\{r.size.height}"
      SetStencil(Off) => sb <+ "\nstencil off"
      SetStencil(Write(level~, alpha_threshold~)) => {
        sb <+ "\nstencil write ref=\{level}"
        if alpha_threshold > 0.0 {
          sb <+ " alpha=\{alpha_threshold}"
        }
      }
      SetStencil(Erase(level~, alpha_threshold~)) => {
        sb <+ "\nstencil erase ref=\{level}"
        if alpha_threshold > 0.0 {
          sb <+ " alpha=\{alpha_threshold}"
        }
      }
      SetStencil(Test(level~)) => sb <+ "\nstencil test ref=\{level}"
    }
  }
  sb.to_string()
}
