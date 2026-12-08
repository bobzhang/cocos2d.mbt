///|
/// Runs a game: owns the scene, actions, input, scripts and the game clock,
/// and steps them in a fixed order every frame (`tick`). `E` is the type of
/// events your actions `Emit`.
pub struct Director[E] {
  scene : @scene.Scene
  actions : @scene.Actions[E]
  input : @input.Input
  priv mut camera : @render.Camera2D
  /// Game time in seconds (stops while paused, follows `time_scale`).
  priv mut time : Double
  priv mut delta : Double
  /// Frames ticked so far.
  priv mut frame : Int32
  priv mut time_scale : Double
  priv mut paused : Bool
  priv mut max_dt : Double
  priv scripts : Scripts
  priv queue : Array[@input.InputEvent]
  priv mut focus_lost : Bool
  priv mut in_tick : Bool
}

///|
pub fn[E] Director::new(
  camera : @render.Camera2D,
  scene? : @scene.Scene,
) -> Director[E] {
  {
    scene: scene.unwrap_or(@scene.Scene::new()),
    actions: @scene.Actions::new(),
    input: @input.Input::new(),
    camera,
    time: 0,
    delta: 0,
    frame: 0,
    time_scale: 1,
    paused: false,
    max_dt: 0.1,
    scripts: Scripts::new(),
    queue: [],
    focus_lost: false,
    in_tick: false,
  }
}

///|
/// Game time in seconds.
pub fn[E] Director::time(self : Director[E]) -> Double {
  self.time
}

///|
/// Game time that passed in the current (or last) frame — what a per-frame
/// script multiplies speeds by. 0 while paused.
pub fn[E] Director::delta(self : Director[E]) -> Double {
  self.delta
}

///|
pub fn[E] Director::frame(self : Director[E]) -> Int32 {
  self.frame
}

///|
/// The camera used to render and to map pointer positions to the world.
pub fn[E] Director::camera(self : Director[E]) -> @render.Camera2D {
  self.camera
}

///|
pub fn[E] Director::set_camera(
  self : Director[E],
  c : @render.Camera2D,
) -> Unit {
  self.camera = c
}

///|
/// Game speed: 0.5 is slow motion, 2 is double speed.
pub fn[E] Director::set_time_scale(self : Director[E], k : Double) -> Unit {
  self.time_scale = if k.is_nan() { 1.0 } else { @cmp.maximum(k, 0.0) }
}

///|
pub fn[E] Director::time_scale(self : Director[E]) -> Double {
  self.time_scale
}

///|
/// While paused, actions and scripts stand still but input is still
/// dispatched (so a pause menu works).
pub fn[E] Director::set_paused(self : Director[E], p : Bool) -> Unit {
  self.paused = p
}

///|
pub fn[E] Director::paused(self : Director[E]) -> Bool {
  self.paused
}

///|
/// Longest frame `tick` accepts (default 0.1 s); longer gaps (a debugger, a
/// background tab) are clamped so the game doesn't jump.
pub fn[E] Director::set_max_dt(self : Director[E], dt : Double) -> Unit {
  self.max_dt = if dt.is_nan() { 0.1 } else { @cmp.maximum(dt, 0.0) }
}

///|
/// Queue a platform input event, with positions in **screen** pixels
/// (origin top-left). It's dispatched at the start of the next `tick`.
pub fn[E] Director::post(self : Director[E], ev : @input.InputEvent) -> Unit {
  self.queue.push(ev)
}

///|
/// The window lost focus. At the next `tick`, input queued before this is
/// dropped, pointer gestures are cancelled (claimers get `PointerCancel`)
/// and held keys are released.
pub fn[E] Director::focus_lost(self : Director[E]) -> Unit {
  self.focus_lost = true
  self.queue.clear()
}

///|
/// Advance one frame by `dt` seconds of real time:
///
/// 1. advance the game clock by `dt` (clamped to `0..max_dt`) × `time_scale`
///    — unless paused;
/// 2. dispatch queued input, converted to world space (while paused, only to
///    `while_paused` listeners);
/// 3. unless paused: resume scripts whose waits are over, step actions, then
///    resume scripts whose `play` just finished (same frame);
///    while paused, only unwind cancelled scripts;
/// 4. clear per-frame input state (`pressed` / `released`).
///
/// Returns the events actions emitted this frame.
pub fn[E] Director::tick(
  self : Director[E],
  dt : Double,
) -> Array[(@scene.NodeId, E)] {
  if self.in_tick {
    abort("Director::tick called from inside a tick")
  }
  self.in_tick = true
  self.frame += 1
  let dt = if dt.is_nan() { 0.0 } else { dt.clamp(min=0.0, max=self.max_dt) }
  let gdt = if self.paused { 0.0 } else { dt * self.time_scale }
  self.time += gdt
  self.delta = gdt
  if self.focus_lost {
    self.focus_lost = false
    self.input.focus_lost(self.scene)
  }
  let events = self.queue.copy()
  self.queue.clear()
  for ev in events {
    let world = ev.map_pos(p => self.camera.screen_to_world(p))
    self.input.dispatch(self.scene, world, paused=self.paused)
  }
  let out = if self.paused {
    self.scripts.step(self.scene, CancelOnly)
    []
  } else {
    self.scripts.step(self.scene, All)
    let emitted = self.actions.step(self.scene, gdt)
    self.scene.update(gdt)
    self.scripts.step(self.scene, ActionsOnly)
    emitted
  }
  self.input.end_frame()
  self.in_tick = false
  out
}

///|
/// Draw the scene through the Director's camera.
pub fn[E] Director::render(
  self : Director[E],
  clear~ : @math.Color = @math.black,
) -> @render.RenderPlan {
  self.scene.render(self.camera, clear~)
}

///|
/// Start an async script now; it runs until its first `wait…`.
///
/// With an `owner`, the script is cancelled when that node is destroyed.
/// Errors a script raises are collected (see `take_errors`) instead of
/// stopping the game.
pub fn[E] Director::script(
  self : Director[E],
  owner? : @scene.NodeId,
  body : async () -> Unit,
) -> ScriptId {
  self.scripts.spawn(self.scene, owner, body)
}

///|
/// Cancel a script: at the next tick it unwinds from its current wait,
/// running its `defer` cleanup.
pub fn[E] Director::cancel(self : Director[E], id : ScriptId) -> Unit {
  self.scripts.cancel(id)
}

///|
/// Still running: not finished, not cancelled, its owner (if any) alive.
pub fn[E] Director::is_running(self : Director[E], id : ScriptId) -> Bool {
  !self.scripts.stopped(id, self.scene)
}

///|
/// Shorthand for `actions.run(scene, node, action)`.
pub fn[E] Director::run(
  self : Director[E],
  node : @scene.NodeId,
  action : @action.Action[E],
) -> @scene.ActionId {
  self.actions.run(self.scene, node, action)
}

///|
/// Errors raised by scripts since the last call.
pub fn[E] Director::take_errors(self : Director[E]) -> Array[Error] {
  let errs = self.scripts.errors.copy()
  self.scripts.errors.clear()
  errs
}

///|
/// Wait `seconds` of game time (at least one frame, so `wait(0)` is the
/// same as `next_frame()`). Only valid inside a Director script.
pub async fn[E] Director::wait(self : Director[E], seconds : Double) -> Unit {
  let seconds = if seconds.is_nan() || seconds < 0.0 { 0.0 } else { seconds }
  if seconds == 0.0 {
    return self.next_frame()
  }
  let until = self.time + seconds - 1.0e-9
  self.scripts.wait_until(self.scene, () => self.time >= until)
}

///|
/// Wait until the next frame in which game time advances (so not while
/// paused or at time scale 0).
pub async fn[E] Director::next_frame(self : Director[E]) -> Unit {
  let t = self.time
  let f = self.frame
  self.scripts.wait_until(self.scene, () => self.frame > f && self.time > t)
}

///|
/// Wait until `cond()` holds, checked once per frame.
pub async fn[E] Director::wait_until(
  self : Director[E],
  cond : () -> Bool,
) -> Unit {
  self.scripts.wait_until(self.scene, cond)
}

///|
/// Run `action` on `node` and wait until it finishes (or the node is
/// destroyed, or the action is stopped). If the script is cancelled
/// meanwhile, the action is stopped too.
pub async fn[E] Director::play(
  self : Director[E],
  node : @scene.NodeId,
  action : @action.Action[E],
) -> Unit {
  let id = self.actions.run(self.scene, node, action)
  defer self.actions.stop(id)
  self.scripts.wait_until(
    self.scene,
    () => !self.actions.is_running(id),
    kind=ActionDone,
  )
}
