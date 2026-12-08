///|
fn img() -> @scene.Image {
  @scene.Image(@arena.Handle::from_raw(0), @math.Size(8, 8))
}

///|
/// Particles that stand still and live long: easy to count and locate.
fn still() -> @particles.Emitter {
  {
    ..@particles.Emitter::default(),
    rate: 10,
    life: @particles.Range(100),
    speed: @particles.Range(0),
    start_size: @particles.Range(20),
    end_size: @particles.Range(20),
    end_color: @math.white,
  }
}

///|
fn step(ps : @particles.ParticleSystem, n : Int32, dt~ : Double = 0.1) -> Unit {
  for _ in 0..<n {
    @scene.Draw::update(ps, {
      dt,
      world: @math.identity,
      parent: @math.identity,
    })
  }
}

///|
test "rate, duration, cap, burst" {
  let ps = @particles.ParticleSystem::new(still(), img(), seed=1)
  step(ps, 10)
  inspect(
    ps.count(),
    content=(
      #|10
    ),
  ) // 10/s for 1 s
  let timed = @particles.ParticleSystem::new(
    { ..still(), duration: Some(0.5), },
    img(),
    seed=1,
  )
  step(timed, 10)
  inspect(
    timed.count(),
    content=(
      #|5
    ),
  ) // only during the first 0.5 s
  let capped = @particles.ParticleSystem::new(
    { ..still(), rate: 1000, max_particles: 25, },
    img(),
    seed=1,
  )
  step(capped, 3)
  inspect(
    capped.count(),
    content=(
      #|25
    ),
  )
  capped.stop()
  capped.burst(5) // bursts ignore `rate` but not the cap
  step(capped, 1)
  inspect(
    capped.count(),
    content=(
      #|25
    ),
  )
}

///|
test "particles die after their life; a stopped system finishes" {
  let ps = @particles.ParticleSystem::new(
    { ..still(), life: @particles.Range(0.3), duration: Some(0.2), },
    img(),
    seed=2,
  )
  step(ps, 2)
  debug_inspect(
    (ps.count(), ps.is_done()),
    content=(
      #|(2, false)
    ),
  )
  step(ps, 5)
  debug_inspect(
    (ps.count(), ps.is_done()),
    content=(
      #|(0, true)
    ),
  )
}

///|
test "seeded systems repeat exactly" {
  let draw = (seed : Int32) => {
    let s = @scene.Scene::new()
    let ps = @particles.ParticleSystem::new(@particles.galaxy(), img(), seed~)
    let _ = @particles.spawn(s, ps, pos=@math.Vec2(50, 50))
    for _ in 0..<20 {
      s.update(1.0 / 30.0)
    }
    s.draw_commands()
  }
  assert_true(draw(7) == draw(7))
  assert_true(draw(7) != draw(8))
}

///|
test "world-space particles stay behind; local ones move with the emitter" {
  let frame = (space : @particles.Space) => {
    let s = @scene.Scene::new()
    let ps = @particles.ParticleSystem::new(
      { ..still(), rate: 0, space, },
      img(),
      seed=3,
    )
    let n = @particles.spawn(s, ps, pos=@math.Vec2(20, 20))
    ps.burst(1)
    s.update(0.1) // emitted at (20, 20)
    s.node(n).set_pos(@math.Vec2(60, 20)) // then the emitter moves
    s.update(0.1)
    let cam = @render.Camera2D(@math.Size(80, 40), center=@math.Vec2(40, 20))
    s.render(cam).to_ascii(cols=16, rows=4)
  }
  inspect(
    "world:\n\{frame(World)}\nlocal:\n\{frame(Local)}",
    content=(
      #|world:
      #|................
      #|..AAAA..........
      #|..AAAA..........
      #|................
      #|local:
      #|................
      #|..........AAAA..
      #|..........AAAA..
      #|................
    ),
  )
}

///|
test "the Director steps particle systems" {
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 100)),
  )
  let ps = @particles.ParticleSystem::new(still(), img(), seed=4)
  let _ = @particles.spawn(d.scene, ps, pos=@math.Vec2(50, 50))
  for _ in 0..<5 {
    ignore(d.tick(0.1))
  }
  inspect(
    ps.count(),
    content=(
      #|5
    ),
  )
  d.set_paused(true)
  ignore(d.tick(0.1))
  inspect(
    ps.count(),
    content=(
      #|5
    ),
  ) // paused: no emission
}

///|
test "relative space: particles scroll with the parent, not the emitter" {
  let frame = (space : @particles.Space) => {
    let s = @scene.Scene::new()
    let layer = s.spawn(name="scrolling layer")
    let ps = @particles.ParticleSystem::new(
      { ..still(), rate: 0, space, },
      img(),
      seed=5,
    )
    let n = @particles.spawn(s, ps, pos=@math.Vec2(20, 20), parent=layer)
    ps.burst(1)
    s.update(0.1) // emitted at (20, 20)
    s.node(layer).set_pos(@math.Vec2(40, 0)) // the map scrolls
    s.update(0.1)
    ignore(n)
    let cam = @render.Camera2D(@math.Size(80, 40), center=@math.Vec2(40, 20))
    s.render(cam).to_ascii(cols=16, rows=4)
  }
  inspect(
    "world:\n\{frame(World)}\nrelative:\n\{frame(Relative)}",
    content=(
      #|world:
      #|................
      #|..AAAA..........
      #|..AAAA..........
      #|................
      #|relative:
      #|................
      #|..........AAAA..
      #|..........AAAA..
      #|................
    ),
  )
}

///|
test "a mirrored emitter shoots the other way" {
  let s = @scene.Scene::new()
  let ps = @particles.ParticleSystem::new(
    {
      ..still(),
      rate: 0,
      angle: @particles.Range(0), // to the right
      speed: @particles.Range(100),
    },
    img(),
    seed=6,
  )
  let n = @particles.spawn(s, ps, pos=@math.Vec2(40, 20))
  s.node(n).set_scale(@math.Vec2(-1, 1)) // facing left
  ps.burst(1)
  s.update(0.0)
  s.update(0.1) // moves 10 units
  let cmds = s.draw_commands()
  guard cmds is [Quad(_, q)] else { fail("one particle") }
  inspect(
    (q[0].x + q[2].x) / 2.0,
    content=(
      #|30
    ),
  ) // centre x: 40 - 10
}

///|
test "damping is the same at any frame rate; restart clears" {
  let run = (steps : Int32) => {
    let ps = @particles.ParticleSystem::new(
      {
        ..still(),
        rate: 0,
        angle: @particles.Range(0),
        speed: @particles.Range(100),
        damping: 0.5,
      },
      img(),
      seed=7,
    )
    let s = @scene.Scene::new()
    let _ = @particles.spawn(s, ps, pos=@math.zero)
    ps.burst(1)
    s.update(0.0)
    for _ in 0..<steps {
      s.update(1.0 / steps.to_double())
    }
    let cmds = s.draw_commands()
    guard cmds is [Quad(_, q)] else { abort("one particle") }
    let x = (q[0].x + q[2].x) / 2.0
    ps.restart()
    (x, ps.count())
  }
  // Distance covered in one second barely depends on the step size, and the
  // velocity halves per second either way.
  let (coarse, left) = run(4)
  let (fine, _) = run(240)
  inspect(
    (coarse - fine).abs() < 6.0,
    content=(
      #|true
    ),
  )
  inspect(
    left,
    content=(
      #|0
    ),
  )
}

///|
test "systems without a seed differ from each other" {
  let pattern = () => {
    let s = @scene.Scene::new()
    let ps = @particles.ParticleSystem::new(@particles.sparkle(), img())
    let _ = @particles.spawn(s, ps, pos=@math.zero)
    for _ in 0..<3 {
      s.update(0.05)
    }
    s.draw_commands()
  }
  assert_true(pattern() != pattern())
}
