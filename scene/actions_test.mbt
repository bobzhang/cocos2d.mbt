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
