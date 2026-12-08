///|
/// Turn draw commands into a `RenderPlan`: consecutive draws with the same
/// material and clip become one `Draw` op. Pure — golden-testable.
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
  let emit = (material : Material, idx : ArrayView[Int32]) => {
    let active = clips[clips.length() - 1]
    if active is Some(r) && (r.size.width <= 0.0 || r.size.height <= 0.0) {
      return false // fully clipped away
    }
    if active != emitted_clip {
      ops.push(SetClip(active))
      emitted_clip = active
    }
    let base = vertices.length()
    let first = indices.length()
    for i in idx {
      indices.push(base + i)
    }
    match ops.last() {
      Some(Draw(material=m, first=f, count=c)) if m == material =>
        ops[ops.length() - 1] = Draw(
          material=m,
          first=f,
          count=c + idx.length(),
        )
      _ => ops.push(Draw(material~, first~, count=idx.length()))
    }
    true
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
    }
  }
  sb.to_string()
}
