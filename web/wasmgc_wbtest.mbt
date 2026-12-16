// Whitebox tests for the `wasm-gc` linear-memory binary packing and
// integer-ID callback registry. Runs under `moon test --target wasm-gc`.

///|
extern "wasm" fn wb_mem_load_u8(addr : Int32) -> Int32 =
  #|(func (param i32) (result i32) (i32.load8_u (local.get 0)))

///|
extern "wasm" fn wb_mem_load_i32(addr : Int32) -> Int32 =
  #|(func (param i32) (result i32) (i32.load (local.get 0)))

///|
extern "wasm" fn wb_mem_load_f32(addr : Int32) -> Float =
  #|(func (param i32) (result f32) (f32.load (local.get 0)))

///|
extern "wasm" fn wb_mem_store_f64(addr : Int32, val : Double) -> Unit =
  #|(func (param i32) (param f64) (f64.store (local.get 0) (local.get 1)))

///|
extern "wasm" fn wb_null_image() -> JsImage =
  #|(func (result externref) (ref.null extern))

///|
test "wasmgc: linear memory ensure and growth across pages" {
  assert_false(mem_ensure(-1))
  assert_true(mem_ensure(0))
  assert_true(mem_ensure(STAGING_BASE))
  // Request > 1 page (70 KiB) so linear memory must grow to at least 2 pages.
  let big = 70000
  assert_true(mem_ensure(STAGING_BASE + big))
  assert_true(mem_size_pages() >= 2)
  mem_store_i32(STAGING_BASE + big - 4, 0x1357_2468)
  assert_eq(wb_mem_load_i32(STAGING_BASE + big - 4), 0x1357_2468)
}

///|
test "wasmgc: pack_frame_to_mem interleaves 20-byte vertices, u32 indices, view and clear" {
  let plan = @render.batch(
    [
      Quad(
        @render.Material(),
        @render.quad(@math.identity, @math.Rect(0, 0, 2, 1), color=0xFF0000FF),
      ),
    ],
    clear=@math.Color(0.25, 0.5, 0.75),
    view=@math.Affine::scaling(@math.Vec2(0.5, 0.25)),
  )
  let p = pack(plan)
  let (mat_ptr, v_ptr, v_count, i_ptr, i_count) = pack_frame_to_mem(
    p.floats,
    p.colors,
    p.indices,
    p.view,
    [plan.clear.r, plan.clear.g, plan.clear.b],
  )
  assert_eq(mat_ptr, STAGING_BASE)
  assert_eq(v_ptr, STAGING_BASE + 48)
  assert_eq(v_count, 4)
  assert_eq(i_ptr, v_ptr + 4 * 20)
  assert_eq(i_count, 6)
  // Verify column-major 3x3 view matrix (9 f32s)
  let view_out : Array[Double] = []
  for k = 0; k < 9; k = k + 1 {
    view_out.push(wb_mem_load_f32(mat_ptr + k * 4).to_double())
  }
  debug_inspect(view_out, content="[0.5, 0, 0, 0, 0.25, 0, 0, 0, 1]")
  // Verify clear RGB (3 f32s)
  assert_eq(wb_mem_load_f32(mat_ptr + 9 * 4).to_double(), 0.25)
  assert_eq(wb_mem_load_f32(mat_ptr + 10 * 4).to_double(), 0.5)
  assert_eq(wb_mem_load_f32(mat_ptr + 11 * 4).to_double(), 0.75)
  // Verify interleaved 20-byte vertices: (x, y, u, v, rgba8)
  let verts_xyuv : Array[Double] = []
  let verts_col : Array[Int32] = []
  for i = 0; i < v_count; i = i + 1 {
    let base = v_ptr + i * 20
    verts_xyuv.push(wb_mem_load_f32(base).to_double())
    verts_xyuv.push(wb_mem_load_f32(base + 4).to_double())
    verts_xyuv.push(wb_mem_load_f32(base + 8).to_double())
    verts_xyuv.push(wb_mem_load_f32(base + 12).to_double())
    verts_col.push(wb_mem_load_i32(base + 16))
  }
  debug_inspect(
    verts_xyuv,
    content="[0, 0, 0, 1, 2, 0, 1, 1, 2, 1, 1, 0, 0, 1, 0, 0]",
  )
  debug_inspect(
    verts_col,
    content="[-16776961, -16776961, -16776961, -16776961]",
  )
  // Verify packed u32 indices
  let idx_out : Array[Int32] = []
  for i = 0; i < i_count; i = i + 1 {
    idx_out.push(wb_mem_load_i32(i_ptr + i * 4))
  }
  debug_inspect(idx_out, content="[0, 1, 2, 0, 2, 3]")
}

///|
test "wasmgc: pack_frame_to_mem handles empty frame" {
  let (mat_ptr, v_ptr, v_count, i_ptr, i_count) = pack_frame_to_mem(
    [],
    [],
    [],
    [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
    [0.0, 0.0, 0.0],
  )
  assert_eq(mat_ptr, STAGING_BASE)
  assert_eq(v_ptr, STAGING_BASE + 48)
  assert_eq(v_count, 0)
  assert_eq(i_ptr, STAGING_BASE + 48)
  assert_eq(i_count, 0)
}

///|
test "wasmgc: pack_bytes_to_mem handles aligned and unaligned byte buffers" {
  let raw : Bytes = b"\x00\x11\x22\x33\x44\x55\x66"
  let (ptr, len) = pack_bytes_to_mem(raw)
  assert_eq(ptr, STAGING_BASE)
  assert_eq(len, 7)
  let readback : Array[Int32] = []
  for i = 0; i < len; i = i + 1 {
    readback.push(wb_mem_load_u8(ptr + i))
  }
  debug_inspect(readback, content="[0, 17, 34, 51, 68, 85, 102]")
}

///|
test "wasmgc: pack_f32s_to_mem transfers Float32 PCM samples" {
  let pcm = @audio.synth(
    [(0.0, @audio.Tone(Sine, freq=440.0, duration=0.05, gain=0.5))],
    rate=22050,
  )
  let (ptr, count) = pack_f32s_to_mem(pcm.samples)
  assert_eq(ptr, STAGING_BASE)
  assert_eq(count, pcm.samples.length())
  assert_true(count > 1000)
  for i = 0; i < count; i = i + 1 {
    assert_eq(wb_mem_load_f32(ptr + i * 4), pcm.samples[i])
  }
}

///|
test "wasmgc: read_f64s_from_mem reads font metrics" {
  assert_eq(read_f64s_from_mem(STAGING_BASE, 0).length(), 0)
  let ptr = mem_staging(4 * 8)
  wb_mem_store_f64(ptr, 24.0)
  wb_mem_store_f64(ptr + 8, 19.0)
  wb_mem_store_f64(ptr + 16, 256.0)
  wb_mem_store_f64(ptr + 24, 128.0)
  let m = read_f64s_from_mem(ptr, 4)
  debug_inspect(m, content="<FixedArray: [24, 19, 256, 128]>")
}

///|
test "wasmgc: one-shot text and image callbacks fire once without leaking" {
  let log : Array[String] = []
  let t1 = text_cbs.insert({
    done: s => log.push("ok:" + s),
    failed: e => log.push("err:" + e),
  })
  let t2 = text_cbs.insert({
    done: s => log.push("ok2:" + s),
    failed: e => log.push("err2:" + e),
  })
  assert_true(t2 > t1)
  assert_eq(text_cbs.entries.length(), 2)
  dispatch_text_ok(t1, "hello")
  // Duplicate / late error after ok is a safe no-op.
  dispatch_text_ok(t1, "again")
  dispatch_text_err(t1, "late")
  dispatch_text_err(t2, "404")
  assert_eq(text_cbs.entries.length(), 0)

  let i1 = image_cbs.insert({
    done: (_img, w, h) => log.push("img:\{w}x\{h}"),
    failed: e => log.push("img_err:" + e),
  })
  assert_eq(image_cbs.entries.length(), 1)
  dispatch_image_ok(i1, wb_null_image(), 64, 32)
  dispatch_image_ok(i1, wb_null_image(), 64, 32)
  assert_eq(image_cbs.entries.length(), 0)
  debug_inspect(log, content="[\"ok:hello\", \"err2:404\", \"img:64x32\"]")
}

///|
test "wasmgc: sound load, voice ended, and GC finalization prevent leaks" {
  let log : Array[String] = []
  // Load sound on (state=10, slot=2), then overwrite it and cancel it.
  let s1 = register_sound_load_cb(
    10,
    2,
    (r, c, f) => log.push("s1:\{r}/\{c}/\{f}"),
    e => log.push("s1_err:" + e),
  )
  let s2 = register_sound_load_cb(
    10,
    2,
    (r, c, f) => log.push("s2:\{r}/\{c}/\{f}"),
    e => log.push("s2_err:" + e),
  )
  // s1 was eagerly evicted when slot 2 was overwritten.
  assert_eq(sound_load_cbs.entries.length(), 1)
  dispatch_sound_ok(s1, 44100, 1, 100)
  cancel_sound_load_cb(10, 2)
  assert_eq(sound_load_cbs.entries.length(), 0)
  dispatch_sound_ok(s2, 44100, 1, 200)
  assert_eq(log.length(), 0)

  // Normal sound load completion cleans up both maps.
  let s3 = register_sound_load_cb(
    10,
    3,
    (r, c, f) => log.push("s3:\{r}/\{c}/\{f}"),
    _ => (),
  )
  dispatch_sound_ok(s3, 48000, 2, 512)
  assert_eq(sound_load_cbs.entries.length(), 0)
  assert_eq(pending_sound_loads.length(), 0)

  // Voice ended callbacks: stop_all cancels only its own audio state.
  let v1 = register_voice_ended_cb(10, 1, id => log.push("v1:\{id}"))
  let v2 = register_voice_ended_cb(10, 2, id => log.push("v2:\{id}"))
  let v3 = register_voice_ended_cb(20, 1, id => log.push("v3:\{id}"))
  assert_eq(voice_ended_cbs.entries.length(), 3)
  cancel_all_voice_ended_cbs(10)
  assert_eq(voice_ended_cbs.entries.length(), 1)
  dispatch_voice_ended(v1, 1)
  dispatch_voice_ended(v2, 2)
  dispatch_voice_ended(v3, 1)
  assert_eq(voice_ended_cbs.entries.length(), 0)
  assert_eq(active_voice_cbs.length(), 0)

  // Finalizing audio state 30 clears both pending loads and active voices for 30,
  // while leaving state 40 untouched.
  let s30 = register_sound_load_cb(30, 1, (_, _, _) => log.push("s30"), _ => ())
  let v30 = register_voice_ended_cb(30, 1, _ => log.push("v30"))
  let s40 = register_sound_load_cb(40, 1, (_, _, _) => log.push("s40"), _ => ())
  dispatch_audio_finalized(30)
  dispatch_sound_ok(s30, 44100, 1, 1)
  dispatch_voice_ended(v30, 1)
  dispatch_sound_ok(s40, 44100, 1, 1)
  assert_eq(sound_load_cbs.entries.length(), 0)
  assert_eq(voice_ended_cbs.entries.length(), 0)
  debug_inspect(log, content="[\"s3:48000/2/512\", \"v3:1\", \"s40\"]")
}

///|
test "wasmgc: persistent frame and input callbacks dispatch and finalize cleanly" {
  let frames : Array[Double] = []
  let fid = frame_cbs.insert(dt => frames.push(dt))
  dispatch_frame(fid, 0.0)
  dispatch_frame(fid, 0.016)
  frame_cbs.remove(fid)
  dispatch_frame(fid, 0.032)
  debug_inspect(frames, content="[0, 0.016]")

  let events : Array[String] = []
  let lid = input_cbs.insert({
    on_pointer: (k, p, x, y) => events.push("ptr:\{k}:\{p}:\{x},\{y}"),
    on_wheel: (dx, dy, x, y) => events.push("whl:\{dx},\{dy}@\{x},\{y}"),
    on_key: (d, r, c, n) => events.push("key:\{d}:\{r}:\{c}:\{n}"),
    on_blur: () => events.push("blur"),
  })
  dispatch_pointer(lid, 0, 1, 10.0, 20.0)
  dispatch_wheel(lid, 0.0, -12.0, 10.0, 20.0)
  dispatch_key(lid, true, false, "Space", " ")
  dispatch_blur(lid)
  dispatch_input_finalized(lid)
  dispatch_blur(lid)
  assert_eq(input_cbs.entries.length(), 0)
  debug_inspect(
    events,
    content="[\"ptr:0:1:10,20\", \"whl:0,-12@10,20\", \"key:true:false:Space: \", \"blur\"]",
  )
}
