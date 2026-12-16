///|
test "camera non-uniform zoom for ExactFit" {
  let design = @math.Size(480, 320)
  let viewport = @math.Size(960, 480)
  let fit = @math.ResolutionPolicy::ExactFit.fit(design, viewport)
  let cam = @render.Camera2D(
    viewport,
    center=@math.Vec2(240, 160),
    zoom=fit.scale.x,
    zoom_y=fit.scale.y,
  )
  let view = cam.view()
  debug_inspect(
    (view.apply(@math.Vec2(0, 0)), view.apply(@math.Vec2(480, 320))),
    content=(
      #|({ x: -1, y: -1 }, { x: 1, y: 1 })
    ),
  )
  debug_inspect(
    (
      cam.screen_to_world(@math.Vec2(0, 0)),
      cam.screen_to_world(@math.Vec2(960, 480)),
    ),
    content=(
      #|({ x: 0, y: 320 }, { x: 480, y: 0 })
    ),
  )
  debug_inspect(
    cam.visible_rect(),
    content=(
      #|{ origin: { x: 0, y: 0 }, size: { width: 480, height: 320 } }
    ),
  )
}
