///|
/// Identifies a registered fixed-update system, for
/// `Director::remove_fixed_system`.
#derive(Eq, Hash, Debug)
pub struct FixedSystemId(Int32)

///|
priv struct FixedSystem {
  id : FixedSystemId
  run : (Double) -> Unit
  mut removed : Bool
}

///|
/// Per-scene state owned by one entry on the `Director` stack.
priv struct SceneSlot[E] {
  id : Int32
  scene : @scene.Scene
  actions : @scene.Actions[E]
  input : @input.Input
  fixed_systems : Array[FixedSystem]
  /// Game time elapsed while this scene has been active (pauses when covered).
  mut time : Double
  /// Frames ticked while this scene has been active.
  mut frame : Int32
}

///|
priv enum PendingSceneOp {
  Replace(@scene.Scene, Transition?, (() -> Unit)?)
  Push(@scene.Scene, Transition?, (() -> Unit)?)
  Pop(Transition?)
}

///|
/// Runs a game: owns the scene stack, per-scene actions & input, async
/// scripts, fixed-timestep simulation systems, scene transitions, and the game
/// clock, stepping them in a fixed order every frame (`tick`). `E` is the type
/// of events your actions `Emit`.
pub struct Director[E] {
  /// The currently active scene (top of the scene stack). Updated when scenes
  /// are replaced, pushed, or popped.
  mut scene : @scene.Scene
  /// Actions belonging to the active scene.
  mut actions : @scene.Actions[E]
  /// Input dispatcher/polling state belonging to the active scene.
  mut input : @input.Input
  priv stack : Array[SceneSlot[E]]
  priv mut next_scene_id : Int32
  priv pending_scenes : Array[PendingSceneOp]
  priv mut transition : ActiveTransition[E]?
  priv mut camera : @render.Camera2D
  priv mut policy : @math.ResolutionPolicy
  priv mut design_size : @math.Size?
  /// Game time in seconds (stops while paused, follows `time_scale`).
  priv mut time : Double
  priv mut delta : Double
  /// Frames ticked so far.
  priv mut frame : Int32
  priv mut time_scale : Double
  priv mut paused : Bool
  priv mut max_dt : Double
  priv mut fixed_step : Double
  priv mut max_fixed_steps : Int32
  priv mut fixed_accum : Double
  priv global_fixed : Array[FixedSystem]
  priv mut next_fixed_id : Int32
  priv scripts : Scripts
  priv queue : Array[@input.InputEvent]
  priv mut focus_lost : Bool
  priv mut in_tick : Bool
}

///|
fn[E] SceneSlot::new(id : Int32, scene : @scene.Scene) -> SceneSlot[E] {
  {
    id,
    scene,
    actions: @scene.Actions::new(),
    input: @input.Input::new(),
    fixed_systems: [],
    time: 0.0,
    frame: 0,
  }
}

///|
pub fn[E] Director::new(
  camera : @render.Camera2D,
  scene? : @scene.Scene,
) -> Director[E] {
  let initial_scene = scene.unwrap_or(@scene.Scene::new())
  let slot : SceneSlot[E] = SceneSlot::new(0, initial_scene)
  {
    scene: slot.scene,
    actions: slot.actions,
    input: slot.input,
    stack: [slot],
    next_scene_id: 1,
    pending_scenes: [],
    transition: None,
    camera,
    policy: ShowAll,
    design_size: None,
    time: 0,
    delta: 0,
    frame: 0,
    time_scale: 1,
    paused: false,
    max_dt: 0.1,
    fixed_step: 1.0 / 60.0,
    max_fixed_steps: 8,
    fixed_accum: 0.0,
    global_fixed: [],
    next_fixed_id: 0,
    scripts: Scripts::new(),
    queue: [],
    focus_lost: false,
    in_tick: false,
  }
}

///|
fn[E] Director::active_slot(self : Director[E]) -> SceneSlot[E] {
  self.stack[self.stack.length() - 1]
}

///|
fn[E] Director::sync_active(self : Director[E]) -> Unit {
  let top = self.active_slot()
  self.scene = top.scene
  self.actions = top.actions
  self.input = top.input
}

///|
fn[E] Director::find_slot(self : Director[E], id : Int32) -> SceneSlot[E]? {
  for s in self.stack {
    if s.id == id {
      return Some(s)
    }
  }
  None
}

///|
fn[E] Director::lookup_scene(self : Director[E], id : Int32) -> @scene.Scene? {
  self.find_slot(id).map(s => s.scene)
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
/// Number of scenes currently on the scene stack (always at least 1).
pub fn[E] Director::scene_depth(self : Director[E]) -> Int32 {
  self.stack.length()
}

///|
/// Whether a visual scene transition is currently running.
pub fn[E] Director::in_transition(self : Director[E]) -> Bool {
  self.transition is Some(_)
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
/// The active resolution policy (used by `run_game` and transition framing).
pub fn[E] Director::resolution_policy(
  self : Director[E],
) -> @math.ResolutionPolicy {
  self.policy
}

///|
/// Change the resolution policy at runtime. `run_game` applies it on the next
/// frame.
pub fn[E] Director::set_resolution_policy(
  self : Director[E],
  policy : @math.ResolutionPolicy,
) -> Unit {
  self.policy = policy
}

///|
/// Optional logical design size, set by `run_game` so transitions frame to the
/// letterboxed design area under `ShowAll`.
pub fn[E] Director::set_design_size(
  self : Director[E],
  size : @math.Size?,
) -> Unit {
  self.design_size = size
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
/// While paused, actions, fixed systems, transitions, and scripts stand still
/// but input is still dispatched (so a pause menu works).
pub fn[E] Director::set_paused(self : Director[E], p : Bool) -> Unit {
  if p && !self.paused {
    self.input.cancel_claims(self.scene, only_unpaused=true)
  }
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
/// Configure the fixed-timestep simulation clock: `step` seconds per fixed
/// update (default `1.0 / 60.0`; pass `0.0` to disable), capped at `max_steps`
/// sub-steps per frame (default `8`) to prevent spiral-of-death lag.
pub fn[E] Director::set_fixed_step(
  self : Director[E],
  step : Double,
  max_steps? : Int32,
) -> Unit {
  if step.is_nan() || step <= 0.0 {
    self.fixed_step = 0.0
    self.fixed_accum = 0.0
  } else {
    self.fixed_step = step
  }
  if max_steps is Some(m) {
    self.max_fixed_steps = @cmp.maximum(m, 1)
  }
}

///|
/// Current fixed timestep in seconds (`0.0` if disabled).
pub fn[E] Director::fixed_step(self : Director[E]) -> Double {
  self.fixed_step
}

///|
/// Maximum number of fixed updates executed in a single `tick`.
pub fn[E] Director::max_fixed_steps(self : Director[E]) -> Int32 {
  self.max_fixed_steps
}

///|
/// Interpolation factor in `0.0..1.0`: fraction of a fixed step remaining in
/// the accumulator after the latest `tick`, for smoothly interpolating render
/// state between the previous and current fixed simulation states.
pub fn[E] Director::fixed_alpha(self : Director[E]) -> Double {
  if self.fixed_step <= 0.0 {
    0.0
  } else {
    (self.fixed_accum / self.fixed_step).clamp(min=0.0, max=1.0)
  }
}

///|
/// Register a callback invoked once per fixed simulation step (`dt == fixed_step`).
///
/// By default (`global=false`), the system belongs to the **currently active**
/// scene: it is suspended while that scene is covered by `push_scene` and
/// discarded when the scene is replaced or popped. To register a system for an
/// incoming scene, call this inside the `on_enter` callback of `replace_scene`
/// or `push_scene`. Pass `global=true` to run across all scenes.
pub fn[E] Director::add_fixed_system(
  self : Director[E],
  run : (Double) -> Unit,
  global~ : Bool = false,
) -> FixedSystemId {
  let id = FixedSystemId(self.next_fixed_id)
  self.next_fixed_id += 1
  let entry : FixedSystem = { id, run, removed: false, }
  if global {
    self.global_fixed.push(entry)
  } else {
    self.active_slot().fixed_systems.push(entry)
  }
  id
}

///|
/// Unregister a fixed-update system. Safe to call from inside a fixed system.
pub fn[E] Director::remove_fixed_system(
  self : Director[E],
  id : FixedSystemId,
) -> Unit {
  for s in self.global_fixed {
    if s.id == id {
      s.removed = true
    }
  }
  for slot in self.stack {
    for s in slot.fixed_systems {
      if s.id == id {
        s.removed = true
      }
    }
  }
}

///|
fn[E] Director::run_fixed_systems(self : Director[E], step : Double) -> Unit {
  let globals = self.global_fixed.copy()
  for s in globals {
    if !s.removed {
      (s.run)(step)
    }
  }
  self.global_fixed.retain(s => !s.removed)
  let top = self.active_slot()
  let locals = top.fixed_systems.copy()
  for s in locals {
    if !s.removed {
      (s.run)(step)
    }
  }
  top.fixed_systems.retain(s => !s.removed)
}

///|
/// Queue replacing the active (top) scene with `scene`, applied deferred at
/// the end of `tick`. Scripts owned by nodes of the replaced scene are
/// cancelled, and its behaviors receive `on_exit` (immediately before
/// `on_enter` if there is no transition, or when the transition finishes).
/// `on_enter`, if given, runs once `scene` becomes active (`d.scene`,
/// `d.actions`, `d.input` point to it — register listeners, scripts, actions,
/// and fixed systems for `scene` here).
pub fn[E] Director::replace_scene(
  self : Director[E],
  scene : @scene.Scene,
  transition? : Transition,
  on_enter? : () -> Unit,
) -> Unit {
  self.pending_scenes.push(Replace(scene, transition, on_enter))
}

///|
/// Queue pushing `scene` on top of the scene stack, applied deferred at the
/// end of `tick`. The covered scene is suspended (its scripts, actions,
/// behaviors, and fixed systems pause until `pop_scene` uncovers it).
/// `on_enter`, if given, runs once `scene` becomes active (`d.scene`,
/// `d.actions`, `d.input` point to it — register listeners, scripts, actions,
/// and fixed systems for `scene` here).
pub fn[E] Director::push_scene(
  self : Director[E],
  scene : @scene.Scene,
  transition? : Transition,
  on_enter? : () -> Unit,
) -> Unit {
  self.pending_scenes.push(Push(scene, transition, on_enter))
}

///|
/// Queue popping the active scene off the stack and resuming the scene beneath
/// it, applied deferred at the end of `tick`. Does nothing if only one scene is
/// on the stack.
pub fn[E] Director::pop_scene(
  self : Director[E],
  transition? : Transition,
) -> Unit {
  self.pending_scenes.push(Pop(transition))
}

///|
fn[E] Director::finish_transition(self : Director[E]) -> Unit {
  if self.transition is Some(tr) {
    self.transition = None
    if tr.discard_outgoing {
      tr.outgoing.scene.exit()
    }
  }
}

///|
fn[E] Director::apply_scene_ops(self : Director[E]) -> Unit {
  if self.pending_scenes.is_empty() {
    return
  }
  let ops = self.pending_scenes.copy()
  self.pending_scenes.clear()
  for op in ops {
    match op {
      Replace(next_scene, transition, on_enter) => {
        self.finish_transition()
        guard self.stack.pop() is Some(outgoing) else { continue }
        outgoing.input.focus_lost(outgoing.scene)
        self.scripts.cancel_scene(outgoing.id)
        let id = self.next_scene_id
        self.next_scene_id += 1
        self.stack.push(SceneSlot::new(id, next_scene))
        self.sync_active()
        self.fixed_accum = 0.0
        // Unwind cancelled scripts of the outgoing scene immediately.
        self.scripts.step(
          self.active_slot().id,
          sid => self.lookup_scene(sid),
          CancelOnly,
        )
        let has_tr = match transition {
          Some(tr) if tr.duration() > 0.0 => {
            self.transition = Some({
              kind: tr,
              duration: tr.duration(),
              elapsed: 0.0,
              outgoing,
              discard_outgoing: true,
            })
            true
          }
          _ => {
            // Instant replace: exit outgoing scene before entering the new one.
            outgoing.scene.exit()
            false
          }
        }
        ignore(has_tr)
        if on_enter is Some(f) {
          f()
        }
      }
      Push(next_scene, transition, on_enter) => {
        self.finish_transition()
        let covered = self.active_slot()
        covered.input.focus_lost(covered.scene)
        let id = self.next_scene_id
        self.next_scene_id += 1
        self.stack.push(SceneSlot::new(id, next_scene))
        self.sync_active()
        self.fixed_accum = 0.0
        if on_enter is Some(f) {
          f()
        }
        match transition {
          Some(tr) if tr.duration() > 0.0 =>
            self.transition = Some({
              kind: tr,
              duration: tr.duration(),
              elapsed: 0.0,
              outgoing: covered,
              discard_outgoing: false,
            })
          _ => ()
        }
      }
      Pop(transition) => {
        if self.stack.length() <= 1 {
          continue
        }
        self.finish_transition()
        guard self.stack.pop() is Some(outgoing) else { continue }
        outgoing.input.focus_lost(outgoing.scene)
        self.scripts.cancel_scene(outgoing.id)
        self.sync_active()
        self.fixed_accum = 0.0
        self.scripts.step(
          self.active_slot().id,
          sid => self.lookup_scene(sid),
          CancelOnly,
        )
        match transition {
          Some(tr) if tr.duration() > 0.0 =>
            self.transition = Some({
              kind: tr,
              duration: tr.duration(),
              elapsed: 0.0,
              outgoing,
              discard_outgoing: true,
            })
          _ => outgoing.scene.exit()
        }
      }
    }
  }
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
///    `while_paused` listeners — including during transitions; while unpaused
///    during a scene transition, queued events are discarded rather than
///    deferred);
/// 3. unless paused:
///    - step registered fixed-update systems via the accumulator (capped at
///      `max_fixed_steps` per frame);
///    - resume scripts whose waits are over;
///    - step actions;
///    - update scene behaviors and animated custom visuals;
///    - resume scripts whose `play` just finished (same frame);
///    while paused, only unwind cancelled scripts;
/// 4. clear per-frame input state (`pressed` / `released`);
/// 5. advance any active transition on clamped real `dt` (so pausing or
///    `time_scale == 0` can never deadlock a transition) and apply deferred
///    scene switches (`replace_scene` / `push_scene` / `pop_scene`).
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
  let top = self.active_slot()
  top.frame += 1
  top.time += gdt
  if self.focus_lost {
    self.focus_lost = false
    self.input.focus_lost(self.scene)
  }
  let events = self.queue.copy()
  self.queue.clear()
  if self.transition is None || self.paused {
    for ev in events {
      let world = ev.map_pos(p => self.camera.screen_to_world(p))
      self.input.dispatch(self.scene, world, paused=self.paused)
    }
  }
  let active_id = top.id
  let out = if self.paused {
    self.scripts.step(active_id, sid => self.lookup_scene(sid), CancelOnly)
    []
  } else {
    if self.fixed_step > 0.0 {
      self.fixed_accum += gdt
      let mut steps : Int32 = 0
      while self.fixed_accum + 1.0e-9 >= self.fixed_step &&
            steps < self.max_fixed_steps {
        self.fixed_accum = @cmp.maximum(0.0, self.fixed_accum - self.fixed_step)
        steps += 1
        self.run_fixed_systems(self.fixed_step)
      }
      if steps >= self.max_fixed_steps &&
        self.fixed_accum + 1.0e-9 >= self.fixed_step {
        self.fixed_accum = 0.0
      }
    }
    self.scripts.step(active_id, sid => self.lookup_scene(sid), All)
    let emitted = self.actions.step(self.scene, gdt)
    self.scene.update(gdt)
    self.scripts.step(active_id, sid => self.lookup_scene(sid), ActionsOnly)
    emitted
  }
  self.input.end_frame()
  if self.transition is Some(tr) {
    tr.elapsed += dt
    if tr.elapsed + 1.0e-9 >= tr.duration {
      self.finish_transition()
    }
  }
  self.apply_scene_ops()
  self.in_tick = false
  out
}

///|
fn[E] Director::transition_area(self : Director[E]) -> @math.Rect {
  match self.design_size {
    Some(design) =>
      match self.policy.fit(design, self.camera.viewport).clip {
        Some(size) =>
          @math.Rect(
            self.camera.center.x - size.width / 2.0,
            self.camera.center.y - size.height / 2.0,
            size.width,
            size.height,
          )
        None => self.camera.visible_rect()
      }
    None => self.camera.visible_rect()
  }
}

///|
/// Draw commands for the current frame, composing both scenes cleanly during an
/// active transition. Used by `Director::render` and platform `run_game` loops.
pub fn[E] Director::draw_commands(self : Director[E]) -> Array[@render.DrawCmd] {
  match self.transition {
    Some(tr) => {
      let t = if tr.duration > 0.0 { tr.elapsed / tr.duration } else { 1.0 }
      compose_transition(
        tr.kind,
        t,
        self.transition_area(),
        self.camera.visible_rect(),
        tr.outgoing.scene,
        self.scene,
      )
    }
    None => self.scene.draw_commands(visible=self.camera.visible_rect())
  }
}

///|
/// Draw the active scene (or current transition) through the Director's camera.
pub fn[E] Director::render(
  self : Director[E],
  clear~ : @math.Color = @math.black,
) -> @render.RenderPlan {
  @render.batch(self.draw_commands(), clear~, view=self.camera.view())
}

///|
/// Start an async script now; it runs until its first `wait…`.
///
/// With an `owner` (which must belong to the **currently active** scene; use
/// `on_enter` when starting scripts for an incoming scene), the script belongs
/// to the active scene: it is cancelled when that node is destroyed or the
/// scene is replaced/popped, and suspended while the scene is covered by
/// `push_scene`. (Pass `owner=d.scene.root()` for a scene-wide script.)
/// Without an `owner`, the script is Director-global and keeps running across
/// scene switches until it finishes or is cancelled.
///
/// Errors a script raises are collected (see `take_errors`) instead of
/// stopping the game.
pub fn[E] Director::script(
  self : Director[E],
  owner? : @scene.NodeId,
  body : async () -> Unit,
) -> ScriptId {
  self.scripts.spawn(self.active_slot().id, self.scene, owner, body)
}

///|
/// Cancel a script: at the next tick it unwinds from its current wait,
/// running its `defer` cleanup.
pub fn[E] Director::cancel(self : Director[E], id : ScriptId) -> Unit {
  self.scripts.cancel(id)
}

///|
/// Still running: not finished, not cancelled, its owning scene still on the
/// stack and its owner node (if any) alive.
pub fn[E] Director::is_running(self : Director[E], id : ScriptId) -> Bool {
  !self.scripts.stopped(id, sid => self.lookup_scene(sid))
}

///|
/// Shorthand for `actions.run(scene, node, action)` on the **currently active**
/// scene (use `on_enter` to start actions on an incoming scene).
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
/// same as `next_frame()`). Scene-owned scripts wait on their scene's clock
/// (pausing while covered); unowned scripts wait on the Director's clock.
/// Only valid inside a Director script.
pub async fn[E] Director::wait(self : Director[E], seconds : Double) -> Unit {
  let seconds = if seconds.is_nan() || seconds < 0.0 { 0.0 } else { seconds }
  if seconds == 0.0 {
    return self.next_frame()
  }
  match self.scripts.current_scene_id().bind(sid => self.find_slot(sid)) {
    Some(slot) => {
      let until = slot.time + seconds - 1.0e-9
      self.scripts.wait_until(sid => self.lookup_scene(sid), () => {
        slot.time >= until
      })
    }
    None => {
      let until = self.time + seconds - 1.0e-9
      self.scripts.wait_until(sid => self.lookup_scene(sid), () => {
        self.time >= until
      })
    }
  }
}

///|
/// Wait until the next frame in which game time advances (so not while
/// paused or at time scale 0).
pub async fn[E] Director::next_frame(self : Director[E]) -> Unit {
  match self.scripts.current_scene_id().bind(sid => self.find_slot(sid)) {
    Some(slot) => {
      let t = slot.time
      let f = slot.frame
      self.scripts.wait_until(sid => self.lookup_scene(sid), () => {
        slot.frame > f && slot.time > t
      })
    }
    None => {
      let t = self.time
      let f = self.frame
      self.scripts.wait_until(sid => self.lookup_scene(sid), () => {
        self.frame > f && self.time > t
      })
    }
  }
}

///|
/// Wait until `cond()` holds, checked once per frame.
pub async fn[E] Director::wait_until(
  self : Director[E],
  cond : () -> Bool,
) -> Unit {
  self.scripts.wait_until(sid => self.lookup_scene(sid), cond)
}

///|
/// Run `action` on `node` and wait until it finishes (or the node is
/// destroyed, the action is stopped, or the target scene is replaced/popped).
/// If the script is cancelled meanwhile, the action is stopped too.
pub async fn[E] Director::play(
  self : Director[E],
  node : @scene.NodeId,
  action : @action.Action[E],
) -> Unit {
  let (target_slot_id, target_scene, target_actions) = match
    self.scripts.current_scene_id().bind(sid => self.find_slot(sid)) {
    Some(slot) => (slot.id, slot.scene, slot.actions)
    None => {
      let top = self.active_slot()
      (top.id, top.scene, top.actions)
    }
  }
  let id = target_actions.run(target_scene, node, action)
  defer target_actions.stop(id)
  self.scripts.wait_until(
    sid => self.lookup_scene(sid),
    () => {
      !target_actions.is_running(id) || self.find_slot(target_slot_id) is None
    },
    kind=ActionDone,
  )
}
