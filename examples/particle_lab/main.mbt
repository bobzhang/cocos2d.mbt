// Particle Lab: six particle presets. Drag anywhere to move the emitter;
// tap a button (or press 1-6) to switch. Each preset is plain data — an
// `@particles.Emitter` — tweaked with record updates.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
type Lab = @director.Director[Unit]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
priv struct Preset {
  name : String
  hint : String
  system : @particles.ParticleSystem
  /// Where the emitter goes when the preset is picked.
  home : @math.Vec2
}

///|
fn main {
  let gpu = @app.open(title="Particle Lab — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Lab = @director.Director::new(@render.Camera2D(design))
  let s = d.scene
  let family = "ui-rounded, \"SF Pro Rounded\", \"Nunito\", system-ui, sans-serif"
  let small = gpu.system_font(family~, size=11, weight="600")
  let title = gpu.system_font(family~, size=18, weight="800")
  let glow_tex = gpu.create_texture(64, 64, @common.glow_pixels(64))
  let star_tex = gpu.create_texture(32, 32, @common.star_pixels(32))
  let glow = (blend : @render.Blend) => {
    @scene.Image(glow_tex, @math.Size(64, 64), blend~)
  }
  let star = @scene.Image(star_tex, @math.Size(32, 32), blend=Additive)
  let sky = gpu.create_texture(
    4,
    64,
    @common.gradient_pixels(
      4,
      64,
      @math.Color::rgb8(8, 10, 24),
      @math.Color::rgb8(26, 20, 48),
    ),
  )
  let _ = s.spawn(
    visual=Sprite(@scene.Image(sky, @math.Size(4, 64))),
    size=design,
    anchor=@math.zero,
    z=-10,
  )
  let presets : Array[Preset] = [
    {
      name: "Fire",
      hint: "additive glow, rising, yellow to red",
      system: @particles.ParticleSystem::new(@particles.fire(), glow(Additive)),
      home: v(240, 110),
    },
    {
      name: "Smoke",
      hint: "normal blending, growing and drifting",
      system: @particles.ParticleSystem::new(@particles.smoke(), glow(Normal)),
      home: v(240, 100),
    },
    {
      name: "Fountain",
      hint: "gravity arcs",
      system: @particles.ParticleSystem::new(
        @particles.fountain(),
        glow(Additive),
      ),
      home: v(240, 80),
    },
    {
      name: "Galaxy",
      hint: "radial pull + tangential swirl",
      system: @particles.ParticleSystem::new(
        @particles.galaxy(),
        glow(Additive),
      ),
      home: v(240, 180),
    },
    {
      name: "Snow",
      hint: "wide spawn area, slow fall, spin",
      system: @particles.ParticleSystem::new(@particles.snow(), glow(Normal)),
      home: v(240, 330),
    },
    {
      name: "Sparkle",
      hint: "one-shot burst: tap to fire again",
      system: @particles.ParticleSystem::new(@particles.sparkle(), star),
      home: v(240, 170),
    },
  ]
  let emitter = s.spawn(pos=presets[0].home, name="emitter")
  let current = Ref(0)
  // HUD.
  let (heading, heading_label) = title.spawn(
    s,
    "",
    pos=v(16, 300),
    anchor=v(0, 0.5),
    z=10,
  )
  let (info, info_label) = small.spawn(
    s,
    "",
    pos=v(16, 280),
    anchor=v(0, 0.5),
    color=@math.Color(1, 1, 1, a=0.65),
    z=10,
  )
  // Buttons along the bottom.
  let buttons = []
  for i, p in presets {
    let b = s.spawn(
      visual=Solid,
      pos=v(18.0 + i.to_double() * 76.0, 10),
      size=@math.Size(70, 24),
      color=@math.Color(1, 1, 1, a=0.08),
      z=10,
    )
    let _ = small.spawn(s, "\{i + 1}  \{p.name}", pos=v(35, 12), parent=b)
    buttons.push(b)
  }
  let select = (i : Int32) => {
    current.val = i
    let p = presets[i]
    p.system.restart()
    s.node(emitter)..set_visual(Custom(p.system))..set_pos(p.home) |> ignore
    heading_label.set_text(s, heading, p.name)
    for j, b in buttons {
      s
      .node(b)
      .set_color(
        if j == i {
          @math.Color::rgb8(120, 160, 255, a=150)
        } else {
          @math.Color(1, 1, 1, a=0.08)
        },
      )
    }
  }
  for i, b in buttons {
    let _ = d.input.on_node(b, ev => {
      match ev {
        PointerDown(_) => {
          select(i)
          Consume
        }
        _ => Pass
      }
    })
  }
  // Drag anywhere else to move the emitter (claiming the pointer).
  let _ = d.input.on(Late(0), ev => {
    match ev {
      PointerDown(pos~, ..) => {
        s.node(emitter).set_pos(pos)
        if presets[current.val].name == "Sparkle" {
          presets[current.val].system.restart()
        }
        Consume
      }
      PointerMove(pos~, ..) => {
        s.node(emitter).set_pos(pos)
        Consume
      }
      KeyDown(Char('1' | '2' | '3' | '4' | '5' | '6' as c), ..) => {
        select(c.to_int() - '1'.to_int())
        Consume
      }
      _ => Pass
    }
  })
  // Live particle count, and an idle sparkle show.
  let _ = d.script(() => {
    let mut since = 0.0
    for ;; {
      d.next_frame()
      let p = presets[current.val]
      info_label.set_text(
        s,
        info,
        "\{p.system.count()} particles - \{p.hint} - drag to move",
      )
      since += d.delta()
      if p.name == "Sparkle" && p.system.is_done() && since > 1.2 {
        since = 0.0
        p.system.restart()
      }
    }
  })
  select(0)
  @app.run_game(gpu, d, design~)
}
