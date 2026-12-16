// Raw bindings to stub.c. Everything here is private; see gpu.mbt / app.mbt.

///|
#borrow(title)
extern "c" fn cc_run(
  width : Int32,
  height : Int32,
  title : Bytes,
  init_tramp : FuncRef[(() -> Unit) -> Unit],
  init : () -> Unit,
  frame_tramp : FuncRef[((Double) -> Unit, Double) -> Unit],
  frame : (Double) -> Unit,
  event_tramp : FuncRef[
    (
      (Int32, Int32, Double, Double, Int32, Int32) -> Unit,
      Int32,
      Int32,
      Double,
      Double,
      Int32,
      Int32,
    ) -> Unit,
  ],
  event : (Int32, Int32, Double, Double, Int32, Int32) -> Unit,
) = "cc_run"

///|
extern "c" fn cc_ready() -> Int32 = "cc_ready"

///|
extern "c" fn cc_width() -> Double = "cc_width"

///|
extern "c" fn cc_height() -> Double = "cc_height"

///|
extern "c" fn cc_framebuffer_width() -> Int32 = "cc_framebuffer_width"

///|
extern "c" fn cc_framebuffer_height() -> Int32 = "cc_framebuffer_height"

///|
extern "c" fn cc_quit() = "cc_quit"

///|
#borrow(rgba)
extern "c" fn cc_texture(
  slot : Int32,
  w : Int32,
  h : Int32,
  rgba : Bytes,
) -> Int32 = "cc_texture"

///|
extern "c" fn cc_delete_texture(slot : Int32) = "cc_delete_texture"

///|
#borrow(view, xyuv, colors, indices)
extern "c" fn cc_begin(
  r : Double,
  g : Double,
  b : Double,
  view : FixedArray[Double],
  xyuv : FixedArray[Float],
  colors : FixedArray[UInt32],
  indices : FixedArray[Int32],
) = "cc_begin"

///|
extern "c" fn cc_scissor(
  on : Int32,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) = "cc_scissor"

///|
extern "c" fn cc_stencil(mode : Int32, level : Int32, alpha_threshold : Double) = "cc_stencil"

///|
extern "c" fn cc_draw(
  slot : Int32,
  blend : Int32,
  filter : Int32,
  first : Int32,
  count : Int32,
) = "cc_draw"

///|
extern "c" fn cc_end() = "cc_end"

///|
#borrow(path, ok)
extern "c" fn cc_read_file(path : Bytes, ok : FixedArray[Int32]) -> Bytes = "cc_read_file"

///|
#borrow(path, wh)
extern "c" fn cc_load_image(path : Bytes, wh : FixedArray[Int32]) -> Bytes = "cc_load_image"

///|
#borrow(families, chars, metrics)
extern "c" fn cc_system_font(
  families : Bytes,
  px : Double,
  bold : Int32,
  chars : FixedArray[Int32],
  metrics : FixedArray[Double],
) -> Bytes = "cc_system_font"

///|
/// A NUL-terminated UTF-8 string for C.
fn c_string(s : String) -> Bytes {
  @utf8.encode(s)
}
