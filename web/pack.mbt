///|
/// A `RenderPlan` flattened into the arrays the JS side uploads.
priv struct Packed {
  floats : FixedArray[Double] // x, y, u, v per vertex
  colors : FixedArray[Int32] // packed RGBA8 per vertex
  indices : FixedArray[Int32]
  view : FixedArray[Double] // column-major mat3
}

///|
fn pack(plan : @render.RenderPlan) -> Packed {
  let vs = plan.vertices
  let floats = FixedArray::make(vs.length() * 4, 0.0)
  let colors = FixedArray::make(vs.length(), 0)
  for i, v in vs {
    floats[i * 4] = v.x
    floats[i * 4 + 1] = v.y
    floats[i * 4 + 2] = v.u
    floats[i * 4 + 3] = v.v
    colors[i] = v.color.reinterpret_as_int()
  }
  let m = plan.view
  {
    floats,
    colors,
    indices: FixedArray::from_array(plan.indices),
    view: [m.a, m.b, 0, m.c, m.d, 0, m.tx, m.ty, 1],
  }
}
