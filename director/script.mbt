///|
/// Identifies a running script, for `Director::cancel`.
#derive(Eq, Hash, Debug)
pub struct ScriptId(Int32)

///|
/// How a waiting script is woken up.
priv enum Wake {
  Go
  Stop
}

///|
/// What a waiter waits for: the post-action pass of a frame only wakes
/// `ActionDone` waiters (so nothing else resumes twice in one frame).
priv enum WaitKind {
  General
  ActionDone
}

///|
/// Which waiters a `step` may wake.
priv enum StepMode {
  All
  ActionsOnly
  CancelOnly
}

///|
/// A suspended script and the condition it's waiting for.
priv struct Waiter {
  script : ScriptId
  kind : WaitKind
  ready : () -> Bool
  wake_up : (Wake) -> Unit
}

///|
priv struct ScriptInfo {
  /// The scene slot that owns this script (`None` for unowned/global scripts).
  scene_id : Int32?
  owner : @scene.NodeId?
  mut cancelled : Bool
}

///|
/// Runs async scripts on the game clock. Scripts only resume inside
/// `step`, so pausing or slowing the Director pauses or slows them too.
///
/// Node-owned scripts (`owner = Some(n)`) belong to the scene that was active
/// when they were started: they are suspended while that scene is covered by
/// `push_scene` and cancelled when the node is destroyed or the scene is
/// replaced/popped. Unowned scripts (`owner = None`) are Director-global and
/// keep running across scene switches until they finish or are cancelled.
priv struct Scripts {
  waiters : Array[Waiter]
  info : Map[ScriptId, ScriptInfo]
  errors : Array[Error]
  mut next : Int32
  // The script currently running (set while it runs until it suspends).
  mut current : ScriptId?
}

///|
fn Scripts::Scripts() -> Scripts {
  { waiters: [], info: Map([]), errors: [], next: 0, current: None, }
}

///|
/// Which scene slot owns the currently executing script, if any.
fn Scripts::current_scene_id(self : Scripts) -> Int32? {
  match self.current {
    Some(id) =>
      match self.info.get(id) {
        Some(info) => info.scene_id
        None => None
      }
    None => None
  }
}

///|
/// Should script `id` stop (cancelled, finished, its owning scene was
/// discarded, or its owner node is gone)?
fn Scripts::stopped(
  self : Scripts,
  id : ScriptId,
  lookup_scene : (Int32) -> @scene.Scene?,
) -> Bool {
  match self.info.get(id) {
    Some(info) => {
      if info.cancelled {
        return true
      }
      match (info.scene_id, info.owner) {
        (Some(sid), Some(n)) =>
          match lookup_scene(sid) {
            Some(scene) => !scene.is_alive(n)
            None => true
          }
        (Some(sid), None) => lookup_scene(sid) is None
        _ => false
      }
    }
    None => true
  }
}

///|
fn Scripts::spawn(
  self : Scripts,
  scene_id : Int32,
  scene : @scene.Scene,
  owner : @scene.NodeId?,
  body : async () -> Unit,
) -> ScriptId {
  let id = ScriptId(self.next)
  self.next += 1
  if owner is Some(n) && !scene.is_alive(n) {
    return id // owner already gone: never runs
  }
  // Node-owned scripts are bound to the active scene slot; unowned scripts are
  // Director-global (`scene_id = None`).
  let bound_scene = if owner is Some(_) { Some(scene_id) } else { None }
  self.info[id] = { scene_id: bound_scene, owner, cancelled: false, }
  let outer = self.current
  self.current = Some(id)
  start(() => {
    // Cancellation (see `wait_until`) ends the script quietly; other errors
    // are collected for `Director::take_errors`.
    try capture_cancellation(body, handler=() => ()) catch {
      err => self.errors.push(err)
    } noraise {
      _ => ()
    }
    self.info.remove(id)
  })
  self.current = outer
  id
}

///|
/// Suspend the calling script until `ready()` holds at a `step`. If the
/// script is (or gets) cancelled, it unwinds from here with the cancellation
/// signal, running its `defer` blocks.
async fn Scripts::wait_until(
  self : Scripts,
  lookup_scene : (Int32) -> @scene.Scene?,
  ready : () -> Bool,
  kind~ : WaitKind = General,
) -> Unit {
  guard self.current is Some(me) else {
    abort("Director wait functions can only be called from a Director script")
  }
  if self.stopped(me, lookup_scene) {
    raise_cancellation() // cancelled while running (e.g. by itself)
  }
  let wake = suspend(wake_up => {
    self.waiters.push({ script: me, kind, ready, wake_up, })
  })
  // Resumed from `step`, which set `current` back to us.
  if wake is Stop {
    raise_cancellation()
  }
}

///|
/// Resume waiting scripts whose condition holds (only for unowned scripts and
/// scripts owned by `active_scene_id`), and unwind cancelled ones. Scripts of
/// covered scenes stay queued in `self.waiters` until their scene returns to
/// the top of the stack.
fn Scripts::step(
  self : Scripts,
  active_scene_id : Int32,
  lookup_scene : (Int32) -> @scene.Scene?,
  mode : StepMode,
) -> Unit {
  let batch = self.waiters.copy()
  self.waiters.clear()
  for w in batch {
    let wake = if self.stopped(w.script, lookup_scene) {
      Some(Stop)
    } else {
      let active = match self.info.get(w.script) {
        Some(info) =>
          match info.scene_id {
            None => true // unowned/global script runs across all scenes
            Some(sid) => sid == active_scene_id
          }
        None => false
      }
      let eligible = active &&
        (match (mode, w.kind) {
          (All, _) | (ActionsOnly, ActionDone) => true
          _ => false
        })
      if eligible && (w.ready)() {
        // `ready()` is user code: it may have cancelled the script.
        Some(if self.stopped(w.script, lookup_scene) { Stop } else { Go })
      } else {
        None
      }
    }
    match wake {
      Some(how) => {
        let outer = self.current
        self.current = Some(w.script)
        (w.wake_up)(how)
        self.current = outer
      }
      None => self.waiters.push(w)
    }
  }
}

///|
fn Scripts::cancel(self : Scripts, id : ScriptId) -> Unit {
  if self.info.get(id) is Some(info) {
    info.cancelled = true
  }
}

///|
/// Cancel every script owned by nodes of `scene_id`.
fn Scripts::cancel_scene(self : Scripts, scene_id : Int32) -> Unit {
  for _, info in self.info {
    if info.scene_id == Some(scene_id) {
      info.cancelled = true
    }
  }
}
