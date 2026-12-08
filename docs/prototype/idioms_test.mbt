///|
struct Spinner {
  speed : Double
}

///|
impl @idioms.Behavior for Spinner with update(self, world, id, dt) {
  guard world.pos(id) is Some(p) else { return }
  world.set_pos(id, { x: p.x + self.speed * dt, y: p.y }) |> ignore
}

///|
test "actions are data" {
  let a = @idioms.Action::MoveBy({ x: 100, y: 0 }, dur=1.0, ease=Linear) +
    Wait(0.5) +
    (FadeTo(0, dur=0.2) | Emit("hit"))
  debug_inspect(a.duration(), content=(#|1.7
  ))
  debug_inspect(a.offset_at(0.5), content=(#|{ x: 50, y: 0 }
  ))
  debug_inspect(a.times(3).offset_at(4.0), content=(#|{ x: 260, y: 0 }
  ))
  debug_inspect(a, content=(
    
    #|Seq(
    #|  [
    #|    MoveBy({ x: 100, y: 0 }, dur=1, ease=Linear),
    #|    Wait(0.5),
    #|    Par([FadeTo(0, dur=0.2), Emit("hit")]),
    #|  ],
    #|)
  ))
}

///|
test "arena + generational ids + behaviors" {
  let w = @idioms.World::new()
  let root = w.spawn()
  let child = w.spawn(parent=root)
  w..set_pos(child, { x: 1, y: 2 }) |> ignore
  w.add_behavior(child, Spinner::{ speed: 10 })
  w.tick(0.5)
  debug_inspect(w.pos(child), content=(#|Some({ x: 6, y: 2 })
  ))
  w.despawn(root)
  let reused = w.spawn()
  debug_inspect((w.is_alive(child), w.is_alive(reused), w.pos(child)), content=(#|(false, true, None)
  ))
}

///|
test "batching is a pure function" {
  let cmds : Array[@idioms.DrawCmd] = [
    Quad(tex=1, pos={ x: 0, y: 0 }),
    Quad(tex=1, pos={ x: 1, y: 0 }),
    Quad(tex=2, pos={ x: 2, y: 0 }),
    Quad(tex=1, pos={ x: 3, y: 0 }),
  ]
  debug_inspect(@idioms.batch(cmds), content=(#|[{ tex: 1, count: 2 }, { tex: 2, count: 1 }, { tex: 1, count: 1 }]
  ))
}
