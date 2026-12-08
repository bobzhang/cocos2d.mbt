///|
/// Call `on_frame(dt)` before every browser repaint (`requestAnimationFrame`),
/// with `dt` in seconds since the previous frame (0 for the first).
pub fn run_frames(on_frame : (Double) -> Unit) -> Unit {
  js_request_frames(on_frame)
}

///|
/// Log to the browser console.
pub fn log(msg : String) -> Unit {
  js_log(msg)
}

///|
/// Download a text file (a map, an atlas description, a font descriptor…)
/// and call `on_done` with its contents, or `on_error` with a message.
pub fn fetch_text(
  url : String,
  on_done : (String) -> Unit,
  on_error? : (String) -> Unit,
) -> Unit {
  js_fetch_text(url, on_done, msg => {
    match on_error {
      Some(f) => f(msg)
      None => js_log(msg)
    }
  })
}
