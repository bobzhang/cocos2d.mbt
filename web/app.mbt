///|
/// Run a `Director` in the page: forwards input, keeps the camera fitted to
/// `design` using `policy` (default `ShowAll` letterbox; change live via
/// `director.set_resolution_policy`), ticks every frame and draws. The
/// camera's *center* is left to the game (it starts at the design area's
/// center): move it to scroll or follow. `on_frame` receives the events
/// actions emitted that frame. Errors raised by scripts are logged to the
/// console.
///
/// The design area's world coordinates are `(0, 0)`–`(width, height)`,
/// origin at the bottom-left, whatever the window size.
pub fn[E] run_game(
  gpu : WebGpu,
  director : @director.Director[E],
  design~ : @math.Size,
  policy? : @math.ResolutionPolicy,
  clear~ : @math.Color = @math.black,
  on_frame? : (Array[(@scene.NodeId, E)]) -> Unit,
) -> Unit {
  if policy is Some(p) {
    director.set_resolution_policy(p)
  }
  director.set_design_size(Some(design))
  let fit = () => {
    let viewport = gpu.viewport()
    let f = director.resolution_policy().fit(design, viewport)
    director.set_camera(
      @render.Camera2D(
        viewport,
        center=director.camera().center,
        zoom=f.scale.x,
        zoom_y=f.scale.y,
      ),
    )
    f
  }
  director.set_camera(
    @render.Camera2D(
      gpu.viewport(),
      center=@math.Vec2(design.width / 2.0, design.height / 2.0),
    ),
  )
  ignore(fit())
  gpu.listen(ev => director.post(ev), on_blur=() => director.focus_lost())
  run_frames(dt => {
    ignore(fit()) // before tick: queued pointer positions map through this camera
    let events = director.tick(dt)
    for err in director.take_errors() {
      log("cocos2d.mbt: script error: \{err}")
    }
    if on_frame is Some(f) {
      f(events)
    }
    // Re-fit after tick/on_frame in case the game switched ResolutionPolicy.
    let f = fit()
    let camera = director.camera()
    let cmds = match f.clip {
      Some(size) => {
        let area = @math.Rect(
          camera.center.x - size.width / 2.0,
          camera.center.y - size.height / 2.0,
          size.width,
          size.height,
        )
        let out : Array[@render.DrawCmd] = [
          PushClip(area),
          ..director.draw_commands(),
          PopClip,
        ]
        out
      }
      None => director.draw_commands()
    }
    gpu.submit(@render.batch(cmds, clear~, view=camera.view()))
  })
}
