// WasmGC host FFI binding for Offscreen/2D Canvas `system_font` atlas rendering.
// Two-step linear-memory return: JS renders & uploads the atlas, returns the
// `Float64` metrics count, MoonBit ensures staging capacity, and JS bulk-copies
// the `Float64Array` into linear memory in a single call.

///|
fn host_system_font(
  g : Int32,
  slot : Int32,
  css_font : String,
  chars : String,
) -> Int32 = "cocos_host" "system_font"

///|
fn host_copy_font_metrics(g : Int32, out_ptr : Int32) -> Unit = "cocos_host" "copy_font_metrics"

///|
fn js_system_font(
  g : Gl,
  slot : Int32,
  css_font : String,
  chars : String,
) -> FixedArray[Double] {
  let count = host_system_font(g, slot, css_font, chars)
  if count <= 0 {
    return []
  }
  let ptr = mem_staging(count * 8)
  host_copy_font_metrics(g, ptr)
  read_f64s_from_mem(ptr, count)
}
