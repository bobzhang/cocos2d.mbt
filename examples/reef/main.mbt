// Reef: a school of fish (boids). Move the pointer to scare them; click to
// drop food. All 240 fish come from one atlas texture, so they draw in a
// single batch — the HUD shows the live draw-call count.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
type Game = @director.Director[Unit]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
/// The water the fish keep to (above the sand, below the HUD).
let water : @math.Rect = @math.Rect(10, 40, 460, 240)

///|
priv struct Fish {
  node : @scene.NodeId
  mut vel : @math.Vec2
  speed : Double
  mut full : Double // fades after eating: they swim faster for a while
}

///|
priv struct Food {
  node : @scene.NodeId
  mut pos : @math.Vec2
}

///|
fn spawn_seaweed(
  d : Game,
  rng : @random.Rand,
  x : Double,
  segments : Int32,
  hue : Double,
) -> Unit {
  let s = d.scene
  // A chain of nested nodes: each segment is the previous one's child, so
  // a small sway at every joint adds up along the stalk.
  let mut parent = s.spawn(pos=v(x, 34), z=-2)
  for i in 0..<segments {
    let seg = s.spawn(
      parent~,
      visual=Solid,
      pos=if i == 0 { v(0, 0) } else { v(0, 10) },
      size=@math.Size(5.0 - i.to_double() * 0.35, 11),
      anchor=v(0.5, 0),
      color=@common.hsv(hue, 0.55, 0.35 + i.to_double() * 0.06),
    )
    let swing = 0.08 + rng.double(max=0.05)
    let t = 1.2 + rng.double(max=0.8)
    let _ = d.run(
      seg,
      Wait(i.to_double() * 0.12) +
      Forever(
        Eased(InOut(Sine), RotateBy(swing, dur=t)) +
        Eased(InOut(Sine), RotateBy(-swing * 2.0, dur=t * 2.0)) +
        Eased(InOut(Sine), RotateBy(swing, dur=t)),
      ),
    )
    parent = seg
  }
}

///|
fn main {
  let gpu = @app.open(title="Reef — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Game = @director.Director::new(@render.Camera2D(design))
  let s = d.scene
  let rng = @random.Rand()
  let (atlas, tex) = make_atlas(gpu)
  let img = (name : String, blend : @render.Blend) => {
    atlas.image(tex, name, blend~).unwrap()
  }
  let family = "ui-rounded, \"SF Pro Rounded\", system-ui, sans-serif"
  let small = gpu.system_font(family~, size=11, weight="600")
  let title = gpu.system_font(family~, size=18, weight="800")

  // Water, light rays, sand, seaweed.
  let sky = gpu.create_texture(
    4,
    64,
    @common.gradient_pixels(
      4,
      64,
      @math.Color::rgb8(40, 140, 190),
      @math.Color::rgb8(6, 28, 60),
    ),
  )
  let _ = s.spawn(
    visual=Sprite(@scene.Image(sky, @math.Size(4, 64))),
    size=design,
    anchor=@math.zero,
    z=-10,
  )
  for i in 0..<6 {
    let ray = s.spawn(
      visual=Sprite(img("ray", Additive)),
      pos=v(40.0 + i.to_double() * 85.0, 330),
      anchor=v(0.5, 1),
      z=-9,
    )
    s.node(ray)..set_scale(v(3.0, 4.6))..set_rotation(0.25) |> ignore
    let t = 3.0 + rng.double(max=2.0)
    let _ = d.run(
      ray,
      Forever(
        Eased(InOut(Sine), RotateBy(-0.12, dur=t)) +
        Eased(InOut(Sine), RotateBy(0.12, dur=t)),
      ),
    )
    let _ = d.run(
      ray,
      Forever(
        Eased(InOut(Sine), FadeTo(0.4, dur=t * 0.7)) +
        Eased(InOut(Sine), FadeTo(1.0, dur=t * 0.7)),
      ),
    )
  }
  let _ = s.spawn(
    visual=Solid,
    size=@math.Size(480, 36),
    color=@math.Color::rgb8(194, 170, 120),
    z=-3,
  )
  for i in 0..<14 {
    spawn_seaweed(
      d,
      rng,
      12.0 + i.to_double() * 34.0 + rng.double(max=14.0),
      4 + rng.int(limit=6),
      0.3 + rng.double(max=0.12),
    )
  }
  // Bubbles rising from two vents, in the parent's space.
  for x in [96.0, 352.0] {
    let bubbles = @particles.ParticleSystem::new(
      {
        ..@particles.Emitter::default(),
        rate: 3,
        life: @particles.Range(6, max=9),
        angle: @particles.Range(1.45, max=1.69),
        speed: @particles.Range(22, max=40),
        tangential_accel: @particles.Range(-4, max=4),
        spawn_area: v(5, 0),
        start_size: @particles.Range(4, max=8),
        end_size: @particles.Range(7, max=11),
        start_color: @math.Color(1, 1, 1, a=0.8),
        end_color: @math.Color(1, 1, 1, a=0),
        space: Relative,
      },
      img("bubble", Normal),
    )
    let _ = @particles.spawn(s, bubbles, pos=v(x, 36), z=-1)
  }

  // The school.
  let school : Array[Fish] = []
  for i in 0..<240 {
    let hue = if i % 7 == 0 { 0.08 } else { 0.5 + rng.double(max=0.12) }
    let node = s.spawn(
      visual=Sprite(img("fish", Normal)),
      pos=v(
        water.min_x() + rng.double(max=water.size.width),
        water.min_y() + rng.double(max=water.size.height),
      ),
      color=@common.hsv(hue, 0.45, 1.0),
    )
    let size = 0.45 + rng.double(max=0.35)
    s.node(node).set_scale(v(size, size))
    let a = rng.double(max=6.283)
    school.push({
      node,
      vel: v(@libm.cos(a), @libm.sin(a)).scale(40),
      speed: 45.0 + rng.double(max=25.0),
      full: 0,
    })
  }

  // HUD.
  let _ = title.spawn(s, "Reef", pos=v(14, 304), anchor=v(0, 0.5), z=50)
  let (info, info_label) = small.spawn(
    s,
    "",
    pos=v(466, 304),
    anchor=v(1, 0.5),
    z=50,
    color=@math.Color(1, 1, 1, a=0.8),
  )
  let _ = small.spawn(
    s,
    "Move the pointer to scare the fish - click to drop food",
    pos=v(240, 14),
    z=50,
    color=@math.Color(0.1, 0.08, 0.05, a=0.75),
  )

  // Input: the pointer is a predator; clicks drop food.
  let pointer : Ref[@math.Vec2?] = Ref(None)
  let foods : Array[Food] = []
  let _ = d.input.on(Late(0), ev => {
    match ev {
      PointerHover(pos~, ..) | PointerMove(pos~, ..) => {
        pointer.val = Some(pos)
        Pass
      }
      PointerDown(pos~, ..) => {
        pointer.val = Some(pos)
        let node = s.spawn(
          visual=Sprite(img("glow", Additive)),
          pos~,
          color=@math.Color::rgb8(255, 210, 120),
          z=2,
        )
        s.node(node).set_scale(v(0.45, 0.45))
        let _ = d.run(
          node,
          Forever(ScaleTo(v(0.6, 0.6), dur=0.4) + ScaleTo(v(0.4, 0.4), dur=0.4)),
        )
        foods.push({ node, pos, })
        Consume
      }
      PointerUp(_) | PointerCancel(_) => Consume
      _ => Pass
    }
  })

  // The flocking loop.
  let _ = d.script(() => {
    for ;; {
      d.next_frame()
      let dt = d.delta()
      let pos = school.map(f => s.node(f.node).pos())
      // Food sinks slowly and is eaten on contact.
      for food in foods {
        food.pos = food.pos + v(0, -10.0 * dt)
        s.node(food.node).set_pos(food.pos)
      }
      for i, f in school {
        let p = pos[i]
        let mut sep = @math.zero
        let mut align = @math.zero
        let mut center = @math.zero
        let mut n = 0
        for j, q in pos {
          if j == i {
            continue
          }
          let d2 = (q.x - p.x) * (q.x - p.x) + (q.y - p.y) * (q.y - p.y)
          if d2 < 30.0 * 30.0 {
            n += 1
            align = align + school[j].vel
            center = center + q
            if d2 < 11.0 * 11.0 && d2 > 0.0 {
              sep = sep + (p - q).scale(1.0 / d2)
            }
          }
        }
        let mut steer = sep.scale(900.0)
        if n > 0 {
          let k = 1.0 / n.to_double()
          steer = steer +
            (align.scale(k) - f.vel).scale(0.9) +
            (center.scale(k) - p).scale(0.8)
        }
        // Keep inside the water (a soft push near the edges).
        let margin = 26.0
        if p.x < water.min_x() + margin {
          steer = steer + v(70, 0)
        }
        if p.x > water.max_x() - margin {
          steer = steer + v(-70, 0)
        }
        if p.y < water.min_y() + margin {
          steer = steer + v(0, 70)
        }
        if p.y > water.max_y() - margin {
          steer = steer + v(0, -70)
        }
        // Flee the pointer.
        if pointer.val is Some(m) {
          let away = p - m
          let dist = away.length()
          if dist < 70.0 && dist > 0.0 {
            steer = steer + away.normalize().scale(4000.0 / (dist + 10.0))
          }
        }
        // Chase the nearest food, and eat it.
        for food in foods {
          let to = food.pos - p
          let dist = to.length()
          if dist < 130.0 {
            steer = steer + to.normalize().scale(60.0)
          }
          if dist < 7.0 && s.is_alive(food.node) {
            s.destroy(food.node)
            f.full = 1.0
            let _ = d.run(
              f.node,
              ScaleTo(s.node(f.node).scale().scale(1.4), dur=0.12) +
              ScaleTo(s.node(f.node).scale(), dur=0.3),
            )
          }
        }
        // Integrate, keeping the speed in a natural range.
        let boost = 1.0 + f.full
        f.full = @cmp.maximum(0.0, f.full - dt * 0.3)
        let vel = f.vel + steer.scale(dt)
        let speed = vel.length()
        let target = f.speed * boost
        f.vel = if speed > target * 1.6 {
          vel.scale(target * 1.6 / speed)
        } else if speed < target * 0.6 && speed > 0.0 {
          vel.scale(target * 0.6 / speed)
        } else {
          vel
        }
        // A hard boundary too: bounce off the water's edges.
        let np = p + f.vel.scale(dt)
        if np.x < water.min_x() || np.x > water.max_x() {
          f.vel = v(-f.vel.x, f.vel.y)
        }
        if np.y < water.min_y() || np.y > water.max_y() {
          f.vel = v(f.vel.x, -f.vel.y)
        }
        let np = v(
          np.x.clamp(min=water.min_x(), max=water.max_x()),
          np.y.clamp(min=water.min_y(), max=water.max_y()),
        )
        let n = s.node(f.node)
        n.set_pos(np)
        // Face the swim direction, never upside down.
        let left = f.vel.x < 0.0
        let sc = n.scale()
        n.set_scale(v(sc.x.abs(), if left { -sc.y.abs() } else { sc.y.abs() }))
        n.set_rotation(f.vel.angle())
      }
      foods.retain(food => s.is_alive(food.node))
    }
  })

  // Every half second: count draw calls by batching the scene once more.
  let _ = d.script(() => {
    for ;; {
      let plan = @render.batch(s.draw_commands())
      let calls = plan.ops.iter().filter(op => op is Draw(_)).count()
      info_label.set_text(
        s,
        info,
        "\{school.length()} fish - \{calls} draw calls per frame",
      )
      d.wait(0.5)
    }
  })
  @app.run_game(gpu, d, design~)
}
