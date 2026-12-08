///|
/// Rasterize the plan into a character grid — a tiny software renderer for
/// golden-frame tests. Each cell is filled by the last triangle covering its
/// center (painter's order), honoring clip rectangles. Textured draws print
/// `A`–`Z` by texture index, untextured ones `#`; empty cells are `.`.
/// Fully transparent vertices draw nothing. UVs are ignored.
///
/// The grid covers the whole view (normalized device coordinates `-1..1`).
pub fn RenderPlan::to_ascii(
  self : RenderPlan,
  cols~ : Int32 = 32,
  rows~ : Int32 = 16,
) -> String {
  let grid = FixedArray::make(cols * rows, '.')
  let ndc = self.vertices.map(v => self.view.apply({ x: v.x, y: v.y, }))
  let mut clip : @math.Rect? = None
  for op in self.ops {
    match op {
      SetClip(c) => clip = c.map(r => self.view.apply_rect(r))
      Draw(material~, first~, count~) => {
        let ch = match material.texture {
          Some(h) => Int32::unsafe_to_char('A'.to_int() + h.index() % 26)
          None => '#'
        }
        for k = first; k + 2 < first + count; k = k + 3 {
          let (i0, i1, i2) = (
            self.indices[k],
            self.indices[k + 1],
            self.indices[k + 2],
          )
          if self.vertices[i0].color >> 24 == 0 &&
            self.vertices[i1].color >> 24 == 0 &&
            self.vertices[i2].color >> 24 == 0 {
            continue
          }
          fill_triangle(grid, cols, rows, ndc[i0], ndc[i1], ndc[i2], clip, ch)
        }
      }
    }
  }
  let sb = StringBuilder()
  for r in 0..<rows {
    if r > 0 {
      sb.write_char('\n')
    }
    for c in 0..<cols {
      sb.write_char(grid[r * cols + c])
    }
  }
  sb.to_string()
}

///|
fn edge(a : @math.Vec2, b : @math.Vec2, p : @math.Vec2) -> Double {
  (b - a).cross(p - a)
}

///|
fn fill_triangle(
  grid : FixedArray[Char],
  cols : Int32,
  rows : Int32,
  a : @math.Vec2,
  b : @math.Vec2,
  c : @math.Vec2,
  clip : @math.Rect?,
  ch : Char,
) -> Unit {
  let area = edge(a, b, c)
  if area == 0.0 {
    return
  }
  for r in 0..<rows {
    let y = 1.0 - (r.to_double() + 0.5) * 2.0 / rows.to_double()
    for col in 0..<cols {
      let x = -1.0 + (col.to_double() + 0.5) * 2.0 / cols.to_double()
      let p : @math.Vec2 = { x, y, }
      if clip is Some(rc) && !rc.contains(p) {
        continue
      }
      // Inside when all edge functions share the triangle's winding sign.
      let w0 = edge(b, c, p) * area
      let w1 = edge(c, a, p) * area
      let w2 = edge(a, b, p) * area
      if w0 >= 0.0 && w1 >= 0.0 && w2 >= 0.0 {
        grid[r * cols + col] = ch
      }
    }
  }
}
