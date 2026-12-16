///|
test "fixed timestep accumulator, cap, and fixed_alpha" {
  let d = director()
  d.set_fixed_step(0.05, max_steps=3)
  let steps = Ref(0)
  let dts = []
  let _ = d.add_fixed_system(step => {
    steps.val += 1
    dts.push(step)
  })
  // 0.025s: half a fixed step -> 0 steps, alpha = 0.5
  ignore(d.tick(0.025))
  debug_inspect(
    (steps.val, d.fixed_alpha()),
    content=(
      #|(0, 0.5)
    ),
  )
  // Another 0.05s (total 0.075s): 1 step, 0.025s left -> alpha ~ 0.5
  ignore(d.tick(0.05))
  assert_eq(steps.val, 1)
  assert_true((d.fixed_alpha() - 0.5).abs() < 1.0e-12)
  // Spike of 0.5s (clamped by max_dt=0.1 -> actually set max_dt=1.0 to test cap)
  d.set_max_dt(1.0)
  ignore(d.tick(0.5)) // 10 steps worth, capped at max_steps=3, excess dropped
  debug_inspect(
    (steps.val, d.fixed_alpha(), dts.length()),
    content=(
      #|(4, 0, 4)
    ),
  )
  // Paused freezes fixed systems and alpha.
  ignore(d.tick(0.025))
  d.set_paused(true)
  ignore(d.tick(0.1))
  debug_inspect(
    (steps.val, d.fixed_alpha()),
    content=(
      #|(4, 0.5)
    ),
  )
  // Disabling fixed step resets alpha to 0.
  d.set_paused(false)
  d.set_fixed_step(0.0)
  ignore(d.tick(0.1))
  debug_inspect(
    (steps.val, d.fixed_alpha()),
    content=(
      #|(4, 0)
    ),
  )
}

///|
test "fixed system self-removal" {
  let d = director()
  d.set_fixed_step(0.05)
  let count = Ref(0)
  let id_ref : Ref[@director.FixedSystemId?] = Ref(None)
  id_ref.val = Some(
    d.add_fixed_system(_dt => {
      count.val += 1
      if count.val == 2 {
        if id_ref.val is Some(id) {
          d.remove_fixed_system(id)
        }
      }
    }),
  )
  ignore(d.tick(0.2)) // 4 fixed steps worth, stops after 2
  inspect(
    count.val,
    content=(
      #|2
    ),
  )
}

///|
/// Run a seeded fixed-step simulation with an input log and collect `RenderPlan`s.
fn run_deterministic_sim(
  seed_int : Int32,
  frame_dts : Array[Double],
  input_log : Array[(Int32, @input.InputEvent)],
) -> Array[@render.RenderPlan] {
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(160, 120)),
  )
  d.set_fixed_step(1.0 / 60.0)
  let rng = @random.Rand::chacha8(
    seed=Bytes::makei(32, i => (seed_int >> (i % 4 * 8)).to_byte()),
  )
  let player = d.scene.spawn(
    visual=Solid,
    pos=v(80, 20),
    size=@math.Size(12, 12),
    color=@math.Color(0.2, 0.9, 0.4),
  )
  let prev_px = Ref(80.0)
  let curr_px = Ref(80.0)
  let vx = Ref(0.0)
  let enemies : Array[(@scene.NodeId, Double, Double, Double, Double)] = []
  let tick_count = Ref(0)
  let _ = d.add_fixed_system(step => {
    tick_count.val += 1
    prev_px.val = curr_px.val
    let dir = d.input.axis(Left, Right)
    vx.val = vx.val * 0.9 + dir * 200.0 * step
    curr_px.val = (curr_px.val + vx.val * step).clamp(min=8.0, max=140.0)
    if tick_count.val % 5 == 0 {
      let x = rng.double(min=10.0, max=140.0)
      let speed = rng.double(min=20.0, max=60.0)
      let node = d.scene.spawn(
        visual=Solid,
        pos=v(x, 110.0),
        size=@math.Size(8, 8),
        color=@math.Color(0.9, 0.2, 0.3),
      )
      enemies.push((node, x, 110.0, 110.0, speed))
    }
    for i = 0; i < enemies.length(); i = i + 1 {
      let (nid, x, _prev_y, y, speed) = enemies[i]
      let ny = y - speed * step
      enemies[i] = (nid, x, y, ny, speed)
    }
  })
  let plans : Array[@render.RenderPlan] = []
  for frame_idx = 0; frame_idx < frame_dts.length(); frame_idx = frame_idx + 1 {
    for item in input_log {
      if item.0 == frame_idx {
        d.post(item.1)
      }
    }
    ignore(d.tick(frame_dts[frame_idx]))
    let a = d.fixed_alpha()
    let interp_x = prev_px.val + (curr_px.val - prev_px.val) * a
    d.scene.node(player).set_pos(v(interp_x, 20.0))
    for e in enemies {
      let (nid, x, prev_y, curr_y, _) = e
      let iy = prev_y + (curr_y - prev_y) * a
      d.scene.node(nid).set_pos(v(x, iy))
    }
    plans.push(d.render())
  }
  plans
}

///|
test "determinism: same seed + input log produces identical RenderPlans" {
  let dts = [
    0.016, 0.017, 0.016, 0.033, 0.016, 0.02, 0.012, 0.016, 0.016, 0.025, 0.016, 0.016,
  ]
  let log : Array[(Int32, @input.InputEvent)] = [
    (0, KeyDown(Right, repeat=false)),
    (4, KeyUp(Right)),
    (5, KeyDown(Left, repeat=false)),
    (5, KeyUp(Left)), // sub-frame tap!
    (8, KeyDown(Left, repeat=false)),
    (11, KeyUp(Left)),
  ]
  let run1 = run_deterministic_sim(42, dts, log)
  let run2 = run_deterministic_sim(42, dts, log)
  let diff_seed = run_deterministic_sim(99, dts, log)
  let diff_input = run_deterministic_sim(42, dts, [
    (0, KeyDown(Left, repeat=false)),
  ])
  assert_eq(run1, run2)
  assert_not_eq(run1, diff_seed)
  assert_not_eq(run1, diff_input)
}

///|
priv struct TraceBehavior {
  name : String
  log : Array[String]
}

///|
impl @scene.Behavior for TraceBehavior with fn on_enter(self, _scene, _id) {
  self.log.push("\{self.name}:enter")
}

///|
impl @scene.Behavior for TraceBehavior with fn on_update(self, _scene, _id, _dt) {
  self.log.push("\{self.name}:update")
}

///|
impl @scene.Behavior for TraceBehavior with fn on_exit(self, _scene, _id) {
  self.log.push("\{self.name}:exit")
}

///|
test "replace_scene is deferred to end of tick, cancels owned scripts, runs on_exit, keeps unowned scripts" {
  let d = director()
  let log = []
  let n1 = d.scene.spawn(name="n1")
  let _ = d.scene.add_behavior(n1, TraceBehavior::{ name: "s1", log, })
  let owned_id = d.script(owner=n1, () => {
    defer log.push("owned:cleanup")
    for ;; {
      d.wait(0.1)
      log.push("owned:tick")
    }
  })
  let unowned_id = d.script(() => {
    defer log.push("unowned:cleanup")
    for i in 0..<3 {
      d.wait(0.1)
      log.push("unowned:\{i}")
    }
  })
  let s2 = @scene.Scene::new()
  let n2 = s2.spawn(name="n2")
  let _ = s2.add_behavior(n2, TraceBehavior::{ name: "s2", log, })
  // Request replace before tick: old scene still ticks once, then switches at end.
  d.replace_scene(s2, on_enter=() => log.push("s2:on_enter_cb"))
  // Still scene 1 before tick!
  assert_true(d.scene.is_alive(n1))
  ignore(d.tick(0.1))
  // Now scene 2 is active, scene 1 owned script cancelled & cleaned up, s1 exited.
  assert_true(d.scene.is_alive(n2))
  assert_false(d.is_running(owned_id))
  assert_true(d.is_running(unowned_id))
  ignore(d.tick(0.1))
  ignore(d.tick(0.1))
  assert_false(d.is_running(unowned_id))
  debug_inspect(
    log,
    content=(
      #|[
      #|  "s1:enter",
      #|  "s2:enter",
      #|  "owned:tick",
      #|  "unowned:0",
      #|  "s1:update",
      #|  "owned:cleanup",
      #|  "s1:exit",
      #|  "s2:on_enter_cb",
      #|  "unowned:1",
      #|  "s2:update",
      #|  "unowned:2",
      #|  "unowned:cleanup",
      #|  "s2:update",
      #|]
    ),
  )
}

///|
test "push_scene suspends covered scene scripts/actions/input/fixed systems; pop_scene resumes" {
  let d = director()
  d.set_fixed_step(0.1)
  let log = []
  let hero = d.scene.spawn(name="hero", pos=v(0, 0))
  let _ = d.scene.add_behavior(hero, TraceBehavior::{ name: "base", log, })
  let _ = d.add_fixed_system(_dt => log.push("base:fixed"))
  let _ = d.run(hero, @action.MoveBy(v(100, 0), dur=1.0))
  let base_script = d.script(owner=hero, () => {
    defer log.push("base:script_cleanup")
    d.wait(0.2)
    log.push("base:woke")
  })
  // Hold a key on base scene before pushing overlay.
  d.post(KeyDown(Right, repeat=false))
  ignore(d.tick(0.1)) // base time = 0.1, hero.x = 10, key Right down
  assert_true(d.input.is_down(Right))

  // Push pause overlay scene.
  let overlay = @scene.Scene::new()
  let panel = overlay.spawn(name="panel")
  let _ = overlay.add_behavior(panel, TraceBehavior::{ name: "overlay", log, })
  let overlay_script : Ref[@director.ScriptId?] = Ref(None)
  d.push_scene(overlay, on_enter=() => {
    overlay_script.val = Some(
      d.script(owner=panel, () => {
        defer log.push("overlay:script_cleanup")
        for ;; {
          d.wait(0.1)
          log.push("overlay:tick")
        }
      }),
    )
  })
  ignore(d.tick(0.05)) // commits push at end of tick (base time = 0.15, hero.x = 15)
  assert_eq(d.scene_depth(), 2)
  assert_true(d.is_running(base_script)) // suspended, not cancelled

  // Tick 5 frames on overlay (0.5s): base scene must NOT advance!
  run(d, 5, dt=0.1)
  assert_eq(d.scene_depth(), 2)

  // Pop overlay back to base scene.
  d.pop_scene()
  ignore(d.tick(0.01)) // commits pop at end of tick
  assert_eq(d.scene_depth(), 1)
  if overlay_script.val is Some(oid) {
    assert_false(d.is_running(oid))
  }
  // Covered scene's held key was released on push (no stuck key).
  assert_false(d.input.is_down(Right))
  // Base hero stayed frozen at x=15 while covered; base_script still needs 0.05s!
  assert_true((d.scene.node(hero).pos().x - 15.0).abs() < 1.0e-6)

  // One more tick of 0.05s wakes base_script (base time reaches 0.2)!
  ignore(d.tick(0.05))
  assert_true((d.scene.node(hero).pos().x - 20.0).abs() < 1.0e-6)

  // Popping at depth 1 is a safe no-op.
  d.pop_scene()
  ignore(d.tick(0.05))
  assert_eq(d.scene_depth(), 1)
  debug_inspect(
    log,
    content=(
      #|[
      #|  "base:enter",
      #|  "base:fixed",
      #|  "base:update",
      #|  "overlay:enter",
      #|  "base:update",
      #|  "overlay:tick",
      #|  "overlay:update",
      #|  "overlay:tick",
      #|  "overlay:update",
      #|  "overlay:tick",
      #|  "overlay:update",
      #|  "overlay:tick",
      #|  "overlay:update",
      #|  "overlay:tick",
      #|  "overlay:update",
      #|  "overlay:update",
      #|  "overlay:script_cleanup",
      #|  "overlay:exit",
      #|  "base:woke",
      #|  "base:script_cleanup",
      #|  "base:update",
      #|  "base:fixed",
      #|  "base:update",
      #|]
    ),
  )
}

///|
test "transitions: Fade, CrossFade, and Slide golden snapshots" {
  // Build two distinct scenes on a 100x50 camera:
  // Scene A has a left box (x: 0..40), Scene B has a right box (x: 60..100).
  let make_scene_a = () => {
    let s = @scene.Scene::new()
    let _ = s.spawn(
      visual=Solid,
      pos=v(0, 0),
      size=@math.Size(40, 50),
      color=@math.Color(1, 0, 0),
    )
    s
  }
  let make_scene_b = () => {
    let s = @scene.Scene::new()
    let _ = s.spawn(
      visual=Solid,
      pos=v(60, 0),
      size=@math.Size(40, 50),
      color=@math.Color(0, 0, 1),
    )
    s
  }

  // 1. Slide(Left, 0.4) at midpoint t = 0.5:
  // Outgoing (box at 0..40) shifts by -50 -> offscreen left (-50..-10).
  // Use a full-width scene A vs right-half scene B so both are visible at t=0.5!
  let s_full = @scene.Scene::new()
  let _ = s_full.spawn(
    visual=Solid,
    pos=v(0, 0),
    size=@math.Size(100, 50),
    color=@math.Color(1, 0, 0),
  )
  let s_tex = @scene.Scene::new()
  let tex = @arena.Handle::from_raw(0)
  let _ = s_tex.spawn(
    visual=Sprite(@scene.Image(tex, @math.Size(100, 50))),
    pos=v(50, 25),
    size=@math.Size(100, 50),
  )
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 50)),
    scene=s_full,
  )
  d.replace_scene(s_tex, transition=Slide(Left, 0.4))
  ignore(d.tick(0.01)) // commits transition (t = 0.0)
  assert_true(d.in_transition())
  ignore(d.tick(0.1)) // t = 0.25 (max_dt is 0.1)
  inspect(
    d.render().to_ascii(cols=20, rows=4),
    content=(
      #|###############AAAAA
      #|###############AAAAA
      #|###############AAAAA
      #|###############AAAAA
    ),
  )
  ignore(d.tick(0.1)) // t = 0.5
  inspect(
    d.render().to_ascii(cols=20, rows=4),
    content=(
      #|##########AAAAAAAAAA
      #|##########AAAAAAAAAA
      #|##########AAAAAAAAAA
      #|##########AAAAAAAAAA
    ),
  )
  ignore(d.tick(0.1)) // t = 0.75
  ignore(d.tick(0.1)) // t = 1.0 -> finishes transition
  assert_false(d.in_transition())
  inspect(
    d.render().to_ascii(cols=20, rows=4),
    content=(
      #|AAAAAAAAAAAAAAAAAAAA
      #|AAAAAAAAAAAAAAAAAAAA
      #|AAAAAAAAAAAAAAAAAAAA
      #|AAAAAAAAAAAAAAAAAAAA
    ),
  )

  // 2. Fade(black, 0.4): at t=0.25 draws outgoing + overlay; at t=0.75 draws incoming + overlay;
  // outgoing behavior on_exit runs when the transition finishes!
  let log = []
  let sa = make_scene_a()
  let na = sa.spawn(name="a")
  let _ = sa.add_behavior(na, TraceBehavior::{ name: "fade_out", log, })
  let d2 : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 50)),
    scene=sa,
  )
  d2.replace_scene(make_scene_b(), transition=Fade(@math.black, 0.4))
  ignore(d2.tick(0.01))
  assert_true(d2.in_transition())
  // Still transitioning: on_exit not called yet.
  ignore(d2.tick(0.1)) // t = 0.25 -> outgoing (1 quad) + fade overlay (1 quad) = 4 tris
  inspect(
    d2.render().summary(),
    content=(
      #|verts=8 indices=12
      #|draw solid Normal Linear tris=4
    ),
  )
  ignore(d2.tick(0.1)) // t = 0.5
  ignore(d2.tick(0.1)) // t = 0.75 -> incoming (1 quad) + fade overlay (1 quad) = 4 tris
  inspect(
    d2.render().summary(),
    content=(
      #|verts=8 indices=12
      #|draw solid Normal Linear tris=4
    ),
  )
  ignore(d2.tick(0.1)) // t = 1.0 -> finished!
  assert_false(d2.in_transition())
  inspect(
    d2.render().summary(),
    content=(
      #|verts=4 indices=6
      #|draw solid Normal Linear tris=2
    ),
  )
  assert_true(log.contains("fade_out:exit"))

  // 3. CrossFade(0.4): at t=0.5 both scenes drawn with ~50% premultiplied color.
  let d3 : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 50)),
    scene=make_scene_a(),
  )
  d3.replace_scene(make_scene_b(), transition=CrossFade(0.4))
  ignore(d3.tick(0.01))
  ignore(d3.tick(0.1))
  ignore(d3.tick(0.1)) // t = 0.5
  let cf_plan = d3.render()
  inspect(
    cf_plan.summary(),
    content=(
      #|verts=8 indices=12
      #|draw solid Normal Linear tris=4
    ),
  )
  // Both quads have modulated alpha (~128 = 0x80) instead of 0xFF.
  let a0 = (cf_plan.vertices[0].color >> 24) & 0xFFU
  let a1 = (cf_plan.vertices[4].color >> 24) & 0xFFU
  debug_inspect(
    (a0, a1),
    content=(
      #|(128, 128)
    ),
  )
  ignore(d3.tick(0.1))
  ignore(d3.tick(0.1))
  assert_false(d3.in_transition())
}

///|
test "sub-frame key tap works end-to-end in Director::tick" {
  let d = director()
  let seen = []
  let _ = d.script(() => {
    for ;; {
      d.next_frame()
      seen.push((d.input.is_down(Space), d.input.axis(Left, Right)))
    }
  })
  // Tap Space + Right within a single frame.
  d.post(KeyDown(Space, repeat=false))
  d.post(KeyUp(Space))
  d.post(KeyDown(Right, repeat=false))
  d.post(KeyUp(Right))
  ignore(d.tick(0.1))
  // Next frame: no events -> both back to false / 0.
  ignore(d.tick(0.1))
  debug_inspect(
    seen,
    content=(
      #|[(true, 1), (false, 0)]
    ),
  )
}

///|
test "interrupting a transition still runs on_exit on outgoing scene" {
  let log = []
  let s1 = @scene.Scene::new()
  let n1 = s1.spawn(name="n1")
  let _ = s1.add_behavior(n1, TraceBehavior::{ name: "s1", log, })
  let s2 = @scene.Scene::new()
  let n2 = s2.spawn(name="n2")
  let _ = s2.add_behavior(n2, TraceBehavior::{ name: "s2", log, })
  let s3 = @scene.Scene::new()
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 100)),
    scene=s1,
  )
  d.replace_scene(s2, transition=Fade(@math.black, 1.0))
  ignore(d.tick(0.05)) // starts s1 -> s2 transition
  assert_true(d.in_transition())
  // Interrupt mid-transition with s3 (no transition): s1 AND s2 must exit!
  d.replace_scene(s3)
  ignore(d.tick(0.05))
  assert_false(d.in_transition())
  debug_inspect(
    log,
    content=(
      #|[
      #|  "s1:enter",
      #|  "s2:enter",
      #|  "s1:update",
      #|  "s2:update",
      #|  "s1:exit",
      #|  "s2:exit",
      #|]
    ),
  )
}

///|
test "Slide Up and global fixed systems across scene changes" {
  let s1 = @scene.Scene::new()
  let _ = s1.spawn(
    visual=Solid,
    pos=v(0, 0),
    size=@math.Size(100, 100),
    color=@math.Color(1, 0, 0),
  )
  let s2 = @scene.Scene::new()
  let tex = @arena.Handle::from_raw(0)
  let _ = s2.spawn(
    visual=Sprite(@scene.Image(tex, @math.Size(100, 100))),
    pos=v(50, 50),
    size=@math.Size(100, 100),
  )
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 100)),
    scene=s1,
  )
  d.set_fixed_step(0.1)
  let global_hits = Ref(0)
  let local_hits = Ref(0)
  let _ = d.add_fixed_system(_dt => global_hits.val += 1, global=true)
  let _ = d.add_fixed_system(_dt => local_hits.val += 1)
  d.replace_scene(s2, transition=Slide(Up, 0.2))
  ignore(d.tick(0.1)) // runs 1 local + 1 global, then switches to s2
  ignore(d.tick(0.1)) // t = 0.5: top half outgoing (#), bottom half incoming (A)
  inspect(
    d.render().to_ascii(cols=10, rows=4),
    content=(
      #|##########
      #|##########
      #|AAAAAAAAAA
      #|AAAAAAAAAA
    ),
  )
  ignore(d.tick(0.1)) // finishes transition
  debug_inspect(
    (global_hits.val, local_hits.val, d.in_transition()),
    content=(
      #|(3, 1, false)
    ),
  )
}

///|
test "pausing or time_scale=0 during a transition still finishes and delivers while_paused input (B1)" {
  let s1 = @scene.Scene::new()
  let s2 = @scene.Scene::new()
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(100, 100)),
    scene=s1,
  )
  let pause_keys = []
  d.replace_scene(s2, transition=CrossFade(0.3), on_enter=() => {
    let _ = d.input.on(
      Early(0),
      ev => {
        if ev is KeyDown(Space, ..) {
          pause_keys.push("space")
          Consume
        } else {
          Pass
        }
      },
      while_paused=true,
    )
  })
  ignore(d.tick(0.05)) // starts CrossFade(0.3)
  assert_true(d.in_transition())
  d.set_paused(true)
  d.post(KeyDown(Space, repeat=false))
  ignore(d.tick(0.1)) // while_paused listener fires; transition advances on real dt (0.1/0.3)
  assert_eq(pause_keys, ["space"])
  assert_true(d.in_transition())
  ignore(d.tick(0.1)) // 0.2/0.3
  ignore(d.tick(0.1)) // 0.3/0.3 -> finishes even while paused!
  assert_false(d.in_transition())

  // Same for time_scale == 0 during a transition.
  d.set_paused(false)
  d.set_time_scale(0.0)
  d.replace_scene(@scene.Scene::new(), transition=Fade(@math.black, 0.2))
  ignore(d.tick(0.05))
  assert_true(d.in_transition())
  ignore(d.tick(0.1))
  ignore(d.tick(0.1))
  assert_false(d.in_transition())
}

///|
test "unowned script play() wakes cleanly when its scene is replaced or popped (B2)" {
  let d = director()
  let n = d.scene.spawn(name="mover")
  let done = Ref(false)
  let sid = d.script(() => {
    d.play(n, @action.MoveBy(v(50, 0), dur=0.5))
    done.val = true
  })
  ignore(d.tick(0.1))
  assert_false(done.val)
  assert_true(d.is_running(sid))
  d.replace_scene(@scene.Scene::new())
  ignore(d.tick(0.1)) // commits replace
  ignore(d.tick(0.1)) // unowned script wakes because old slot is gone
  assert_true(done.val)
  assert_false(d.is_running(sid))

  // Also verify across push + pop!
  let s_sub = @scene.Scene::new()
  let n2 = s_sub.spawn(name="mover2")
  let done2 = Ref(false)
  let sid2 : Ref[@director.ScriptId?] = Ref(None)
  d.push_scene(s_sub, on_enter=() => {
    sid2.val = Some(
      d.script(() => {
        d.play(n2, @action.MoveBy(v(50, 0), dur=0.5))
        done2.val = true
      }),
    )
  })
  ignore(d.tick(0.1)) // commits push
  assert_false(done2.val)
  d.pop_scene()
  ignore(d.tick(0.1)) // commits pop
  ignore(d.tick(0.1)) // unowned script wakes cleanly
  assert_true(done2.val)
  if sid2.val is Some(id) {
    assert_false(d.is_running(id))
  }
}

///|
test "edge cases: NaN/negative fixed step, multiple queued ops, push->pop interrupting transition" {
  let d = director()
  d.set_fixed_step(@double.not_a_number, max_steps=-5)
  debug_inspect(
    (d.fixed_step(), d.max_fixed_steps(), d.fixed_alpha()),
    content=(
      #|(0, 1, 0)
    ),
  )
  d.set_fixed_step(-0.1, max_steps=0)
  debug_inspect(
    (d.fixed_step(), d.max_fixed_steps()),
    content=(
      #|(0, 1)
    ),
  )

  // Multiple ops queued in one tick: replace + push -> depth 2, both applied FIFO.
  let s1 = @scene.Scene::new()
  let s2 = @scene.Scene::new()
  let n2 = s2.spawn(name="top")
  d.replace_scene(s1)
  d.push_scene(s2)
  ignore(d.tick(0.05))
  assert_eq(d.scene_depth(), 2)
  assert_true(d.scene.is_alive(n2))

  // Interrupt a push transition with pop_scene: covered scene stays intact, popped scene exits.
  let log = []
  let s3 = @scene.Scene::new()
  let n3 = s3.spawn(name="s3")
  let _ = s3.add_behavior(n3, TraceBehavior::{ name: "s3", log, })
  d.push_scene(s3, transition=Slide(Up, 0.5))
  ignore(d.tick(0.05)) // starts push transition, depth = 3
  assert_eq(d.scene_depth(), 3)
  assert_true(d.in_transition())
  d.pop_scene() // interrupts push transition
  ignore(d.tick(0.05))
  assert_eq(d.scene_depth(), 2)
  assert_false(d.in_transition())
  assert_true(d.scene.is_alive(n2))
  assert_true(log.contains("s3:exit"))
}

///|
priv struct VisibleProbe {
  seen : Ref[@math.Rect?]
}

///|
impl @scene.Draw for VisibleProbe with fn draw(self, ctx) {
  self.seen.val = ctx.visible()
}

///|
test "Director::draw_commands passes camera visible_rect for culling (and None during Slide)" {
  let cam = @render.Camera2D(
    @math.Size(200, 100),
    center=@math.Vec2(300, 150),
    zoom=2.0,
  )
  let d : @director.Director[Unit] = @director.Director::new(cam)
  let seen1 : Ref[@math.Rect?] = Ref(None)
  let _ = d.scene.spawn(visual=Custom(VisibleProbe::{ seen: seen1, }))
  ignore(d.render())
  debug_inspect(
    seen1.val,
    content="Some({ origin: { x: 250, y: 125 }, size: { width: 100, height: 50 } })",
  )

  let s2 = @scene.Scene::new()
  let seen2 : Ref[@math.Rect?] = Ref(None)
  let _ = s2.spawn(visual=Custom(VisibleProbe::{ seen: seen2, }))
  d.replace_scene(s2, transition=Slide(Left, 1.0))
  ignore(d.tick(0.25))
  seen1.val = None
  seen2.val = None
  ignore(d.draw_commands())
  debug_inspect((seen1.val, seen2.val), content="(None, None)")
}

///|
test "set_paused(true) cancels unpaused pointer claims while keeping while_paused claims" {
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(@math.Size(200, 100)),
  )
  let log = []
  let game_btn = d.scene.spawn(
    visual=Solid,
    pos=@math.Vec2(0, 0),
    size=@math.Size(80, 80),
  )
  let pause_btn = d.scene.spawn(
    visual=Solid,
    pos=@math.Vec2(100, 0),
    size=@math.Size(80, 80),
  )
  let _ = d.input.on_node(game_btn, ev => {
    match ev {
      PointerDown(_) => log.push("game:down")
      PointerCancel(_) => log.push("game:cancel")
      PointerUp(_) => log.push("game:up")
      _ => ()
    }
    Consume
  })
  let _ = d.input.on_node(
    pause_btn,
    ev => {
      match ev {
        PointerDown(_) => log.push("pause:down")
        PointerCancel(_) => log.push("pause:cancel")
        PointerUp(_) => log.push("pause:up")
        _ => ()
      }
      Consume
    },
    while_paused=true,
  )
  d.post(PointerDown(id=1, pos=@math.Vec2(40, 50)))
  d.post(PointerDown(id=2, pos=@math.Vec2(140, 50)))
  ignore(d.tick(0.016))
  d.set_paused(true)
  d.post(PointerUp(id=1, pos=@math.Vec2(40, 50)))
  d.post(PointerUp(id=2, pos=@math.Vec2(140, 50)))
  ignore(d.tick(0.016))
  debug_inspect(
    log,
    content=(
      #|["game:down", "pause:down", "game:cancel", "pause:up"]
    ),
  )
}

///|
test "CrossFade preserves stencil alpha and Slide shifts stencil geometry" {
  let cam = @render.Camera2D(@math.Size(160, 80))
  let d : @director.Director[Unit] = @director.Director::new(cam)
  d.set_max_dt(10.0)
  let clipper = d.scene.spawn()
  let stencil = d.scene.spawn(
    parent=clipper,
    visual=Solid,
    pos=@math.Vec2(0, 0),
    size=@math.Size(80, 80),
  )
  d.scene
  .node(clipper)
  .set_mask(Some(@scene.Mask(stencil, alpha_threshold=0.5)))
  let _ = d.scene.spawn(
    parent=clipper,
    visual=Solid,
    pos=@math.Vec2(0, 0),
    size=@math.Size(160, 80),
  )
  let next = @scene.Scene::new()
  d.replace_scene(next, transition=CrossFade(1.0))
  ignore(d.tick(0.01)) // commits deferred CrossFade at t=0.0
  ignore(d.tick(0.5)) // advances CrossFade to t=0.5
  let cmds = d.draw_commands()
  // Stencil quad must remain at full alpha (0xFFFFFFFF) during CrossFade so
  // alpha_threshold=0.5 does not discard it; masked content quad modulates.
  guard cmds is [BeginMask(..), Quad(_, sq), UseMask, Quad(_, cq), EndMask] else {
    fail("unexpected CrossFade masked command stream")
  }
  assert_eq(sq[0].color, 0xFFFFFFFFU)
  assert_true(cq[0].color != 0xFFFFFFFFU)
  let plan = d.render()
  inspect(
    plan.to_ascii(cols=8, rows=2),
    content=(
      #|####....
      #|####....
    ),
  )

  // Finish CrossFade, then Slide in a masked scene.
  ignore(d.tick(0.6))
  let s3 = @scene.Scene::new()
  let c3 = s3.spawn()
  let st3 = s3.spawn(
    parent=c3,
    visual=Solid,
    pos=@math.Vec2(0, 0),
    size=@math.Size(80, 80),
  )
  s3.node(c3).set_mask(Some(@scene.Mask(st3, alpha_threshold=0.5)))
  let _ = s3.spawn(
    parent=c3,
    visual=Solid,
    pos=@math.Vec2(0, 0),
    size=@math.Size(160, 80),
  )
  d.replace_scene(s3, transition=Slide(Left, 1.0))
  ignore(d.tick(0.01)) // commits deferred Slide at t=0.0
  ignore(d.tick(0.5)) // Slide at t=0.5 -> incoming shifted right by 80px
  let slide_plan = d.render()
  inspect(
    slide_plan.to_ascii(cols=8, rows=2),
    content=(
      #|....####
      #|....####
    ),
  )
}
