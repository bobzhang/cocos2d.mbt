// WasmGC host FFI bindings for WebAudio.
// Float32 PCM buffers cross via linear memory; load_sound / voice on_ended
// callbacks use integer IDs + trampolines with eager cancellation on destroy/stop.

///|
type AudioState = Int32

///|
fn host_audio_create() -> Int32 = "cocos_host" "audio_create"

///|
fn host_audio_create_sound(
  state : Int32,
  slot : Int32,
  ptr : Int32,
  count : Int32,
  rate : Int32,
  channels : Int32,
) -> Unit = "cocos_host" "audio_create_sound"

///|
fn host_audio_load_sound(
  state : Int32,
  slot : Int32,
  url : String,
  cb_id : Int32,
) -> Unit = "cocos_host" "audio_load_sound"

///|
fn host_audio_destroy_sound(state : Int32, slot : Int32) -> Unit = "cocos_host" "audio_destroy_sound"

///|
fn host_audio_can_play(state : Int32) -> Bool = "cocos_host" "audio_can_play"

///|
fn host_audio_play(
  state : Int32,
  sound_slot : Int32,
  voice_id : Int32,
  volume : Double,
  pitch : Double,
  pan : Double,
  looping : Bool,
  cb_id : Int32,
) -> Bool = "cocos_host" "audio_play"

///|
fn host_audio_stop(state : Int32, voice_id : Int32) -> Unit = "cocos_host" "audio_stop"

///|
fn host_audio_set_volume(
  state : Int32,
  voice_id : Int32,
  volume : Double,
) -> Unit = "cocos_host" "audio_set_volume"

///|
fn host_audio_stop_all(state : Int32) -> Unit = "cocos_host" "audio_stop_all"

///|
fn host_audio_set_master_volume(state : Int32, volume : Double) -> Unit = "cocos_host" "audio_set_master_volume"

///|
fn host_audio_pause_all(state : Int32) -> Unit = "cocos_host" "audio_pause_all"

///|
fn host_audio_resume_all(state : Int32) -> Unit = "cocos_host" "audio_resume_all"

///|
fn js_audio_create() -> AudioState {
  ensure_trampolines()
  host_audio_create()
}

///|
fn js_audio_create_sound(
  state : AudioState,
  slot : Int32,
  samples : FixedArray[Float],
  rate : Int32,
  channels : Int32,
) -> Unit {
  cancel_sound_load_cb(state, slot)
  let (ptr, count) = pack_f32s_to_mem(samples)
  host_audio_create_sound(state, slot, ptr, count, rate, channels)
}

///|
fn js_audio_load_sound(
  state : AudioState,
  slot : Int32,
  url : String,
  on_ready : (Int32, Int32, Int32) -> Unit,
  on_error : (String) -> Unit,
) -> Unit {
  ensure_trampolines()
  let id = register_sound_load_cb(state, slot, on_ready, on_error)
  host_audio_load_sound(state, slot, url, id)
}

///|
fn js_audio_destroy_sound(state : AudioState, slot : Int32) -> Unit {
  cancel_sound_load_cb(state, slot)
  host_audio_destroy_sound(state, slot)
}

///|
fn js_audio_can_play(state : AudioState) -> Bool {
  host_audio_can_play(state)
}

///|
fn js_audio_play(
  state : AudioState,
  sound_slot : Int32,
  voice_id : Int32,
  volume : Double,
  pitch : Double,
  pan : Double,
  looping : Bool,
  on_ended : (Int32) -> Unit,
) -> Bool {
  ensure_trampolines()
  let cb_id = register_voice_ended_cb(state, voice_id, on_ended)
  let started = host_audio_play(
    state, sound_slot, voice_id, volume, pitch, pan, looping, cb_id,
  )
  if !started {
    cancel_voice_ended_cb(state, voice_id)
  }
  started
}

///|
fn js_audio_stop(state : AudioState, voice_id : Int32) -> Unit {
  cancel_voice_ended_cb(state, voice_id)
  host_audio_stop(state, voice_id)
}

///|
fn js_audio_set_volume(
  state : AudioState,
  voice_id : Int32,
  volume : Double,
) -> Unit {
  host_audio_set_volume(state, voice_id, volume)
}

///|
fn js_audio_stop_all(state : AudioState) -> Unit {
  cancel_all_voice_ended_cbs(state)
  host_audio_stop_all(state)
}

///|
fn js_audio_set_master_volume(state : AudioState, volume : Double) -> Unit {
  host_audio_set_master_volume(state, volume)
}

///|
fn js_audio_pause_all(state : AudioState) -> Unit {
  host_audio_pause_all(state)
}

///|
fn js_audio_resume_all(state : AudioState) -> Unit {
  host_audio_resume_all(state)
}
