// Playground: bouncing balls you can tap, a moon you can drag, pixel-art
// invaders in a clipping window. Keys: P pause, 1/2/3 game speed.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
let ground_y : Double = 56.0

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
fn image(
  gpu : @app.Gpu,
  w : Int32,
  h : Int32,
  px : Bytes,
  filter~ : @render.Filter = Linear,
  blend~ : @render.Blend = Normal,
) -> @scene.Image {
  let tex = gpu.create_texture(w, h, px)
  @scene.Image(tex, @math.Size(w.to_double(), h.to_double()), filter~, blend~)
}

///|
type Game = @director.Director[Unit]

///|
/// The idle bounce, from the ground.
fn bounce(height : Double, period : Double) -> @action.Action[Unit] {
  Forever(
    ScaleTo(v(1.25, 0.8), dur=0.08) +
    ScaleTo(v(1, 1), dur=0.12) +
    Eased(Out(Quad), MoveBy(v(0, height), dur=period)) +
    Eased(In(Quad), MoveBy(v(0, -height), dur=period)),
  )
}

///|
/// A tapped ball leaps high, flashes white, lands, and resumes bouncing.
/// Taps during a leap are ignored (`busy`): two concurrent leaps would stack
/// their moves, since `MoveTo` applies deltas like cocos2d-x's.
fn leap(
  d : Game,
  ball : @scene.NodeId,
  tint : @math.Color,
  height : Double,
  period : Double,
  busy : Ref[Bool],
) -> Unit {
  if busy.val {
    return
  }
  busy.val = true
  d.actions.stop_node(ball)
  let _ = d.script(owner=ball, () => {
    defer {
      busy.val = false
    }
    let x = d.scene.node(ball).pos().x
    let _ = d.run(ball, TintTo(@math.white, dur=0.05) + TintTo(tint, dur=0.4))
    d.play(
      ball,
      ScaleTo(v(1, 1), dur=0.0) +
      Eased(Out(Cubic), MoveTo(v(x, 270), dur=0.6)) +
      RotateBy(@libm.PI * 2.0, dur=0.5) +
      Eased(In(Quad), MoveTo(v(x, ground_y), dur=0.55)),
    )
    let _ = d.run(ball, bounce(height, period))
  })
}

///|
fn build(gpu : @app.Gpu, d : Game) -> Unit {
  let s = d.scene
  let ui = Ui::new(gpu)
  let ball = image(gpu, 64, 64, @common.ball_pixels(64))
  let glow = image(gpu, 64, 64, @common.glow_pixels(64), blend=Additive)
  let tile = image(gpu, 32, 32, @common.checker_pixels(32))
  let alien = image(gpu, 9, 8, @common.invader_pixels(), filter=Nearest)
  let sky = image(
    gpu,
    4,
    64,
    @common.gradient_pixels(
      4,
      64,
      @math.Color::rgb8(14, 18, 48),
      @math.Color::rgb8(60, 52, 110),
    ),
  )

  // Sky and ground.
  let _ = s.spawn(visual=Sprite(sky), size=design, anchor=@math.zero, z=-10)
  for i in 0..<15 {
    let _ = s.spawn(visual=Sprite(tile), pos=v(16.0 + i.to_double() * 32.0, 16))
  }
  let _ = ui.small.spawn(
    s,
    "TAP THE BALLS - DRAG THE MOON - P PAUSE - 1 2 3 SPEED",
    pos=v(240, 304),
    color=@math.Color(1, 1, 1, a=0.7),
  )

  // Bouncing balls with additive glows; tap one to make it leap.
  let colors = [
    @math.Color::rgb8(255, 96, 96),
    @math.Color::rgb8(255, 210, 80),
    @math.Color::rgb8(110, 200, 255),
  ]
  for i, c in colors {
    let period = 0.45 + i.to_double() * 0.12
    let height = 110.0 + i.to_double() * 30.0
    let b = s.spawn(
      visual=Sprite(ball),
      pos=v(70.0 + i.to_double() * 80.0, ground_y),
      color=c,
    )
    let g = s.spawn(parent=b, visual=Sprite(glow), pos=v(32, 32), z=-1, color=c)
    s.node(g).set_scale(v(2.2, 2.2))
    let _ = d.run(b, bounce(height, period))
    let _ = d.run(
      g,
      Forever(
        Eased(InOut(Sine), FadeTo(0.4, dur=0.6)) +
        Eased(InOut(Sine), FadeTo(1.0, dur=0.6)),
      ),
    )
    let busy = Ref(false)
    let _ = d.input.on_node(b, ev => {
      match ev {
        PointerDown(_) => {
          leap(d, b, c, height, period, busy)
          Consume
        }
        _ => Pass
      }
    })
  }

  // A clipping window with pixel-art invaders marching through it.
  let panel = s.spawn(
    visual=Solid,
    pos=v(300, 150),
    size=@math.Size(160, 110),
    color=@math.Color::rgb8(10, 12, 28),
  )
  s.node(panel).set_clip(true)
  for i in 0..<4 {
    let start = -30.0 + i.to_double() * 60.0
    let a = s.spawn(
      parent=panel,
      visual=Sprite(alien),
      pos=v(start, 55),
      color=@math.Color::rgb8(140, 255, 160),
    )
    s.node(a).set_scale(v(5, 5))
    let _ = d.run(
      a,
      MoveBy(v(240.0 - start, 0), dur=(240.0 - start) / 40.0) +
      Place(v(-30, 55)) +
      Forever(MoveBy(v(240, 0), dur=6.0) + Place(v(-30, 55))),
    )
    let _ = d.run(
      a,
      Forever(
        Eased(InOut(Sine), MoveBy(v(0, 8), dur=0.3)) +
        Eased(InOut(Sine), MoveBy(v(0, -8), dur=0.3)),
      ),
    )
  }

  // A draggable moon: loaded from a PNG, it sways until you grab it.
  let moon = s.spawn(
    pos=v(60, 260),
    size=@math.Size(48, 48),
    anchor=v(0.5, 0.5),
  )
  let _ = gpu.load_texture("moon.png", on_ready=(tex, info) => {
    let size = @math.Size(info.width.to_double(), info.height.to_double())
    s.node(moon).set_visual(Sprite(@scene.Image(tex, size)))
  })
  let sway : @action.Action[Unit] = Forever(
    Eased(InOut(Sine), RotateBy(0.3, dur=2.0)) +
    Eased(InOut(Sine), RotateBy(-0.3, dur=2.0)),
  )
  let _ = d.run(moon, sway)
  // One finger at a time: a second finger can't steal the moon mid-drag.
  let grab = Ref(v(0, 0))
  let dragging : Ref[Int32?] = Ref(None)
  let _ = d.input.on_node(moon, ev => {
    match ev {
      PointerDown(id~, pos~) if dragging.val is None => {
        dragging.val = Some(id)
        grab.val = s.node(moon).pos() - pos
        d.actions.stop_node(moon)
        s.node(moon)..set_scale(v(1.2, 1.2))..set_rotation(0) |> ignore
        Consume
      }
      PointerMove(id~, pos~) if dragging.val == Some(id) => {
        s.node(moon).set_pos(pos + grab.val)
        Consume
      }
      PointerUp(id~, ..) | PointerCancel(id~) if dragging.val == Some(id) => {
        dragging.val = None
        let _ = d.run(moon, ScaleTo(v(1, 1), dur=0.15) + sway)
        Consume
      }
      _ => Pass
    }
  })

  // A spinning ball over the window's corner.
  let spinner = s.spawn(
    visual=Sprite(ball),
    pos=v(300, 260),
    color=@math.Color::rgb8(200, 140, 255),
  )
  let _ = d.run(spinner, Forever(RotateBy(@libm.PI * 2.0, dur=2.0)))

  // Keyboard: pause and game speed. `Early` listeners run before any node;
  // `while_paused` lets this one hear the key that un-pauses.
  let (pause_label, _) = ui.large.spawn(s, "PAUSED", pos=v(240, 170), z=100)
  s.node(pause_label).set_visible(false)
  let _ = d.input.on(
    Early(0),
    ev => {
      match ev {
        KeyDown(Char('p'), repeat=false) => {
          d.set_paused(!d.paused())
          s.node(pause_label).set_visible(d.paused())
          Consume
        }
        KeyDown(Char('1' | '2' | '3' as c), ..) => {
          d.set_time_scale(
            match c {
              '1' => 0.25
              '2' => 1.0
              _ => 2.5
            },
          )
          Consume
        }
        _ => Pass
      }
    },
    while_paused=true,
  )
}

///|
/// Text styles for this demo, rendered from a system font at startup.
priv struct Ui {
  small : @text.FontFace
  large : @text.FontFace
}

///|
fn Ui::new(gpu : @app.Gpu) -> Ui {
  let family = "ui-rounded, \"SF Pro Rounded\", \"Nunito\", system-ui, sans-serif"
  let chars = @app.ascii + "\u{2665}\u{2605}"
  {
    small: gpu.system_font(family~, size=10, chars~),
    large: gpu.system_font(family~, size=30, weight="800", chars~),
  }
}

///|
fn main {
  let gpu = @app.open(title="Playground — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Game = @director.Director::new(@render.Camera2D(design))
  build(gpu, d)
  @app.run_game(gpu, d, design~)
}
