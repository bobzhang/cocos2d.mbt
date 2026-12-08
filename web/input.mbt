///|
/// Map a DOM keyboard event to an engine `Key`. Uses the *physical* key
/// (`KeyboardEvent.code`) where it can, so the key that goes down is the key
/// that comes up (with `key`, Shift+1 goes down as `!` and may come up as `1`);
/// layout-specific characters fall back to `key`.
fn key_of(code : String, name : String) -> @input.Key {
  match code {
    "ArrowLeft" => Left
    "ArrowRight" => Right
    "ArrowUp" => Up
    "ArrowDown" => Down
    "Space" => Space
    "Enter" | "NumpadEnter" => Enter
    "Escape" => Escape
    "Tab" => Tab
    "Backspace" => Backspace
    "ShiftLeft" | "ShiftRight" => Shift
    "ControlLeft" | "ControlRight" | "MetaLeft" | "MetaRight" => Control
    "AltLeft" | "AltRight" => Alt
    [.. "Key", c] => Char(c.to_ascii_lowercase()) // KeyA … KeyZ
    [.. "Digit", c] | [.. "Numpad", c] if c.is_ascii_digit() => Char(c)
    _ =>
      match name {
        [c] => Char(c.to_ascii_lowercase())
        _ => Other(if code.is_empty() { name } else { code })
      }
  }
}

///|
/// Deliver the page's input to `on_event`, positions in **screen** pixels
/// (CSS px, origin at the canvas's top-left) — pass them to
/// `Director::post`. `on_blur` runs when the window loses focus: call
/// `Director::focus_lost` so drags are cancelled and keys released.
pub fn WebGpu::listen(
  self : WebGpu,
  on_event : (@input.InputEvent) -> Unit,
  on_blur? : () -> Unit,
) -> Unit {
  js_listen(
    self.gl,
    (kind, id, x, y) => {
      let pos = @math.Vec2(x, y)
      on_event(
        match kind {
          0 => PointerDown(id~, pos~)
          1 => PointerMove(id~, pos~)
          2 => PointerUp(id~, pos~)
          3 => PointerCancel(id~)
          _ => PointerHover(id~, pos~)
        },
      )
    },
    (dx, dy, x, y) => {
      on_event(Wheel(delta=@math.Vec2(dx, dy), pos=@math.Vec2(x, y)))
    },
    (down, repeat, code, name) => {
      let k = key_of(code, name)
      on_event(if down { KeyDown(k, repeat~) } else { KeyUp(k) })
    },
    () => if on_blur is Some(f) { f() },
  )
}
