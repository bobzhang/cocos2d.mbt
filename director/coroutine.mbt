// The only place that touches MoonBit's low-level async intrinsics. They are
// what `moonbitlang/core/async` itself is built on (see
// core/async/internal/coroutine/async_primitive.mbt); we use them to run
// `async` game scripts on the *game* clock instead of wall-clock I/O.
// If the intrinsics change, only this file needs updating.

///|
/// Suspend the current script until `register`'s callback is invoked; the
/// value passed to the callback becomes the result.
async fn[T] suspend(register : ((T) -> Unit) -> Unit) -> T noraise + nocancel = "%async.suspend"

///|
/// Start running an async function now, until its first suspension.
fn start(f : async () -> Unit noraise + nocancel) -> Unit = "%async.run"

///|
/// Unwind the current script with the compiler's cancellation signal: it
/// propagates like an error, runs `defer`, and can't be caught by `catch`.
async fn[X] raise_cancellation() -> X noraise = "%async.raise_cancellation_signal"

///|
/// Run `f`, turning cancellation into a call to `handler`.
async fn[X] capture_cancellation(
  f : async () -> X,
  handler~ : async () -> X nocancel,
) -> X nocancel = "%async.capture_cancellation"
