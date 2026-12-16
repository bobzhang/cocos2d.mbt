// Star Catcher: move the basket (arrow keys, or drag/move the pointer) to
// catch falling stars. Three misses and it's over; tap or press Space to
// play again. Shows game state in plain MoonBit values, per-star async
// scripts, input polling + listeners, and "juice" made of actions.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
let basket_y : Double = 36.0

///|
type Game = @director.Director[Unit]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
priv struct Sfx {
  audio : @app.Audio
  catch_ : @app.Sound
  miss : @app.Sound
  over : @app.Sound
}

///|
/// Everything the game needs, created once.
priv struct World {
  d : Game
  rng : @random.Rand
  sfx : Sfx
  star : @scene.Image
  glow : @scene.Image
  /// Parent of everything that shakes when you miss.
  stage : @scene.NodeId
  basket : @scene.NodeId
  ui : Ui
  score_label : (@scene.NodeId, @text.Label)
  lives_label : (@scene.NodeId, @text.Label)
  over : @scene.NodeId // the game-over overlay
  /// Where the pointer wants the basket, if it moved recently.
  mut target_x : Double?
  mut phase : Phase
}

///|
priv enum Phase {
  Playing(score~ : Int32, lives~ : Int32, spawner~ : @director.ScriptId)
  Over
}

///|
fn World::set_hud(self : World, score : Int32, lives : Int32) -> Unit {
  let s = self.d.scene
  let (sid, slabel) = self.score_label
  slabel.set_text(s, sid, "SCORE \{score}")
  let (lid, llabel) = self.lives_label
  llabel.set_text(
    s,
    lid,
    if lives > 0 {
      "\u{2665} ".repeat(lives)
    } else {
      "-"
    },
  )
}

///|
/// Start (or restart) a round.
fn World::start(self : World) -> Unit {
  self.d.scene.node(self.over).set_visible(false)
  self.set_hud(0, 3)
  let spawner = self.d.script(() => {
    // Stars come faster and fall faster as the round goes on.
    for i = 0; ; i = i + 1 {
      let gap = @cmp.maximum(1.1 - i.to_double() * 0.025, 0.32)
      self.d.wait(gap)
      self.drop_star(speed=70.0 + i.to_double() * 2.5)
    }
  })
  self.phase = Playing(score=0, lives=3, spawner~)
}

///|
fn World::drop_star(self : World, speed~ : Double) -> Unit {
  let d = self.d
  let s = d.scene
  let hue = self.rng.double(min=0.08, max=0.18) // golden
  let star = s.spawn(
    parent=self.stage,
    visual=Sprite(self.star),
    pos=v(self.rng.double(min=30, max=450), 340),
    color=@common.hsv(hue, 0.55, 1.0),
  )
  let spin = if self.rng.boolean() { 2.0 } else { -2.0 }
  let _ = d.run(star, Forever(RotateBy(spin, dur=1.0)))
  // Each star runs its own little program until it's caught or missed.
  let _ = d.script(owner=star, () => {
    for ;; {
      d.next_frame()
      guard self.phase is Playing(_) else {
        self.fade_away(star)
        return
      }
      let p = s.node(star).pos()
      let y = p.y - speed * d.delta()
      s.node(star).set_pos(v(p.x, y))
      let b = s.node(self.basket).pos()
      if (p.x - b.x).abs() < 44.0 && (y - b.y).abs() < 18.0 {
        self.caught(star)
        return
      }
      if y < 8.0 {
        self.missed(star)
        return
      }
    }
  })
}

///|
fn World::fade_away(self : World, star : @scene.NodeId) -> Unit {
  let _ = self.d.run(
    star,
    (FadeTo(0, dur=0.3) | ScaleTo(v(0.2, 0.2), dur=0.3)) + RemoveSelf,
  )
}

///|
fn World::caught(self : World, star : @scene.NodeId) -> Unit {
  guard self.phase is Playing(score~, lives~, spawner~) else { return }
  let d = self.d
  let s = d.scene
  self.phase = Playing(score=score + 1, lives~, spawner~)
  self.set_hud(score + 1, lives)
  let at = s.node(star).pos()
  let pan = (at.x / design.width * 2.0 - 1.0) * 0.6
  let _ = self.sfx.audio.play(self.sfx.catch_, volume=0.7, pan~)
  s.destroy(star)
  // A glow pop, a floating "+1", and a squash of the basket.
  let pop = s.spawn(parent=self.stage, visual=Sprite(self.glow), pos=at)
  let _ = d.run(
    pop,
    (Eased(Out(Quad), ScaleTo(v(2.5, 2.5), dur=0.3)) | FadeTo(0, dur=0.3)) +
    RemoveSelf,
  )
  let (plus, _) = self.ui.medium.spawn(
    s,
    "+1",
    pos=at + v(0, 10),
    color=@math.Color::rgb8(255, 230, 120),
    parent=self.stage,
  )
  let _ = d.run(
    plus,
    (
      Eased(Out(Quad), MoveBy(v(0, 40), dur=0.7)) |
      Eased(In(Quad), FadeTo(0, dur=0.7))
    ) +
    RemoveSelf,
  )
  let _ = d.run(
    self.basket,
    ScaleTo(v(1.2, 0.75), dur=0.06) +
    Eased(Out(Back(overshoot=3.0)), ScaleTo(v(1, 1), dur=0.3)),
  )
}

///|
fn World::missed(self : World, star : @scene.NodeId) -> Unit {
  guard self.phase is Playing(score~, lives~, spawner~) else { return }
  let d = self.d
  let s = d.scene
  let at = s.node(star).pos()
  s.destroy(star)
  // The star shatters into red sparks; the stage shakes.
  for i in 0..<10 {
    let angle = i.to_double() / 10.0 * @libm.PI
    let shard = s.spawn(
      parent=self.stage,
      visual=Sprite(self.glow),
      pos=at,
      color=@math.Color::rgb8(255, 70, 70),
    )
    s.node(shard).set_scale(v(0.25, 0.25))
    let _ = d.run(
      shard,
      (
        Eased(
          Out(Quad),
          MoveBy(v(@libm.cos(angle), @libm.sin(angle)).scale(50), dur=0.5),
        ) |
        FadeTo(0, dur=0.5)
      ) +
      RemoveSelf,
    )
  }
  let _ = d.run(
    self.stage,
    MoveBy(v(-6, 3), dur=0.04) +
    MoveBy(v(10, -5), dur=0.04) +
    MoveBy(v(-7, 4), dur=0.04) +
    MoveBy(v(3, -2), dur=0.04),
  )
  if lives - 1 > 0 {
    let pan = (at.x / design.width * 2.0 - 1.0) * 0.6
    let _ = self.sfx.audio.play(self.sfx.miss, volume=0.75, pan~)
    self.phase = Playing(score~, lives=lives - 1, spawner~)
    self.set_hud(score, lives - 1)
  } else {
    let _ = self.sfx.audio.play(self.sfx.over, volume=0.8)
    d.cancel(spawner)
    self.phase = Over
    self.set_hud(score, 0)
    self.show_over(score)
  }
}

///|
fn World::show_over(self : World, score : Int32) -> Unit {
  let d = self.d
  let s = d.scene
  s.node(self.over)..set_visible(true)..set_opacity(0) |> ignore
  let _ = d.run(self.over, Eased(Out(Quad), FadeTo(1, dur=0.5)))
  if s.child_named(self.over, "final") is Some(n) {
    s.destroy(n)
  }
  let (final_, _) = self.ui.large.spawn(
    s,
    "SCORE \{score}",
    pos=v(240, 150),
    color=@math.Color::rgb8(255, 220, 110),
    parent=self.over,
  )
  s.node(final_).set_name("final")
}

///|
/// Text styles for this demo, rendered from a system font at startup.
priv struct Ui {
  small : @text.FontFace
  medium : @text.FontFace
  large : @text.FontFace
  huge : @text.FontFace
}

///|
fn Ui::new(gpu : @app.Gpu) -> Ui {
  let family = "ui-rounded, \"SF Pro Rounded\", \"Nunito\", system-ui, sans-serif"
  let chars = @app.ascii + "\u{2665}\u{2605}"
  {
    small: gpu.system_font(family~, size=10, chars~),
    medium: gpu.system_font(family~, size=16, weight="700", chars~),
    large: gpu.system_font(family~, size=30, weight="800", chars~),
    // Only "GAME OVER" uses the huge size: rasterize just those letters.
    huge: gpu.system_font(family~, size=44, weight="900", chars="GAME OVR"),
  }
}

///|
fn main {
  let gpu = @app.open(title="Star Catcher — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Game = @director.Director::new(@render.Camera2D(design))
  let ui = Ui::new(gpu)
  let s = d.scene
  let img = (px : Bytes, w : Int32, blend : @render.Blend) => {
    @scene.Image(
      gpu.create_texture(w, w, px),
      @math.Size(w.to_double(), w.to_double()),
      blend~,
    )
  }
  let sky = gpu.create_texture(
    4,
    64,
    @common.gradient_pixels(
      4,
      64,
      @math.Color::rgb8(10, 14, 40),
      @math.Color::rgb8(48, 30, 70),
    ),
  )
  let _ = s.spawn(
    visual=Sprite(@scene.Image(sky, @math.Size(4, 64))),
    size=design,
    anchor=@math.zero,
    z=-10,
  )
  let stage = s.spawn(name="stage")
  let glow = img(@common.glow_pixels(64), 64, Additive)
  // The basket: a bar with a soft glow underneath.
  let basket = s.spawn(
    parent=stage,
    visual=Solid,
    pos=v(240, basket_y),
    size=@math.Size(84, 12),
    anchor=v(0.5, 0.5),
    color=@math.Color::rgb8(120, 220, 255),
  )
  let under = s.spawn(
    parent=basket,
    visual=Sprite(glow),
    pos=v(42, 6),
    z=-1,
    color=@math.Color::rgb8(80, 180, 255),
  )
  s.node(under).set_scale(v(2.4, 0.9))
  let rng = @random.Rand()
  let rng2 = @random.Rand()
  // Twinkling background stars.
  for _ in 0..<40 {
    let dot = s.spawn(
      visual=Solid,
      pos=v(rng2.double(max=480), rng2.double(min=60, max=320)),
      size=@math.Size(2, 2),
      color=@math.Color(1, 1, 1, a=rng2.double(min=0.2, max=0.8)),
      z=-5,
    )
    let t = rng2.double(min=0.6, max=2.0)
    let _ = d.run(
      dot,
      Forever(
        Eased(InOut(Sine), FadeTo(0.2, dur=t)) +
        Eased(InOut(Sine), FadeTo(1, dur=t)),
      ),
    )
  }
  let score_label = ui.medium.spawn(
    s,
    "SCORE 0",
    pos=v(12, 306),
    anchor=v(0, 0.5),
    z=50,
  )
  let lives_label = ui.medium.spawn(
    s,
    "\u{2665} \u{2665} \u{2665} ",
    pos=v(468, 306),
    anchor=v(1, 0.5),
    color=@math.Color::rgb8(255, 120, 120),
    z=50,
  )
  let audio = @app.open_audio()
  let sfx : Sfx = {
    audio,
    catch_: audio.create_pcm(@common.sfx_catch()),
    miss: audio.create_pcm(@common.sfx_miss()),
    over: audio.create_pcm(@common.sfx_game_over()),
  }
  let (mute_node, mute_label) = ui.small.spawn(
    s,
    "M: MUTE",
    pos=v(240, 306),
    color=@math.Color(1, 1, 1, a=0.55),
    z=50,
  )
  let muted = Ref(false)
  let _ = d.input.on(
    Early(0),
    ev => {
      match ev {
        KeyDown(Char('m'), repeat=false) => {
          muted.val = !muted.val
          audio.set_master_volume(if muted.val { 0.0 } else { 1.0 })
          mute_label.set_text(
            s,
            mute_node,
            if muted.val {
              "MUTED (M)"
            } else {
              "M: MUTE"
            },
          )
          Consume
        }
        _ => Pass
      }
    },
    while_paused=true,
  )
  // Game-over overlay (hidden until needed).
  let over = s.spawn(
    visual=Solid,
    size=design,
    color=@math.Color(0, 0, 0, a=0.6),
    z=100,
  )
  let _ = ui.huge.spawn(s, "GAME OVER", pos=v(240, 200), parent=over)
  let _ = ui.small.spawn(
    s,
    "TAP OR SPACE TO PLAY AGAIN",
    pos=v(240, 100),
    color=@math.Color(1, 1, 1, a=0.8),
    parent=over,
  )
  let world : World = {
    d,
    rng,
    sfx,
    ui,
    star: img(@common.star_pixels(48), 48, Normal),
    glow,
    stage,
    basket,
    score_label,
    lives_label,
    over,
    target_x: None,
    phase: Over,
  }

  // Pointer: the basket follows it. Space or a tap restarts after game over.
  let _ = d.input.on(Late(0), ev => {
    match ev {
      PointerDown(pos~, ..) =>
        if world.phase is Over {
          world.start()
          Consume
        } else {
          world.target_x = Some(pos.x)
          Consume // claim the pointer so the drag keeps steering
        }
      // Drag (claimed above) or just hover with the mouse to steer.
      PointerMove(pos~, ..) | PointerHover(pos~, ..) => {
        world.target_x = Some(pos.x)
        Pass
      }
      KeyDown(Space, repeat=false) =>
        if world.phase is Over {
          world.start()
          Consume
        } else {
          Pass
        }
      _ => Pass
    }
  })
  // Keyboard steering, polled every frame.
  let _ = d.script(() => {
    for ;; {
      d.next_frame()
      if world.phase is Over {
        continue
      }
      let axis = d.input.axis(Left, Right)
      let p = s.node(basket).pos()
      let x = if axis != 0.0 {
        world.target_x = None
        p.x + axis * 300.0 * d.delta()
      } else {
        match world.target_x {
          // Ease toward the pointer.
          Some(tx) => p.x + (tx - p.x) * @cmp.minimum(1.0, 14.0 * d.delta())
          None => p.x
        }
      }
      s.node(basket).set_pos(v(x.clamp(min=42.0, max=438.0), basket_y))
    }
  })
  world.start()
  @app.run_game(gpu, d, design~)
}
