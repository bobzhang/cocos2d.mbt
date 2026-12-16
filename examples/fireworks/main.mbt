// Fireworks: tap anywhere to launch a rocket there; a show runs by itself.
// Each rocket is an async script — fly, trail sparks every frame, burst —
// written as straight-line code on the game clock.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
type Show = @director.Director[Unit]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
priv struct Art {
  glow : @scene.Image
  spark : @scene.Image
}

///|
priv struct Sfx {
  audio : @app.Audio
  launch : @app.Sound
  burst : @app.Sound
}

///|
/// One firework: fly to `target` leaving a trail, then burst.
fn launch(
  d : Show,
  art : Art,
  sfx : Sfx,
  rng : @random.Rand,
  target : @math.Vec2,
) -> Unit {
  let hue = rng.double()
  let color = @common.hsv(hue, 0.65, 1.0)
  let launch_pan = (target.x / design.width * 2.0 - 1.0) * 0.7
  let launch_pitch = rng.double(min=0.9, max=1.12)
  let _ = sfx.audio.play(
    sfx.launch,
    volume=0.45,
    pitch=launch_pitch,
    pan=launch_pan,
  )
  let _ = d.script(() => {
    let rocket = d.scene.spawn(
      visual=Sprite(art.spark),
      pos=v(target.x + rng.double(min=-60, max=60), -10),
      color=@common.hsv(hue, 0.2, 1.0),
    )
    let fly = d.run(
      rocket,
      Eased(Out(Quad), MoveTo(target, dur=0.8 + rng.double(max=0.4))),
    )
    // A trail spark every frame while the rocket climbs.
    while d.actions.is_running(fly) {
      let p = d.scene.node(rocket).pos()
      let t = d.scene.spawn(
        visual=Sprite(art.spark),
        pos=p + v(rng.double(min=-2, max=2), 0),
        color=@common.hsv(hue, 0.4, 0.9),
      )
      let _ = d.run(
        t,
        (FadeTo(0, dur=0.5) | ScaleTo(v(0.2, 0.2), dur=0.5)) + RemoveSelf,
      )
      d.next_frame()
    }
    d.scene.destroy(rocket)
    burst(d, art, sfx, rng, target, hue, color)
  })
}

///|
fn burst(
  d : Show,
  art : Art,
  sfx : Sfx,
  rng : @random.Rand,
  at : @math.Vec2,
  hue : Double,
  color : @math.Color,
) -> Unit {
  let pan = (at.x / design.width * 2.0 - 1.0) * 0.75
  let pitch = rng.double(min=0.85, max=1.18)
  let _ = sfx.audio.play(sfx.burst, volume=0.65, pitch~, pan~)
  // A bright flash.
  let flash = d.scene.spawn(visual=Sprite(art.glow), pos=at, color~)
  d.scene.node(flash).set_scale(v(3, 3))
  let _ = d.run(
    flash,
    (Eased(Out(Quad), FadeTo(0, dur=0.35)) | ScaleTo(v(5, 5), dur=0.35)) +
    RemoveSelf,
  )
  // Three kinds of shells: a round peony, a ring, and a drooping willow.
  let kind = rng.int(limit=3)
  let n = if kind == 1 { 36 } else { 64 }
  let life = if kind == 2 { 2.2 } else { 1.4 }
  let gravity = if kind == 2 { 90.0 } else { 40.0 }
  for i in 0..<n {
    let angle = if kind == 1 {
      i.to_double() / n.to_double() * 2.0 * @libm.PI
    } else {
      rng.double(max=2.0 * @libm.PI)
    }
    let speed = if kind == 1 { 120.0 } else { rng.double(min=30, max=140) }
    let dir = v(@libm.cos(angle), @libm.sin(angle))
    let spark = d.scene.spawn(
      visual=Sprite(art.spark),
      pos=at,
      color=@common.hsv(hue + rng.double(min=-0.06, max=0.06), 0.6, 1.0),
    )
    // Concurrent relative moves add up: an outward burst plus gravity.
    let _ = d.run(
      spark,
      (
        Eased(Out(Expo), MoveBy(dir.scale(speed), dur=life)) |
        Eased(In(Quad), MoveBy(v(0, -gravity), dur=life)) |
        Eased(In(Cubic), FadeTo(0, dur=life)) |
        ScaleTo(v(0.3, 0.3), dur=life)
      ) +
      RemoveSelf,
    )
  }
}

///|
/// Text styles for this demo, rendered from a system font at startup.
priv struct Ui {
  small : @text.FontFace
}

///|
fn Ui::new(gpu : @app.Gpu) -> Ui {
  let family = "ui-rounded, \"SF Pro Rounded\", \"Nunito\", system-ui, sans-serif"
  let chars = @app.ascii + "\u{2665}\u{2605}"
  { small: gpu.system_font(family~, size=10, chars~), }
}

///|
fn main {
  let gpu = @app.open(title="Fireworks — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Show = @director.Director::new(@render.Camera2D(design))
  let ui = Ui::new(gpu)
  let s = d.scene
  let rng = @random.Rand()
  let art = {
    glow: @scene.Image(
      gpu.create_texture(64, 64, @common.glow_pixels(64)),
      @math.Size(64, 64),
      blend=Additive,
    ),
    spark: @scene.Image(
      gpu.create_texture(16, 16, @common.glow_pixels(16)),
      @math.Size(16, 16),
      blend=Additive,
    ),
  }
  // Night sky and a city skyline.
  let sky = gpu.create_texture(
    4,
    64,
    @common.gradient_pixels(
      4,
      64,
      @math.Color::rgb8(4, 4, 18),
      @math.Color::rgb8(30, 18, 60),
    ),
  )
  let _ = s.spawn(
    visual=Sprite(@scene.Image(sky, @math.Size(4, 64))),
    size=design,
    anchor=@math.zero,
    z=-10,
  )
  for x = 0.0; x < design.width; {
    let w = rng.double(min=18, max=44)
    let h = rng.double(min=20, max=70)
    let _ = s.spawn(
      visual=Solid,
      pos=v(x, 0),
      size=@math.Size(w, h),
      color=@math.Color::rgb8(8, 8, 20),
      z=10,
    )
    // A few lit windows.
    for _ in 0..<rng.int(limit=4) {
      let _ = s.spawn(
        visual=Solid,
        pos=v(x + rng.double(min=3, max=w - 6), rng.double(min=4, max=h - 6)),
        size=@math.Size(3, 4),
        color=@math.Color::rgb8(255, 210, 120, a=180),
        z=11,
      )
    }
    continue x + w + 2.0
  }
  let audio = @app.open_audio()
  let sfx : Sfx = {
    audio,
    launch: audio.create_pcm(@common.sfx_launch()),
    burst: audio.create_pcm(@common.sfx_burst()),
  }
  let (hint_node, hint_label) = ui.small.spawn(
    s,
    "TAP ANYWHERE TO LAUNCH | M: MUTE",
    pos=v(240, 304),
    color=@math.Color(1, 1, 1, a=0.6),
    z=20,
  )
  let muted = Ref(false)
  let _ = d.input.on(
    Early(0),
    ev => {
      match ev {
        KeyDown(Char('m'), repeat=false) => {
          muted.val = !muted.val
          audio.set_master_volume(if muted.val { 0.0 } else { 1.0 })
          hint_label.set_text(
            s,
            hint_node,
            if muted.val {
              "TAP ANYWHERE TO LAUNCH | MUTED (M)"
            } else {
              "TAP ANYWHERE TO LAUNCH | M: MUTE"
            },
          )
          Consume
        }
        _ => Pass
      }
    },
    while_paused=true,
  )

  // Taps launch rockets (a `Late` listener: nothing else wants the tap).
  let last_tap = Ref(-10.0)
  let _ = d.input.on(Late(0), ev => {
    match ev {
      PointerDown(pos~, ..) => {
        last_tap.val = d.time()
        launch(d, art, sfx, rng, pos)
        Consume
      }
      _ => Pass
    }
  })
  // The automatic show, quieter while the user is playing.
  let _ = d.script(() => {
    for ;; {
      d.wait(rng.double(min=0.5, max=1.3))
      if d.time() - last_tap.val > 4.0 {
        launch(
          d,
          art,
          sfx,
          rng,
          v(rng.double(min=60, max=420), rng.double(min=170, max=280)),
        )
      }
    }
  })
  @app.run_game(gpu, d, design~)
}
