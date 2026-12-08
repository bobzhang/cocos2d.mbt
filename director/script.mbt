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
  owner : @scene.NodeId?
  mut cancelled : Bool
}

///|
/// Runs async scripts on the game clock. Scripts only resume inside
/// `step`, so pausing or slowing the Director pauses or slows them too.
priv struct Scripts {
  waiters : Array[Waiter]
  info : Map[ScriptId, ScriptInfo]
  errors : Array[Error]
  mut next : Int32
  // The script currently running (set while it runs until it suspends).
  mut current : ScriptId?
}

///|
fn Scripts::new() -> Scripts {
  { waiters: [], info: Map([]), errors: [], next: 0, current: None, }
}

///|
/// Should script `id` stop (cancelled, finished, or its owner is gone)?
fn Scripts::stopped(
  self : Scripts,
  id : ScriptId,
  scene : @scene.Scene,
) -> Bool {
  match self.info.get(id) {
    Some(info) =>
      info.cancelled || (info.owner is Some(n) && !scene.is_alive(n))
    None => true
  }
}

///|
fn Scripts::spawn(
  self : Scripts,
  scene : @scene.Scene,
  owner : @scene.NodeId?,
  body : async () -> Unit,
) -> ScriptId {
  let id = ScriptId(self.next)
  self.next += 1
  if owner is Some(n) && !scene.is_alive(n) {
    return id // owner already gone: never runs
  }
  self.info[id] = { owner, cancelled: false, }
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
  scene : @scene.Scene,
  ready : () -> Bool,
  kind~ : WaitKind = General,
) -> Unit {
  guard self.current is Some(me) else {
    abort("Director wait functions can only be called from a Director script")
  }
  if self.stopped(me, scene) {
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
/// Resume waiting scripts whose condition holds, and unwind cancelled ones.
/// Scripts that start waiting during this step are checked at the next one.
fn Scripts::step(self : Scripts, scene : @scene.Scene, mode : StepMode) -> Unit {
  let batch = self.waiters.copy()
  self.waiters.clear()
  for w in batch {
    let wake = if self.stopped(w.script, scene) {
      Some(Stop)
    } else {
      let eligible = match (mode, w.kind) {
        (All, _) | (ActionsOnly, ActionDone) => true
        _ => false
      }
      if eligible && (w.ready)() {
        // `ready()` is user code: it may have cancelled the script.
        Some(if self.stopped(w.script, scene) { Stop } else { Go })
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
