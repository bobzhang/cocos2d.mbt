///|
/// Run a `Director` in the page: forwards input, keeps the camera's zoom
/// letterboxed ("show all") so the `design` area fills the window, ticks
/// every frame and draws. The camera's *center* is left to the game (it
/// starts at the design area's center): move it to scroll or follow.
/// `on_frame` receives the events actions emitted that frame. Errors raised
/// by scripts are logged to the console.
///
/// The design area's world coordinates are `(0, 0)`–`(width, height)`,
/// origin at the bottom-left, whatever the window size.
pub fn[E] run_game(
  gpu : WebGpu,
  director : @director.Director[E],
  design~ : @math.Size,
  clear~ : @math.Color = @math.black,
  on_frame? : (Array[(@scene.NodeId, E)]) -> Unit,
) -> Unit {
  let fit = () => {
    let viewport = gpu.viewport()
    let zoom = @cmp.minimum(
      viewport.width / design.width,
      viewport.height / design.height,
    )
    director.set_camera(
      @render.Camera2D(viewport, center=director.camera().center, zoom~),
    )
  }
  director.set_camera(
    @render.Camera2D(
      gpu.viewport(),
      center=@math.Vec2(design.width / 2.0, design.height / 2.0),
    ),
  )
  fit()
  gpu.listen(ev => director.post(ev), on_blur=() => director.focus_lost())
  run_frames(dt => {
    fit() // before tick: queued pointer positions map through this camera
    let events = director.tick(dt)
    for err in director.take_errors() {
      log("cocos2d.mbt: script error: \{err}")
    }
    if on_frame is Some(f) {
      f(events)
    }
    // Clip to the design area, so what's outside it (letterbox bars) stays
    // the clear color, whatever the window's shape.
    let camera = director.camera()
    let area = @math.Rect(
      camera.center.x - design.width / 2.0,
      camera.center.y - design.height / 2.0,
      design.width,
      design.height,
    )
    let cmds : Array[@render.DrawCmd] = [
      PushClip(area),
      ..director.scene.draw_commands(),
      PopClip,
    ]
    gpu.submit(@render.batch(cmds, clear~, view=camera.view()))
  })
}
