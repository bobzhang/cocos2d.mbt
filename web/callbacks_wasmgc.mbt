// Integer-ID callback registry and trampolines for the `wasm-gc` backend.
//
// Closures stay on the MoonBit GC heap inside typed tables keyed by monotonic
// 32-bit integer IDs. Monotonic IDs guarantee that a stale/late host callback
// can never collide with a newly registered closure. One-shot callbacks
// (fetch_text, load_image, load_sound, voice on_ended) are removed from their
// table *before* invocation (and also cancelled eagerly when their owning
// sound/voice is destroyed, stopped, or finalized by GC) so closures never leak.

///|
priv struct CbTable[T] {
  mut next_id : Int32
  entries : Map[Int32, T]
}

///|
fn[T] CbTable::new() -> CbTable[T] {
  { next_id: 1, entries: Map([]), }
}

///|
fn[T] CbTable::insert(self : CbTable[T], val : T) -> Int32 {
  let id = self.next_id
  self.next_id = id + 1
  if self.next_id <= 0 {
    self.next_id = 1
  }
  self.entries[id] = val
  id
}

///|
fn[T] CbTable::get(self : CbTable[T], id : Int32) -> T? {
  self.entries.get(id)
}

///|
/// Remove and return the callback for `id` (one-shot dispatch).
fn[T] CbTable::take(self : CbTable[T], id : Int32) -> T? {
  match self.entries.get(id) {
    Some(v) => {
      let _ = self.entries.remove(id)
      Some(v)
    }
    None => None
  }
}

///|
fn[T] CbTable::remove(self : CbTable[T], id : Int32) -> Unit {
  let _ = self.entries.remove(id)
}

///|
priv struct TextCallbacks {
  done : (String) -> Unit
  failed : (String) -> Unit
}

///|
priv struct ImageCallbacks {
  done : (JsImage, Int32, Int32) -> Unit
  failed : (String) -> Unit
}

///|
priv struct InputCallbacks {
  on_pointer : (Int32, Int32, Double, Double) -> Unit
  on_wheel : (Double, Double, Double, Double) -> Unit
  on_key : (Bool, Bool, String, String) -> Unit
  on_blur : () -> Unit
}

///|
priv struct SoundLoadCallbacks {
  state : Int32
  slot : Int32
  on_ready : (Int32, Int32, Int32) -> Unit
  on_error : (String) -> Unit
}

///|
priv struct VoiceEndedCallback {
  state : Int32
  voice_id : Int32
  on_ended : (Int32) -> Unit
}

///|
let frame_cbs : CbTable[(Double) -> Unit] = CbTable::new()

///|
let text_cbs : CbTable[TextCallbacks] = CbTable::new()

///|
let image_cbs : CbTable[ImageCallbacks] = CbTable::new()

///|
let input_cbs : CbTable[InputCallbacks] = CbTable::new()

///|
let sound_load_cbs : CbTable[SoundLoadCallbacks] = CbTable::new()

///|
// Track pending load_sound cb_id per (audio_state_id, slot) so destroy_sound,
// slot overwrite, or AudioState GC frees closures immediately.
let pending_sound_loads : Map[Int64, Int32] = Map([])

///|
let voice_ended_cbs : CbTable[VoiceEndedCallback] = CbTable::new()

///|
// Track active voice on_ended cb_id per (audio_state_id, voice_id) so stop,
// stop_all, failed start, or AudioState GC frees closures immediately.
let active_voice_cbs : Map[Int64, Int32] = Map([])

///|
fn pair_key(a : Int32, b : Int32) -> Int64 {
  (a.to_int64() << 32) | (b.to_int64() & 0xFFFF_FFFFL)
}

///|
fn register_sound_load_cb(
  state : Int32,
  slot : Int32,
  on_ready : (Int32, Int32, Int32) -> Unit,
  on_error : (String) -> Unit,
) -> Int32 {
  cancel_sound_load_cb(state, slot)
  let id = sound_load_cbs.insert({ state, slot, on_ready, on_error, })
  pending_sound_loads[pair_key(state, slot)] = id
  id
}

///|
fn cancel_sound_load_cb(state : Int32, slot : Int32) -> Unit {
  let k = pair_key(state, slot)
  if pending_sound_loads.get(k) is Some(old_id) {
    let _ = pending_sound_loads.remove(k)
    sound_load_cbs.remove(old_id)
  }
}

///|
fn cancel_all_sound_load_cbs(state : Int32) -> Unit {
  let to_remove : Array[(Int64, Int32)] = []
  for k, id in pending_sound_loads {
    if (k >> 32).to_int() == state {
      to_remove.push((k, id))
    }
  }
  for item in to_remove {
    let _ = pending_sound_loads.remove(item.0)
    sound_load_cbs.remove(item.1)
  }
}

///|
fn register_voice_ended_cb(
  state : Int32,
  voice_id : Int32,
  on_ended : (Int32) -> Unit,
) -> Int32 {
  cancel_voice_ended_cb(state, voice_id)
  let id = voice_ended_cbs.insert({ state, voice_id, on_ended, })
  active_voice_cbs[pair_key(state, voice_id)] = id
  id
}

///|
fn cancel_voice_ended_cb(state : Int32, voice_id : Int32) -> Unit {
  let k = pair_key(state, voice_id)
  if active_voice_cbs.get(k) is Some(old_id) {
    let _ = active_voice_cbs.remove(k)
    voice_ended_cbs.remove(old_id)
  }
}

///|
fn cancel_all_voice_ended_cbs(state : Int32) -> Unit {
  let to_remove : Array[(Int64, Int32)] = []
  for k, id in active_voice_cbs {
    if (k >> 32).to_int() == state {
      to_remove.push((k, id))
    }
  }
  for item in to_remove {
    let _ = active_voice_cbs.remove(item.0)
    voice_ended_cbs.remove(item.1)
  }
}

///|
fn dispatch_frame(id : Int32, dt : Double) -> Unit {
  if frame_cbs.get(id) is Some(f) {
    f(dt)
  }
}

///|
fn dispatch_text_ok(id : Int32, text : String) -> Unit {
  if text_cbs.take(id) is Some(cb) {
    (cb.done)(text)
  }
}

///|
fn dispatch_text_err(id : Int32, err : String) -> Unit {
  if text_cbs.take(id) is Some(cb) {
    (cb.failed)(err)
  }
}

///|
fn dispatch_image_ok(id : Int32, img : JsImage, w : Int32, h : Int32) -> Unit {
  if image_cbs.take(id) is Some(cb) {
    (cb.done)(img, w, h)
  }
}

///|
fn dispatch_image_err(id : Int32, err : String) -> Unit {
  if image_cbs.take(id) is Some(cb) {
    (cb.failed)(err)
  }
}

///|
fn dispatch_pointer(
  id : Int32,
  kind : Int32,
  ptr_id : Int32,
  x : Double,
  y : Double,
) -> Unit {
  if input_cbs.get(id) is Some(cb) {
    (cb.on_pointer)(kind, ptr_id, x, y)
  }
}

///|
fn dispatch_wheel(
  id : Int32,
  dx : Double,
  dy : Double,
  x : Double,
  y : Double,
) -> Unit {
  if input_cbs.get(id) is Some(cb) {
    (cb.on_wheel)(dx, dy, x, y)
  }
}

///|
fn dispatch_key(
  id : Int32,
  down : Bool,
  repeat : Bool,
  code : String,
  name : String,
) -> Unit {
  if input_cbs.get(id) is Some(cb) {
    (cb.on_key)(down, repeat, code, name)
  }
}

///|
fn dispatch_blur(id : Int32) -> Unit {
  if input_cbs.get(id) is Some(cb) {
    (cb.on_blur)()
  }
}

///|
fn dispatch_input_finalized(id : Int32) -> Unit {
  input_cbs.remove(id)
}

///|
fn dispatch_sound_ok(
  id : Int32,
  rate : Int32,
  channels : Int32,
  frames : Int32,
) -> Unit {
  if sound_load_cbs.take(id) is Some(cb) {
    let k = pair_key(cb.state, cb.slot)
    if pending_sound_loads.get(k) is Some(cur) && cur == id {
      let _ = pending_sound_loads.remove(k)
    }
    (cb.on_ready)(rate, channels, frames)
  }
}

///|
fn dispatch_sound_err(id : Int32, err : String) -> Unit {
  if sound_load_cbs.take(id) is Some(cb) {
    let k = pair_key(cb.state, cb.slot)
    if pending_sound_loads.get(k) is Some(cur) && cur == id {
      let _ = pending_sound_loads.remove(k)
    }
    (cb.on_error)(err)
  }
}

///|
fn dispatch_voice_ended(id : Int32, voice_id : Int32) -> Unit {
  if voice_ended_cbs.take(id) is Some(cb) {
    let k = pair_key(cb.state, cb.voice_id)
    if active_voice_cbs.get(k) is Some(cur) && cur == id {
      let _ = active_voice_cbs.remove(k)
    }
    (cb.on_ended)(voice_id)
  }
}

///|
fn dispatch_audio_finalized(state : Int32) -> Unit {
  cancel_all_sound_load_cbs(state)
  cancel_all_voice_ended_cbs(state)
}

///|
fn host_register_trampolines(
  on_frame : FuncRef[(Int32, Double) -> Unit],
  on_text_ok : FuncRef[(Int32, String) -> Unit],
  on_text_err : FuncRef[(Int32, String) -> Unit],
  on_image_ok : FuncRef[(Int32, JsImage, Int32, Int32) -> Unit],
  on_image_err : FuncRef[(Int32, String) -> Unit],
  on_pointer : FuncRef[(Int32, Int32, Int32, Double, Double) -> Unit],
  on_wheel : FuncRef[(Int32, Double, Double, Double, Double) -> Unit],
  on_key : FuncRef[(Int32, Bool, Bool, String, String) -> Unit],
  on_blur : FuncRef[(Int32) -> Unit],
  on_input_finalized : FuncRef[(Int32) -> Unit],
  on_sound_ok : FuncRef[(Int32, Int32, Int32, Int32) -> Unit],
  on_sound_err : FuncRef[(Int32, String) -> Unit],
  on_voice_ended : FuncRef[(Int32, Int32) -> Unit],
  on_audio_finalized : FuncRef[(Int32) -> Unit],
) -> Unit = "cocos_host" "register_trampolines"

///|
let trampolines_registered : Ref[Bool] = Ref(false)

///|
fn ensure_trampolines() -> Unit {
  if !trampolines_registered.val {
    trampolines_registered.val = true
    host_register_trampolines(
      (id, dt) => dispatch_frame(id, dt),
      (id, text) => dispatch_text_ok(id, text),
      (id, err) => dispatch_text_err(id, err),
      (id, img, w, h) => dispatch_image_ok(id, img, w, h),
      (id, err) => dispatch_image_err(id, err),
      (id, kind, ptr_id, x, y) => dispatch_pointer(id, kind, ptr_id, x, y),
      (id, dx, dy, x, y) => dispatch_wheel(id, dx, dy, x, y),
      (id, down, repeat, code, name) => {
        dispatch_key(id, down, repeat, code, name)
      },
      id => dispatch_blur(id),
      id => dispatch_input_finalized(id),
      (id, rate, channels, frames) => {
        dispatch_sound_ok(id, rate, channels, frames)
      },
      (id, err) => dispatch_sound_err(id, err),
      (id, voice_id) => dispatch_voice_ended(id, voice_id),
      state => dispatch_audio_finalized(state),
    )
  }
}
