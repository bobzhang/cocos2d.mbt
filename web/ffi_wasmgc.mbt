// WasmGC host FFI bindings for WebGL2, image loading, rAF, fetch_text, and log.
// `Gl` and `JsImage` are opaque `externref` handles managed by JS/WasmGC GC
// (no permanent host ID registries). Binary data crosses via linear memory;
// callbacks cross via integer IDs + registered FuncRef trampolines.

///|
#external
priv type Gl

///|
#external
priv type JsImage

///|
fn host_gl_create(canvas_id : String) -> Gl = "cocos_host" "gl_create"

///|
extern "wasm" fn gl_is_null(g : Gl) -> Bool =
  #|(func (param externref) (result i32) (ref.is_null (local.get 0)))

///|
fn host_gl_texture_from_pixels(
  g : Gl,
  slot : Int32,
  width : Int32,
  height : Int32,
  ptr : Int32,
  len : Int32,
) -> Unit = "cocos_host" "gl_texture_from_pixels"

///|
fn host_load_image(url : String, cb_id : Int32) -> Unit = "cocos_host" "load_image"

///|
fn host_gl_texture_from_image(g : Gl, slot : Int32, img : JsImage) -> String = "cocos_host" "gl_texture_from_image"

///|
fn host_gl_delete_texture(g : Gl, slot : Int32) -> Unit = "cocos_host" "gl_delete_texture"

///|
fn host_gl_sync_size(g : Gl, out_ptr : Int32) -> Unit = "cocos_host" "gl_sync_size"

///|
fn host_gl_drawing_buffer_size(g : Gl, out_ptr : Int32) -> Unit = "cocos_host" "gl_drawing_buffer_size"

///|
fn host_gl_begin(
  g : Gl,
  v_ptr : Int32,
  v_count : Int32,
  i_ptr : Int32,
  i_count : Int32,
  mat_ptr : Int32,
) -> Unit = "cocos_host" "gl_begin"

///|
fn host_gl_scissor(
  g : Gl,
  on : Bool,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Unit = "cocos_host" "gl_scissor"

///|
fn host_gl_stencil(
  g : Gl,
  mode : Int32,
  level : Int32,
  alpha_threshold : Double,
) -> Unit = "cocos_host" "gl_stencil"

///|
fn host_gl_draw(
  g : Gl,
  slot : Int32,
  blend : Int32,
  filter : Int32,
  first : Int32,
  count : Int32,
) -> Unit = "cocos_host" "gl_draw"

///|
fn host_request_frames(cb_id : Int32) -> Unit = "cocos_host" "request_frames"

///|
fn host_log(msg : String) -> Unit = "cocos_host" "log"

///|
fn host_fetch_text(url : String, cb_id : Int32) -> Unit = "cocos_host" "fetch_text"

///|
fn gl_create(canvas_id : String) -> Gl {
  ensure_trampolines()
  ignore(mem_ensure(STAGING_BASE))
  host_gl_create(canvas_id)
}

///|
fn gl_texture_from_pixels(
  g : Gl,
  slot : Int32,
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> Unit {
  let (ptr, len) = pack_bytes_to_mem(pixels)
  host_gl_texture_from_pixels(g, slot, width, height, ptr, len)
}

///|
fn js_load_image(
  url : String,
  done : (JsImage, Int32, Int32) -> Unit,
  failed : (String) -> Unit,
) -> Unit {
  ensure_trampolines()
  let id = image_cbs.insert({ done, failed, })
  host_load_image(url, id)
}

///|
fn gl_texture_from_image(g : Gl, slot : Int32, img : JsImage) -> String {
  host_gl_texture_from_image(g, slot, img)
}

///|
fn gl_delete_texture(g : Gl, slot : Int32) -> Unit {
  host_gl_delete_texture(g, slot)
}

///|
fn gl_sync_size(g : Gl) -> FixedArray[Double] {
  ignore(mem_ensure(STAGING_BASE))
  host_gl_sync_size(g, OUT_SCRATCH_PTR)
  [mem_load_f64(OUT_SCRATCH_PTR), mem_load_f64(OUT_SCRATCH_PTR + 8)]
}

///|
fn gl_begin(
  g : Gl,
  floats : FixedArray[Double],
  colors : FixedArray[Int32],
  indices : FixedArray[Int32],
  view : FixedArray[Double],
  clear : FixedArray[Double],
) -> Unit {
  let (mat_ptr, v_ptr, v_count, i_ptr, i_count) = pack_frame_to_mem(
    floats, colors, indices, view, clear,
  )
  host_gl_begin(g, v_ptr, v_count, i_ptr, i_count, mat_ptr)
}

///|
fn gl_drawing_buffer_size(g : Gl) -> FixedArray[Double] {
  ignore(mem_ensure(STAGING_BASE))
  host_gl_drawing_buffer_size(g, OUT_SCRATCH_PTR)
  [mem_load_f64(OUT_SCRATCH_PTR), mem_load_f64(OUT_SCRATCH_PTR + 8)]
}

///|
fn gl_scissor(
  g : Gl,
  on : Bool,
  x : Int32,
  y : Int32,
  w : Int32,
  h : Int32,
) -> Unit {
  host_gl_scissor(g, on, x, y, w, h)
}

///|
fn gl_stencil(
  g : Gl,
  mode : Int32,
  level : Int32,
  alpha_threshold : Double,
) -> Unit {
  host_gl_stencil(g, mode, level, alpha_threshold)
}

///|
fn gl_draw(
  g : Gl,
  slot : Int32,
  blend : Int32,
  filter : Int32,
  first : Int32,
  count : Int32,
) -> Unit {
  host_gl_draw(g, slot, blend, filter, first, count)
}

///|
fn js_request_frames(on_frame : (Double) -> Unit) -> Unit {
  ensure_trampolines()
  let id = frame_cbs.insert(on_frame)
  host_request_frames(id)
}

///|
fn js_log(msg : String) -> Unit {
  host_log(msg)
}

///|
fn js_fetch_text(
  url : String,
  done : (String) -> Unit,
  failed : (String) -> Unit,
) -> Unit {
  ensure_trampolines()
  let id = text_cbs.insert({ done, failed, })
  host_fetch_text(url, id)
}
