///|
test "async scripts driven by the game loop" {
  let d = @coro.Director::new()
  d.script(() => {
    d.log.push("spawn enemy")
    d.wait(1.0)
    d.log.push("enemy attacks")
    d.wait(0.5)
    d.log.push("enemy retreats")
  })
  for frame in 0..<30 {
    d.step(1.0 / 16.0)
    if frame == 15 { d.log.push("-- frame 15 --") }
  }
  debug_inspect(d.log, content=(
    #|["spawn enemy", "enemy attacks", "-- frame 15 --", "enemy retreats"]
  ))
}
