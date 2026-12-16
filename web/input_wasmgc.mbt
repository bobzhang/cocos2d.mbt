// WasmGC host FFI binding for DOM pointer/wheel/keyboard/blur input.

///|
fn host_listen(g : Int32, listener_id : Int32) -> Unit = "cocos_host" "listen"

///|
fn js_listen(
  g : Gl,
  on_pointer : (Int32, Int32, Double, Double) -> Unit,
  on_wheel : (Double, Double, Double, Double) -> Unit,
  on_key : (Bool, Bool, String, String) -> Unit,
  on_blur : () -> Unit,
) -> Unit {
  ensure_trampolines()
  let id = input_cbs.insert({ on_pointer, on_wheel, on_key, on_blur, })
  host_listen(g, id)
}
