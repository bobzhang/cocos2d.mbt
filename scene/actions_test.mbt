///|
test "several actions on one node, events tagged with the node" {
  let s = @scene.Scene::new()
  let n = s.spawn(name="n")
  let acts : @scene.Actions[String] = @scene.Actions::new()
  let _ = acts.run(s, n, @action.MoveBy(v(100, 0), dur=1.0) + Emit("moved"))
  let fade = acts.run(s, n, @action.FadeTo(0.0, dur=2.0) + Emit("faded"))
  let _ = acts.step(s, 1.0)
  debug_inspect(
    (s.node(n).pos(), s.node(n).opacity(), acts.length()),
    content=(
      #|({ x: 100, y: 0 }, 0.5, 1)
    ),
  )
  acts.stop(fade)
  debug_inspect(
    (acts.step(s, 5.0), acts.length(), s.node(n).opacity()),
    content=(
      #|([], 0, 0.5)
    ),
  )
}

///|
test "remove_self mid-sequence: later steps are harmless, the event still fires" {
  let s = @scene.Scene::new()
  let n = s.spawn(name="n")
  let acts : @scene.Actions[String] = @scene.Actions::new()
  let _ = acts.run(
    s,
    n,
    @action.Wait(0.5) + RemoveSelf + MoveBy(v(1, 1), dur=1.0) + Emit("gone"),
  )
  let events = acts.step(s, 10.0)
  debug_inspect(
    (events.map(e => e.1), s.is_alive(n), acts.length()),
    content=(
      #|(["gone"], false, 0)
    ),
  )
}

///|
test "destroying a parent drops its children's actions in the same step" {
  let s = @scene.Scene::new()
  let parent = s.spawn(name="parent")
  let child = s.spawn(parent~, name="child")
  let acts : @scene.Actions[String] = @scene.Actions::new()
  let _ = acts.run(s, parent, @action.Emit("parent dies") + RemoveSelf)
  let _ = acts.run(s, child, @action.Emit("child should not speak"))
  let events = acts.step(s, 0.0)
  debug_inspect(
    (events.map(e => e.1), s.is_alive(child), acts.length()),
    content=(
      #|(["parent dies"], false, 0)
    ),
  )
}

///|
test "actions drive the rendered frame" {
  let s = @scene.Scene::new()
  let box = s.spawn(visual=Solid, size=@math.Size(20, 20))
  let acts : @scene.Actions[Unit] = @scene.Actions::new()
  let _ = acts.run(
    s,
    box,
    @action.MoveBy(v(80, 0), dur=1.0) | FadeTo(0.0, dur=2.0),
  )
  let cam = @render.Camera2D(@math.Size(100, 20))
  let frames = []
  for _ in 0..<3 {
    frames.push(s.render(cam).to_ascii(cols=10, rows=2))
    let _ = acts.step(s, 1.0)
  }
  inspect(
    frames.join("\n--\n"),
    content=(
      #|##........
      #|##........
      #|--
      #|........##
      #|........##
      #|--
      #|..........
      #|..........
    ),
  )
}

///|
test "sprite-frame animation swaps images through Animate and reversed" {
  let s = @scene.Scene::new()
  let f0 = @scene.Image(@arena.Handle::from_raw(0), @math.Size(20, 20))
  let f1 = @scene.Image(@arena.Handle::from_raw(1), @math.Size(20, 20))
  let f2 = @scene.Image(@arena.Handle::from_raw(2), @math.Size(20, 20))
  let hero = s.spawn(visual=Sprite(f0), pos=v(10, 10))
  s.node(hero).set_frames([f0, f1, f2])
  let acts : @scene.Actions[Unit] = @scene.Actions::new()
  let anim : @action.Action[Unit] = @action.animate(3, dur=0.3)
  let _ = acts.run(s, hero, anim + anim.reversed())
  let cam = @render.Camera2D(@math.Size(20, 20))
  let snaps = []
  for _ in 0..<6 {
    snaps.push(s.render(cam).to_ascii(cols=2, rows=1))
    let _ = acts.step(s, 0.1)
  }
  debug_inspect(
    snaps,
    content=(
      #|["AA", "BB", "CC", "CC", "BB", "AA"]
    ),
  )
  // Out-of-bounds set_frame is a safe no-op.
  s.node(hero).set_frame(99)
  s.node(hero).set_frame(-1)
  inspect(s.render(cam).to_ascii(cols=2, rows=1), content="AA")
  // Rewinding an eased Wait + Animate restores the sprite's original frame via Target::frame.
  s.node(hero).set_frame(2)
  let _ = acts.run(
    s,
    hero,
    (@action.Wait(0.8) + Animate([0], dur=0.2)).ease(Out(Bounce)),
  )
  let _ = acts.step(s, 0.36)
  debug_inspect(s.node(hero).frame(), content="Some(0)")
  let _ = acts.step(s, 0.19)
  debug_inspect(s.node(hero).frame(), content="Some(2)")
  inspect(s.render(cam).to_ascii(cols=2, rows=1), content="CC")
}
