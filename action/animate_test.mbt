///|
test "animate: stepping, sampling and reversing" {
  let a : @action.Action[String] = @action.animate(4, dur=0.4)
  debug_inspect(a.duration(), content="Finite(0.4)")
  // Sample at various times across the 4 frames [0, 1, 2, 3].
  let times = [0.0, 0.05, 0.1, 0.19, 0.2, 0.3, 0.4, 0.5]
  let sampled = times.map(t => a.sample(@action.Props(), t).0.frame)
  debug_inspect(sampled, content="[0, 0, 1, 1, 2, 3, 3, 3]")
  // Incremental stepping matches sampling.
  let p = @action.Props()
  let r = a.run(p)
  let stepped = []
  for _ in 0..<4 {
    let _ = r.step(0.1)
    stepped.push(p.frame)
  }
  debug_inspect((stepped, r.is_done()), content="([1, 2, 3, 3], true)")
  // Reversing plays [3, 2, 1, 0].
  let rev = a.reversed()
  debug_inspect(
    [0.0, 0.1, 0.2, 0.3, 0.4].map(t => rev.sample(@action.Props(), t).0.frame),
    content="[3, 2, 1, 0, 0]",
  )
}

///|
test "animate: combinators (repeat, speed, eased overshoot, seq + par, empty)" {
  let walk : @action.Action[String] = @action.animate(3, dur=0.3, start=2)
  // Repeat twice + Emit at end.
  let loop2 = walk.times(2) + Emit("done")
  let p = @action.Props()
  let r = loop2.run(p)
  let frames = []
  let events = []
  for _ in 0..<6 {
    events.append(r.step(0.1))
    frames.push(p.frame)
  }
  debug_inspect(
    (frames, events, r.is_done()),
    content=(
      #|([3, 4, 2, 3, 4, 4], ["done"], true)
    ),
  )
  // Speed 2x halves duration.
  let fast = walk.speed(2.0)
  debug_inspect(fast.duration(), content="Finite(0.15)")
  debug_inspect(fast.sample(@action.Props(), 0.05).0.frame, content="3")
  // Eased with overshooting Back curve clamps safely into frame bounds.
  let eased = walk.ease(Out(Back(overshoot=2.5)))
  debug_inspect(eased.sample(@action.Props(), 0.2).0.frame, content="4")
  // Empty frames list is a harmless wait; dur=0 jumps to final frame.
  let empty : @action.Action[Unit] = Animate([], dur=0.2)
  debug_inspect(empty.sample(@action.Props(frame=7), 0.1).0.frame, content="7")
  let instant : @action.Action[Unit] = Animate([1, 5, 9], dur=0.0)
  debug_inspect(instant.sample(@action.Props(), 0.0).0.frame, content="9")
}

///|
test "animate: eased sequence restores earlier frame on Bounce rewind" {
  let seq : @action.Action[Unit] = (@action.Animate([0], dur=0.8) +
  Animate([1], dur=0.2)).ease(Out(Bounce))
  let p = @action.Props(frame=9)
  let r = seq.run(p)
  // At t=0.36, Out(Bounce) reaches ~0.98 (inside child 1 -> frame 1).
  let _ = r.step(0.36)
  debug_inspect(p.frame, content="1")
  // At t=0.55 (+0.19), Out(Bounce) bounces back to ~0.76 (inside child 0 -> must restore frame 0!).
  let _ = r.step(0.19)
  debug_inspect(p.frame, content="0")
  // At t=1.0 (+0.45), reaches end (frame 1).
  let _ = r.step(0.45)
  debug_inspect((p.frame, r.is_done()), content="(1, true)")
  // Rewinding BEFORE an Animate child's start restores the original pre-animation frame!
  let wait_then_anim : @action.Action[Unit] = (@action.Wait(0.8) +
  Animate([1], dur=0.2)).ease(Out(Bounce))
  let p2 = @action.Props(frame=5)
  let r2 = wait_then_anim.run(p2)
  let _ = r2.step(0.36) // enters Animate([1]) -> frame 1
  debug_inspect(p2.frame, content="1")
  let _ = r2.step(0.19) // bounces back before 0.8 -> restores original frame 5!
  debug_inspect(p2.frame, content="5")
  let _ = r2.step(0.45) // finishes at frame 1
  debug_inspect((p2.frame, r2.is_done()), content="(1, true)")
  // In(Back) easing produces negative progress near t=0, which must clamp to frames[0]
  // rather than jumping back to the pre-animation frame.
  let back_anim : @action.Action[Unit] = @action.Animate([1, 2, 3], dur=1.0).ease(
    In(Back(overshoot=1.7)),
  )
  let p3 = @action.Props(frame=9)
  let r3 = back_anim.run(p3)
  let _ = r3.step(0.1)
  debug_inspect(p3.frame, content="1")
}
