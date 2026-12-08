///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
fn director() -> @director.Director[String] {
  @director.Director::new(@render.Camera2D(@math.Size(100, 100)))
}

///|
/// Tick `n` frames of `dt` seconds.
fn run(d : @director.Director[String], n : Int32, dt~ : Double = 0.1) -> Unit {
  for _ in 0..<n {
    ignore(d.tick(dt))
  }
}

///|
test "scripts wait on game time, interleaved with frames" {
  let d = director()
  let log = []
  let _ = d.script(() => {
    log.push("start t=\{d.time()}")
    d.wait(0.25)
    log.push("after 0.25 t=\{d.time()}")
    d.wait(0.5)
    log.push("after 0.5 more t=\{d.time()}")
  })
  run(d, 10)
  debug_inspect(
    log,
    content=(
      #|[
      #|  "start t=0",
      #|  "after 0.25 t=0.30000000000000004",
      #|  "after 0.5 more t=0.7999999999999999",
      #|]
    ),
  )
}

///|
test "pause and time scale apply to scripts" {
  let d = director()
  let log = []
  let _ = d.script(() => {
    d.wait(1.0)
    log.push("woke at frame \{d.frame()}")
  })
  run(d, 5) // 0.5 s
  d.set_paused(true)
  run(d, 50) // nothing happens while paused
  d.set_paused(false)
  d.set_time_scale(0.5)
  run(d, 9) // 0.45 s of game time: not yet
  debug_inspect(
    log,
    content=(
      #|[]
    ),
  )
  run(d, 1)
  debug_inspect(
    log,
    content=(
      #|["woke at frame 65"]
    ),
  )
}

///|
test "next_frame runs once per frame; wait(0) can't spin" {
  let d = director()
  let ticks = Ref(0)
  let _ = d.script(() => {
    for ;; {
      ticks.val += 1
      d.wait(0.0)
    }
  })
  run(d, 3)
  inspect(
    ticks.val,
    content=(
      #|4
    ),
  ) // the initial run + one per frame
}

///|
test "play waits for an action, then the script continues" {
  let d = director()
  let n = d.scene.spawn(name="n")
  let log = []
  let _ = d.script(() => {
    d.play(n, @action.MoveBy(v(10, 0), dur=0.3) + Emit("moved"))
    log.push("done at t=\{d.time()} x=\{d.scene.node(n).pos().x}")
  })
  let events = []
  for _ in 0..<6 {
    events.append(d.tick(0.1).map(e => e.1))
  }
  debug_inspect(
    (log, events),
    content=(
      #|(["done at t=0.30000000000000004 x=10"], ["moved"])
    ),
  )
}

///|
test "destroying the owner cancels the script; defer still runs" {
  let d = director()
  let enemy = d.scene.spawn(name="enemy")
  let log = []
  let id = d.script(owner=enemy, () => {
    defer log.push("cleanup")
    for ;; {
      d.wait(0.1)
      log.push("tick")
    }
  })
  run(d, 2)
  d.scene.destroy(enemy)
  run(d, 3)
  debug_inspect(
    (log, d.is_running(id)),
    content=(
      #|(["tick", "tick", "cleanup"], false)
    ),
  )
}

///|
test "cancel(id) stops a script; catch can't swallow cancellation" {
  let d = director()
  let log = []
  let id = d.script(() => {
    defer log.push("cleanup")
    d.wait(10.0) catch {
      _ => log.push("caught?!") // not reached: cancellation isn't an error
    }
    log.push("after wait?!")
  })
  d.cancel(id)
  run(d, 1)
  debug_inspect(
    (log, d.is_running(id), d.take_errors().length()),
    content=(
      #|(["cleanup"], false, 0)
    ),
  )
}

///|
suberror Boom {
  Boom(String)
}

///|
test "script errors are collected, the game keeps going" {
  let d = director()
  let _ = d.script(() => {
    d.wait(0.1)
    raise Boom("no ammo")
  })
  run(d, 2)
  let errs = d.take_errors()
  debug_inspect(
    errs.map(e => e is Boom::Boom(_)),
    content=(
      #|[true]
    ),
  )
  inspect(
    d.take_errors().length(),
    content=(
      #|0
    ),
  )
}

///|
test "scripts can start scripts" {
  let d = director()
  let log = []
  let _ = d.script(() => {
    for i in 0..<3 {
      let _ = d.script(() => {
        d.wait(0.2)
        log.push("child \{i} at frame \{d.frame()}")
      })
      d.wait(0.1)
    }
  })
  run(d, 6)
  debug_inspect(
    log,
    content=(
      #|["child 0 at frame 2", "child 1 at frame 3", "child 2 at frame 4"]
    ),
  )
}

///|
test "input: screen pixels → world; while paused only menu listeners" {
  // 100×100 viewport showing world (0..100, 0..100): screen y is flipped.
  let d = director()
  let button = d.scene.spawn(
    visual=Solid,
    pos=v(10, 70),
    size=@math.Size(20, 20),
  )
  let enemy = d.scene.spawn(
    visual=Solid,
    pos=v(10, 70),
    size=@math.Size(20, 20),
    z=-1,
  )
  let log = []
  let _ = d.input.on_node(
    button,
    ev => {
      log.push("menu button \{Repr(ev.pos())}")
      Consume
    },
    while_paused=true,
  )
  let _ = d.input.on_node(enemy, _ => {
    log.push("gameplay?!")
    Consume
  })
  d.set_paused(true)
  d.post(PointerDown(id=0, pos=v(15, 15))) // screen (15, 15) = world (15, 85)
  d.post(PointerUp(id=0, pos=v(15, 50)))
  let _ = d.tick(0.016)
  debug_inspect(
    log,
    content=(
      #|[
      #|  "menu button Some({ x: 15, y: 85 })",
      #|  "menu button Some({ x: 15, y: 50 })",
      #|]
    ),
  )
}

///|
test "a per-frame script polling the keyboard" {
  let d = director()
  let player = d.scene.spawn(name="player")
  let _ = d.script(owner=player, () => {
    for ;; {
      d.next_frame()
      let dx = d.input.axis(Left, Right) * 50.0 * 0.1
      let p = d.scene.node(player).pos()
      d.scene.node(player).set_pos(v(p.x + dx, p.y))
    }
  })
  d.post(KeyDown(Right, repeat=false))
  run(d, 4)
  d.post(KeyUp(Right))
  run(d, 4)
  debug_inspect(
    d.scene.node(player).pos(),
    content=(
      #|{ x: 20, y: 0 }
    ),
  )
}

///|
test "wait_until resumes at most once per frame" {
  let d = director()
  let n = Ref(0)
  let _ = d.script(() => {
    for ;; {
      d.wait_until(() => true)
      n.val += 1
    }
  })
  run(d, 3)
  inspect(
    n.val,
    content=(
      #|3
    ),
  ) // one per frame, not two
}

///|
test "a script that cancels itself unwinds at its next wait, immediately" {
  let d = director()
  let log = []
  let me : Ref[@director.ScriptId?] = Ref(None)
  me.val = Some(
    d.script(() => {
      defer log.push("cleanup")
      d.wait(0.1)
      log.push("cancelling myself")
      if me.val is Some(id) {
        d.cancel(id)
      }
      d.wait(0.1) // unwinds right here
      log.push("unreachable")
    }),
  )
  run(d, 2)
  debug_inspect(
    log,
    content=(
      #|["cancelling myself", "cleanup"]
    ),
  )
}

///|
test "cancelling a script stops the action it is playing" {
  let d = director()
  let n = d.scene.spawn(name="n")
  let id = d.script(() => d.play(n, @action.MoveBy(v(100, 0), dur=1.0)))
  run(d, 2)
  d.cancel(id)
  inspect(
    d.is_running(id),
    content=(
      #|false
    ),
  ) // false right away
  run(d, 10)
  debug_inspect(
    (d.scene.node(n).pos(), d.actions.length()),
    content=(
      #|({ x: 20, y: 0 }, 0)
    ),
  )
}

///|
test "a script owned by a dead node never starts" {
  let d = director()
  let n = d.scene.spawn(name="n")
  d.scene.destroy(n)
  let ran = Ref(false)
  let id = d.script(owner=n, () => ran.val = true)
  debug_inspect(
    (ran.val, d.is_running(id)),
    content=(
      #|(false, false)
    ),
  )
}

///|
test "while paused, cancelled scripts still unwind" {
  let d = director()
  let log = []
  let id = d.script(() => {
    defer log.push("cleanup")
    d.wait(100.0)
  })
  d.set_paused(true)
  d.cancel(id)
  run(d, 1)
  debug_inspect(
    log,
    content=(
      #|["cleanup"]
    ),
  )
}

///|
test "bad numbers are tamed" {
  let d = director()
  let log = []
  let _ = d.script(() => {
    d.wait(@double.not_a_number) // treated as 0: next frame
    log.push("woke at frame \{d.frame()}")
  })
  d.set_time_scale(@double.not_a_number)
  ignore(d.tick(@double.not_a_number))
  ignore(d.tick(-5.0))
  ignore(d.tick(0.1))
  debug_inspect(
    (log, d.time(), d.time_scale()),
    content=(
      #|(["woke at frame 3"], 0.1, 1)
    ),
  )
}

///|
test "focus lost cancels a drag and releases keys" {
  let d = director()
  let box = d.scene.spawn(visual=Solid, pos=v(0, 0), size=@math.Size(100, 100))
  let log = []
  let _ = d.input.on_node(box, ev => {
    log.push(Repr(ev).to_string())
    Consume
  })
  d.post(PointerDown(id=1, pos=v(50, 50)))
  d.post(KeyDown(Up, repeat=false))
  ignore(d.tick(0.1))
  d.post(PointerMove(id=1, pos=v(60, 50))) // queued before the blur: dropped
  d.focus_lost()
  ignore(d.tick(0.1))
  debug_inspect(
    (log.length(), log[log.length() - 1], d.input.is_down(Up)),
    content=(
      #|(3, "PointerCancel(id=1)", false)
    ),
  )
}
