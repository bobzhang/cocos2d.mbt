///|
test "pack flattens vertices, colors and a column-major view" {
  let plan = @render.batch(
    [
      Quad(
        @render.Material(),
        @render.quad(@math.identity, @math.Rect(0, 0, 2, 1), color=0xFF0000FF),
      ),
    ],
    view=@math.Affine::scaling(@math.Vec2(0.5, 0.25)),
  )
  let p = pack(plan)
  debug_inspect(
    p.floats,
    content=(
      #|<FixedArray: [0, 0, 0, 1, 2, 0, 1, 1, 2, 1, 1, 0, 0, 1, 0, 0]>
    ),
  )
  // 0xFF0000FF (opaque red) crosses the FFI as a signed 32-bit int.
  debug_inspect(
    p.colors,
    content=(
      #|<FixedArray: [-16776961, -16776961, -16776961, -16776961]>
    ),
  )
  debug_inspect(
    p.indices,
    content=(
      #|<FixedArray: [0, 1, 2, 0, 2, 3]>
    ),
  )
  debug_inspect(
    p.view,
    content=(
      #|<FixedArray: [0.5, 0, 0, 0, 0.25, 0, 0, 0, 1]>
    ),
  )
}

///|
test "scissor maps world clips to buffer pixels, rounding outward" {
  let cam = @render.Camera2D(@math.Size(100, 50))
  let buffer = @math.Size(200, 100) // devicePixelRatio 2
  debug_inspect(
    @render.scissor_pixels(cam.view(), @math.Rect(10, 5, 20, 10), buffer),
    content=(
      #|(20, 10, 40, 20)
    ),
  )
  debug_inspect(
    @render.scissor_pixels(cam.view(), @math.Rect(10.2, 5.2, 0.5, 0.5), buffer),
    content=(
      #|(20, 10, 2, 2)
    ),
  )
  // Partly off-screen clips are clamped at 0.
  debug_inspect(
    @render.scissor_pixels(cam.view(), @math.Rect(-10, -10, 30, 30), buffer),
    content=(
      #|(0, 0, 40, 40)
    ),
  )
}

///|
test "scissor: empty and far-off clips" {
  let cam = @render.Camera2D(@math.Size(100, 50))
  let buffer = @math.Size(200, 100)
  // An empty clip at a fractional position must not leak a 1×1 pixel.
  debug_inspect(
    @render.scissor_pixels(cam.view(), @math.Rect(10.3, 5.3, 0, 0), buffer),
    content=(
      #|(0, 0, 0, 0)
    ),
  )
  debug_inspect(
    @render.scissor_pixels(
      cam.view(),
      @math.Rect(1.0e12, 1.0e12, 1.0e12, 1.0e12),
      buffer,
    ),
    content=(
      #|(200, 100, 0, 0)
    ),
  )
}

///|
test "DOM key codes map to engine keys" {
  let cases = [
    ("ArrowLeft", "ArrowLeft"),
    ("Space", " "),
    ("KeyA", "a"),
    ("KeyA", "A"),
    ("Digit1", "!"), // Shift+1: still the 1 key
    ("Escape", "Escape"),
    ("F1", "F1"),
    ("", "ü"),
  ]
  debug_inspect(
    cases.map(c => key_of(c.0, c.1)),
    content=(
      #|[
      #|  Left,
      #|  Space,
      #|  Char('a'),
      #|  Char('a'),
      #|  Char('1'),
      #|  Escape,
      #|  Other("F1"),
      #|  Char('ü'),
      #|]
    ),
  )
}
