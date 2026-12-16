///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
/// Two overlapping 100×100 boxes: `back` at (0,0), `front` at (50,50).
fn boxes() -> (@scene.Scene, @scene.NodeId, @scene.NodeId) {
  let s = @scene.Scene::new()
  let back = s.spawn(visual=Solid, size=@math.Size(100, 100), name="back")
  let front = s.spawn(
    visual=Solid,
    pos=v(50, 50),
    size=@math.Size(100, 100),
    name="front",
  )
  (s, back, front)
}

///|
/// A listener that logs what it sees and answers `outcome`.
fn logger(
  log : Array[String],
  name : String,
  outcome : @input.Outcome,
) -> (@input.InputEvent) -> @input.Outcome {
  ev => {
    let kind = match ev {
      PointerDown(_) => "down"
      PointerMove(_) => "move"
      PointerUp(_) => "up"
      PointerCancel(_) => "cancel"
      PointerHover(_) => "hover"
      KeyDown(_) => "keydown"
      KeyUp(_) => "keyup"
      Wheel(_) => "wheel"
    }
    log.push("\{name}:\{kind}")
    outcome
  }
}

///|
test "priority: early, then nodes front to back under the pointer, then late" {
  let (s, back, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on(Late(0), logger(log, "late", Pass))
  let _ = input.on_node(back, logger(log, "back", Pass))
  let _ = input.on_node(front, logger(log, "front", Pass))
  let _ = input.on(Early(5), logger(log, "early5", Pass))
  let _ = input.on(Early(1), logger(log, "early1", Pass))
  input.dispatch(s, PointerDown(id=0, pos=v(75, 75))) // over both boxes
  input.dispatch(s, PointerUp(id=0, pos=v(75, 75)))
  input.dispatch(s, PointerDown(id=0, pos=v(10, 10))) // over `back` only
  debug_inspect(
    log,
    content=(
      #|[
      #|  "early1:down",
      #|  "early5:down",
      #|  "front:down",
      #|  "back:down",
      #|  "late:down",
      #|  "early1:down",
      #|  "early5:down",
      #|  "back:down",
      #|  "late:down",
      #|]
    ),
  )
}

///|
test "consume stops the event and claims the pointer for the whole drag" {
  let (s, back, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(back, logger(log, "back", Pass))
  let _ = input.on_node(front, logger(log, "front", Consume))
  let _ = input.on(Late(0), logger(log, "late", Pass))
  input.dispatch(s, PointerDown(id=7, pos=v(75, 75)))
  input.dispatch(s, PointerMove(id=7, pos=v(500, 500))) // dragged far away
  input.dispatch(s, PointerUp(id=7, pos=v(500, 500)))
  // Moves of an unclaimed pointer go to nobody; hovering is hit-tested.
  input.dispatch(s, PointerMove(id=7, pos=v(10, 10)))
  input.dispatch(s, PointerHover(id=7, pos=v(10, 10)))
  debug_inspect(
    log,
    content=(
      #|["front:down", "front:move", "front:up", "back:hover", "late:hover"]
    ),
  )
}

///|
test "multi-touch: each pointer has its own claim" {
  let (s, back, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(back, logger(log, "back", Consume))
  let _ = input.on_node(front, logger(log, "front", Consume))
  input.dispatch(s, PointerDown(id=1, pos=v(10, 10))) // back
  input.dispatch(s, PointerDown(id=2, pos=v(140, 140))) // front
  input.dispatch(s, PointerMove(id=1, pos=v(140, 140))) // still back's
  input.dispatch(s, PointerCancel(id=2))
  debug_inspect(
    log,
    content=(
      #|["back:down", "front:down", "back:move", "front:cancel"]
    ),
  )
}

///|
test "hidden or destroyed nodes don't get events; their listeners go away" {
  let (s, back, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(back, logger(log, "back", Pass))
  let _ = input.on_node(front, logger(log, "front", Pass))
  s.node(front).set_visible(false)
  input.dispatch(s, PointerDown(id=0, pos=v(75, 75)))
  s.destroy(back)
  input.dispatch(s, PointerDown(id=0, pos=v(10, 10)))
  debug_inspect(
    (log, input.length()),
    content=(
      #|(["back:down"], 1)
    ),
  )
}

///|
test "keys go to every node listener front to back, plus polling" {
  let (s, back, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(back, logger(log, "back", Pass))
  let _ = input.on_node(front, logger(log, "front", Pass))
  input.dispatch(s, KeyDown(Space, repeat=false))
  debug_inspect(
    (input.is_down(Space), input.pressed(Space)),
    content=(
      #|(true, true)
    ),
  )
  input.end_frame()
  input.dispatch(s, KeyDown(Space, repeat=true)) // auto-repeat
  debug_inspect(
    (input.is_down(Space), input.pressed(Space)),
    content=(
      #|(true, false)
    ),
  )
  input.dispatch(s, KeyDown(Right, repeat=false))
  inspect(
    input.axis(Left, Right),
    content=(
      #|1
    ),
  )
  input.dispatch(s, KeyUp(Space))
  debug_inspect(
    (input.is_down(Space), input.released(Space)),
    content=(
      #|(false, true)
    ),
  )
  debug_inspect(
    log,
    content=(
      #|[
      #|  "front:keydown",
      #|  "back:keydown",
      #|  "front:keydown",
      #|  "back:keydown",
      #|  "front:keydown",
      #|  "back:keydown",
      #|  "front:keyup",
      #|  "back:keyup",
      #|]
    ),
  )
}

///|
test "listeners can remove themselves and others while handling" {
  let (s, _, _) = boxes()
  let input = @input.Input::new()
  let log = []
  let second : Ref[@input.ListenerId?] = Ref(None)
  let first = input.on(Early(0), _ => {
    log.push("first")
    if second.val is Some(id) {
      input.remove(id)
    }
    Pass
  })
  second.val = Some(input.on(Early(1), logger(log, "second", Pass)))
  input.dispatch(s, KeyDown(Enter, repeat=false))
  input.remove(first)
  input.dispatch(s, KeyDown(Enter, repeat=false))
  debug_inspect(
    (log, input.length()),
    content=(
      #|(["first"], 0)
    ),
  )
}

///|
test "a claimer whose node is hidden or destroyed mid-drag" {
  let (s, back, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(front, logger(log, "front", Consume))
  let _ = input.on_node(back, logger(log, "back", Consume))
  input.dispatch(s, PointerDown(id=1, pos=v(140, 140)))
  s.node(front).set_visible(false)
  input.dispatch(s, PointerMove(id=1, pos=v(141, 141))) // becomes a cancel
  input.dispatch(s, PointerMove(id=1, pos=v(142, 142))) // claim is gone
  input.dispatch(s, PointerDown(id=2, pos=v(10, 10)))
  s.destroy(back)
  input.dispatch(s, PointerUp(id=2, pos=v(10, 10))) // owner gone: dropped
  debug_inspect(
    log,
    content=(
      #|["front:down", "front:cancel", "back:down"]
    ),
  )
}

///|
test "a new press on a still-claimed pointer cancels the old gesture" {
  let (s, _, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(front, logger(log, "front", Consume))
  input.dispatch(s, PointerDown(id=1, pos=v(140, 140)))
  // The `up` was lost (e.g. released outside the window).
  input.dispatch(s, PointerDown(id=1, pos=v(140, 140)))
  debug_inspect(
    log,
    content=(
      #|["front:down", "front:cancel", "front:down"]
    ),
  )
}

///|
test "paused: only while_paused listeners hear events" {
  let (s, _, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(front, logger(log, "gameplay", Consume))
  let _ = input.on(Early(0), logger(log, "menu", Pass), while_paused=true)
  input.dispatch(s, PointerDown(id=1, pos=v(140, 140)), paused=true)
  input.dispatch(s, KeyDown(Escape, repeat=false), paused=true)
  debug_inspect(
    (log, input.is_down(Escape)),
    content=(
      #|(["menu:down", "menu:keydown"], true)
    ),
  ) // polling still tracks keys
}

///|
test "focus lost: claimers get cancel, held keys are released" {
  let (s, _, front) = boxes()
  let input = @input.Input::new()
  let log = []
  let _ = input.on_node(front, logger(log, "front", Consume))
  input.dispatch(s, PointerDown(id=3, pos=v(140, 140)))
  input.dispatch(s, KeyDown(Left, repeat=false))
  input.focus_lost(s)
  input.dispatch(s, PointerMove(id=3, pos=v(145, 145))) // no longer claimed
  debug_inspect(
    (log, input.is_down(Left), input.pointer(3)),
    content=(
      #|(
      #|  ["front:down", "front:keydown", "front:cancel"],
      #|  false,
      #|  Some({ x: 145, y: 145 }),
      #|)
    ),
  )
}

///|
test "sub-frame key tap keeps is_down and axis active for that frame" {
  let (s, _, _) = boxes()
  let input = @input.Input::new()
  // KeyDown + KeyUp arriving in the same frame before gameplay polls.
  input.dispatch(s, KeyDown(Right, repeat=false))
  input.dispatch(s, KeyUp(Right))
  debug_inspect(
    (
      input.is_down(Right),
      input.pressed(Right),
      input.released(Right),
      input.axis(Left, Right),
    ),
    content=(
      #|(true, true, true, 1)
    ),
  )
  // Next frame: no longer down.
  input.end_frame()
  debug_inspect(
    (
      input.is_down(Right),
      input.pressed(Right),
      input.released(Right),
      input.axis(Left, Right),
    ),
    content=(
      #|(false, false, false, 0)
    ),
  )
  // A held key released on a subsequent frame is immediately up.
  input.dispatch(s, KeyDown(Left, repeat=false))
  input.end_frame()
  input.dispatch(s, KeyUp(Left))
  debug_inspect(
    (input.is_down(Left), input.released(Left)),
    content=(
      #|(false, true)
    ),
  )
}
