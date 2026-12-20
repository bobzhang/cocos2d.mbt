///|
/// Low-level primitives (same intrinsics core/async is built on).
fn[T] suspend(f : ((T) -> Unit, (Error) -> Unit) -> Unit) -> T raise = "%async.suspend"

///|
fn run(f : async () -> Unit noraise) -> Unit = "%async.run"

///|
/// A frame-driven scheduler: scripts suspend until N frames / seconds pass.
pub struct Director {
  priv mut time : Double
  priv waiting : Array[(Double, () -> Unit)]
  log : Array[String]
}

///|
pub fn Director::Director() -> Director {
  { time: 0, waiting: [], log: [] }
}

///|
pub async fn Director::wait(self : Director, secs : Double) -> Unit {
  let wake = self.time + secs
  suspend((ok, _err) => self.waiting.push((wake, () => ok(()))))
}

///|
pub fn Director::script(self : Director, f : async () -> Unit) -> Unit {
  run(() => f() catch { e => self.log.push("script error: \{e}") })
}

///|
pub fn Director::step(self : Director, dt : Double) -> Unit {
  self.time += dt
  let ready = self.waiting.filter(w => w.0 <= self.time)
  self.waiting.retain(w => w.0 > self.time)
  for w in ready {
    (w.1)()
  }
}
