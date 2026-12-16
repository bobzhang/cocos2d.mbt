// WasmGC host FFI bindings for WebAudio.
// `RawAudioState` is an opaque `externref` handle released automatically by
// JS/WasmGC GC (with `FinalizationRegistry` cleanup detaching unlock listeners
// and closing the `AudioContext`). Float32 PCM buffers cross via linear memory.

///|
#external
priv type RawAudioState

///|
priv struct AudioState {
  raw : RawAudioState
  id : Int32
}

///|
let next_audio_state_id : Ref[Int32] = Ref(1)

///|
fn host_audio_create(audio_id : Int32) -> RawAudioState = "cocos_host" "audio_create"

///|
fn host_audio_create_sound(
  state : RawAudioState,
  slot : Int32,
  ptr : Int32,
  count : Int32,
  rate : Int32,
  channels : Int32,
) -> Unit = "cocos_host" "audio_create_sound"

///|
fn host_audio_load_sound(
  state : RawAudioState,
  slot : Int32,
  url : String,
  cb_id : Int32,
) -> Unit = "cocos_host" "audio_load_sound"

///|
fn host_audio_destroy_sound(state : RawAudioState, slot : Int32) -> Unit = "cocos_host" "audio_destroy_sound"

///|
fn host_audio_can_play(state : RawAudioState) -> Bool = "cocos_host" "audio_can_play"

///|
fn host_audio_play(
  state : RawAudioState,
  sound_slot : Int32,
  voice_id : Int32,
  volume : Double,
  pitch : Double,
  pan : Double,
  looping : Bool,
  cb_id : Int32,
) -> Bool = "cocos_host" "audio_play"

///|
fn host_audio_stop(state : RawAudioState, voice_id : Int32) -> Unit = "cocos_host" "audio_stop"

///|
fn host_audio_set_volume(
  state : RawAudioState,
  voice_id : Int32,
  volume : Double,
) -> Unit = "cocos_host" "audio_set_volume"

///|
fn host_audio_stop_all(state : RawAudioState) -> Unit = "cocos_host" "audio_stop_all"

///|
fn host_audio_set_master_volume(state : RawAudioState, volume : Double) -> Unit = "cocos_host" "audio_set_master_volume"

///|
fn host_audio_pause_all(state : RawAudioState) -> Unit = "cocos_host" "audio_pause_all"

///|
fn host_audio_resume_all(state : RawAudioState) -> Unit = "cocos_host" "audio_resume_all"

///|
fn js_audio_create() -> AudioState {
  ensure_trampolines()
  let id = next_audio_state_id.val
  next_audio_state_id.val = id + 1
  if next_audio_state_id.val <= 0 {
    next_audio_state_id.val = 1
  }
  { raw: host_audio_create(id), id, }
}

///|
fn js_audio_create_sound(
  state : AudioState,
  slot : Int32,
  samples : FixedArray[Float],
  rate : Int32,
  channels : Int32,
) -> Unit {
  cancel_sound_load_cb(state.id, slot)
  let (ptr, count) = pack_f32s_to_mem(samples)
  host_audio_create_sound(state.raw, slot, ptr, count, rate, channels)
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
  let id = register_sound_load_cb(state.id, slot, on_ready, on_error)
  host_audio_load_sound(state.raw, slot, url, id)
}

///|
fn js_audio_destroy_sound(state : AudioState, slot : Int32) -> Unit {
  cancel_sound_load_cb(state.id, slot)
  host_audio_destroy_sound(state.raw, slot)
}

///|
fn js_audio_can_play(state : AudioState) -> Bool {
  host_audio_can_play(state.raw)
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
  let cb_id = register_voice_ended_cb(state.id, voice_id, on_ended)
  let started = host_audio_play(
    state.raw,
    sound_slot,
    voice_id,
    volume,
    pitch,
    pan,
    looping,
    cb_id,
  )
  if !started {
    cancel_voice_ended_cb(state.id, voice_id)
  }
  started
}

///|
fn js_audio_stop(state : AudioState, voice_id : Int32) -> Unit {
  cancel_voice_ended_cb(state.id, voice_id)
  host_audio_stop(state.raw, voice_id)
}

///|
fn js_audio_set_volume(
  state : AudioState,
  voice_id : Int32,
  volume : Double,
) -> Unit {
  host_audio_set_volume(state.raw, voice_id, volume)
}

///|
fn js_audio_stop_all(state : AudioState) -> Unit {
  cancel_all_voice_ended_cbs(state.id)
  host_audio_stop_all(state.raw)
}

///|
fn js_audio_set_master_volume(state : AudioState, volume : Double) -> Unit {
  host_audio_set_master_volume(state.raw, volume)
}

///|
fn js_audio_pause_all(state : AudioState) -> Unit {
  host_audio_pause_all(state.raw)
}

///|
fn js_audio_resume_all(state : AudioState) -> Unit {
  host_audio_resume_all(state.raw)
}
