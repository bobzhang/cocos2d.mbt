///|
test "WebAudio drops plays before unlock and tracks sounds/volume/pause" {
  let a = WebAudio::new()
  let pcm = @audio.synth(
    [(0.0, @audio.Tone(Sine, freq=440.0, duration=0.05, gain=0.5))],
    rate=22050,
  )
  let s = a.create_pcm(pcm)
  debug_inspect(
    a.sound(s),
    content="Some({ rate: 22050, channels: 1, frames: 1103 })",
  )
  // Before user gesture unlock, play must drop and return an inert handle.
  let v = a.play(s, volume=0.8, pitch=1.2, pan=-0.5, looping=false)
  assert_eq(v.index(), -1)
  // Stop/set_volume on inert handle are safe no-ops.
  a.set_volume(v, 0.2)
  a.stop(v)
  // Master volume and pause state work before unlock.
  a.set_master_volume(0.0)
  assert_eq(a.master_volume(), 0.0)
  a.set_master_volume(-5.0)
  assert_eq(a.master_volume(), 0.0)
  a.set_master_volume(0.75)
  assert_eq(a.master_volume(), 0.75)
  a.pause_all()
  assert_true(a.is_paused())
  a.resume_all()
  assert_false(a.is_paused())
  a.stop_all()
  a.destroy_sound(s)
  assert_eq(a.sound(s), None)
}
