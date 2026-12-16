///|
/// Direction scenes move during `Transition::Slide`.
///
/// For example, `Left` slides the outgoing scene out to the left while the
/// incoming scene enters from the right (natural for advancing forward), and
/// `Right` slides the outgoing scene out to the right while the incoming scene
/// enters from the left (natural for going back).
#derive(Debug, Eq, Hash)
pub(all) enum SlideDir {
  Left
  Right
  Up
  Down
}

///|
/// Visual transition between an outgoing scene and an incoming scene in
/// `replace_scene`, `push_scene`, and `pop_scene`.
#derive(Debug, Eq)
pub(all) enum Transition {
  /// Fade the outgoing scene to `color` over the first half of `duration`,
  /// then fade from `color` into the incoming scene over the second half.
  Fade(@math.Color, Double)
  /// Cross-dissolve directly from the outgoing scene into the incoming scene
  /// over `duration` seconds.
  CrossFade(Double)
  /// Slide both scenes in `SlideDir` over `duration` seconds.
  Slide(SlideDir, Double)
}

///|
fn Transition::duration(self : Transition) -> Double {
  let d = match self {
    Fade(_, d) | CrossFade(d) | Slide(_, d) => d
  }
  if d.is_nan() || d <= 0.0 {
    0.0
  } else {
    d
  }
}

///|
priv struct ActiveTransition[E] {
  kind : Transition
  duration : Double
  mut elapsed : Double
  outgoing : SceneSlot[E]
  discard_outgoing : Bool
}

///|
fn scale_rgba8(rgba : UInt32, factor : Double) -> UInt32 {
  let f = factor.clamp(min=0.0, max=1.0)
  let ch = (shift : Int32) => {
    let raw = ((rgba >> shift) & 0xFFU).reinterpret_as_int().to_double()
    (raw * f + 0.5).to_int().clamp(min=0, max=255).reinterpret_as_uint()
  }
  ch(0) | (ch(8) << 8) | (ch(16) << 16) | (ch(24) << 24)
}

///|
fn modulate_vertex(v : @render.Vertex, factor : Double) -> @render.Vertex {
  { ..v, color: scale_rgba8(v.color, factor), }
}

///|
fn modulate_material(m : @render.Material, factor : Double) -> @render.Material {
  if factor < 1.0 && m.blend is Opaque {
    { ..m, blend: Normal, }
  } else {
    m
  }
}

///|
fn modulate_cmds(
  cmds : Array[@render.DrawCmd],
  factor : Double,
) -> Array[@render.DrawCmd] {
  if factor <= 0.0 {
    return []
  }
  if factor >= 1.0 {
    return cmds
  }
  let out : Array[@render.DrawCmd] = []
  let mut in_stencil = false
  for cmd in cmds {
    match cmd {
      BeginMask(..) => {
        in_stencil = true
        out.push(cmd)
      }
      UseMask | EndMask => {
        in_stencil = false
        out.push(cmd)
      }
      Quad(mat, verts) if !in_stencil => {
        let m = modulate_material(mat, factor)
        let nv : FixedArray[@render.Vertex] = FixedArray::makei(
          verts.length(),
          i => modulate_vertex(verts[i], factor),
        )
        out.push(Quad(m, nv))
      }
      Triangles(mat, verts, idx) if !in_stencil => {
        let m = modulate_material(mat, factor)
        let nv = verts.map(v => modulate_vertex(v, factor))
        out.push(Triangles(m, nv, idx))
      }
      other => out.push(other)
    }
  }
  out
}

///|
fn shift_vertex(v : @render.Vertex, dx : Double, dy : Double) -> @render.Vertex {
  { ..v, x: v.x + dx, y: v.y + dy, }
}

///|
fn shift_rect(r : @math.Rect, dx : Double, dy : Double) -> @math.Rect {
  @math.Rect(r.origin.x + dx, r.origin.y + dy, r.size.width, r.size.height)
}

///|
fn shift_cmds(
  cmds : Array[@render.DrawCmd],
  dx : Double,
  dy : Double,
) -> Array[@render.DrawCmd] {
  if dx == 0.0 && dy == 0.0 {
    return cmds
  }
  let out : Array[@render.DrawCmd] = []
  for cmd in cmds {
    match cmd {
      Quad(mat, verts) => {
        let nv : FixedArray[@render.Vertex] = FixedArray::makei(
          verts.length(),
          i => shift_vertex(verts[i], dx, dy),
        )
        out.push(Quad(mat, nv))
      }
      Triangles(mat, verts, idx) => {
        let nv = verts.map(v => shift_vertex(v, dx, dy))
        out.push(Triangles(mat, nv, idx))
      }
      PushClip(r) => out.push(PushClip(shift_rect(r, dx, dy)))
      other => out.push(other)
    }
  }
  out
}

///|
/// Compose outgoing and incoming scenes into one `Array[DrawCmd]` at
/// normalized transition progress `t` (`0.0..1.0`) over world area `area`.
fn compose_transition(
  kind : Transition,
  t : Double,
  area : @math.Rect,
  visible : @math.Rect,
  outgoing : @scene.Scene,
  incoming : @scene.Scene,
) -> Array[@render.DrawCmd] {
  let t = t.clamp(min=0.0, max=1.0)
  match kind {
    Fade(color, _) =>
      if t < 0.5 {
        let out = outgoing.draw_commands(visible~)
        let alpha = (t * 2.0).clamp(min=0.0, max=1.0)
        if alpha > 0.0 {
          let overlay = color.with_alpha(color.a * alpha)
          out.push(
            Quad(
              @render.Material(),
              @render.quad(
                @math.identity,
                area,
                color=overlay.to_rgba8(premultiply=true),
              ),
            ),
          )
        }
        out
      } else {
        let out = incoming.draw_commands(visible~)
        let alpha = ((1.0 - t) * 2.0).clamp(min=0.0, max=1.0)
        if alpha > 0.0 {
          let overlay = color.with_alpha(color.a * alpha)
          out.push(
            Quad(
              @render.Material(),
              @render.quad(
                @math.identity,
                area,
                color=overlay.to_rgba8(premultiply=true),
              ),
            ),
          )
        }
        out
      }
    CrossFade(_) => {
      let out = modulate_cmds(outgoing.draw_commands(visible~), 1.0 - t)
      out.append(modulate_cmds(incoming.draw_commands(visible~), t))
      out
    }
    Slide(dir, _) => {
      let w = area.size.width
      let h = area.size.height
      let (out_dx, out_dy, in_dx, in_dy) = match dir {
        Left => (-t * w, 0.0, (1.0 - t) * w, 0.0)
        Right => (t * w, 0.0, -(1.0 - t) * w, 0.0)
        Up => (0.0, t * h, 0.0, -(1.0 - t) * h)
        Down => (0.0, -t * h, 0.0, (1.0 - t) * h)
      }
      let out : Array[@render.DrawCmd] = []
      if t < 1.0 {
        out.push(PushClip(shift_rect(area, out_dx, out_dy)))
        out.append(shift_cmds(outgoing.draw_commands(), out_dx, out_dy))
        out.push(PopClip)
      }
      if t > 0.0 {
        out.push(PushClip(shift_rect(area, in_dx, in_dy)))
        out.append(shift_cmds(incoming.draw_commands(), in_dx, in_dy))
        out.push(PopClip)
      }
      out
    }
  }
}
