///|
/// sokol_app key codes (GLFW-compatible) → engine keys.
fn key_of(code : Int32) -> @input.Key {
  match code {
    263 => Left
    262 => Right
    265 => Up
    264 => Down
    32 => Space
    257 | 335 => Enter // ENTER, KP_ENTER
    256 => Escape
    258 => Tab
    259 => Backspace
    340 | 344 => Shift
    341 | 345 | 343 | 347 => Control // CONTROL, SUPER (⌘ on macOS)
    342 | 346 => Alt
    // Letters and digits: lower-case characters, like the web backend.
    c if c >= 65 && c <= 90 => Char(Int32::unsafe_to_char(c + 32))
    c if c >= 48 && c <= 57 => Char(Int32::unsafe_to_char(c))
    c if c >= 320 && c <= 329 => Char(Int32::unsafe_to_char(c - 320 + 48)) // keypad digits
    // Punctuation keys are their ASCII characters: ' , - . / ; = [ \ ] `
    39 | 44 | 45 | 46 | 47 | 59 | 61 | 91 | 92 | 93 | 96 as c =>
      Char(Int32::unsafe_to_char(c))
    c => Other("key \{c}")
  }
}
