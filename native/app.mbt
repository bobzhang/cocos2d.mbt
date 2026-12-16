///|
/// Run a `Director` in a desktop window: forwards input, keeps the camera
/// fitted to `design` using `policy` (default `ShowAll` letterbox; change live
/// via `director.set_resolution_policy`), ticks every frame and draws. Same
/// contract as the browser's `run_game`; returns when the window closes (on
/// macOS it may not return at all, so don't put code after it).
pub fn[E] run_game(
  gpu : NativeGpu,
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
  let on_init = () => {
    gpu.flush()
    ignore(fit())
  }
  let on_frame_cb = (dt : Double) => {
    ignore(fit())
    let events = director.tick(dt)
    for err in director.take_errors() {
      log("cocos2d.mbt: script error: \{err}")
    }
    if on_frame is Some(f) {
      f(events)
    }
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
  }
  let on_event = (
    kind : Int32,
    id : Int32,
    x : Double,
    y : Double,
    key : Int32,
    extra : Int32,
  ) => {
    let pos = @math.Vec2(x, y)
    match kind {
      0 => director.post(PointerDown(id~, pos~))
      1 => director.post(PointerMove(id~, pos~))
      2 => director.post(PointerUp(id~, pos~))
      3 => director.post(PointerCancel(id~))
      4 => director.post(PointerHover(id~, pos~))
      5 =>
        director.post(
          Wheel(
            delta=@math.Vec2(
              key.to_double() / 1000.0,
              extra.to_double() / 1000.0,
            ),
            pos~,
          ),
        )
      6 => director.post(KeyDown(key_of(key), repeat=extra != 0))
      7 => director.post(KeyUp(key_of(key)))
      _ => director.focus_lost()
    }
  }
  cc_run(
    gpu.width,
    gpu.height,
    c_string(gpu.title),
    f => f(),
    on_init,
    (f, dt) => f(dt),
    on_frame_cb,
    (f, kind, id, x, y, key, extra) => f(kind, id, x, y, key, extra),
    on_event,
  )
}
