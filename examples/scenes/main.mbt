// Scenes & Runtime demo: Title -> Main Menu -> Stages & Overlays.
// Showcases:
//   - Scene stack: replace_scene, push_scene, pop_scene (deferred end-of-tick)
//   - Transitions: Fade, CrossFade, Slide (Left / Right / Up / Down)
//   - &Behavior trait (on_enter, on_update, on_exit) with live lifecycle stats
//   - Fixed timestep (60 Hz) + fixed_alpha() interpolation + sub-frame key taps
//   - Live ResolutionPolicy cycling: ShowAll / NoBorder / FixedWidth / FixedHeight / ExactFit

///|
let design : @math.Size = { width: 480, height: 320, }

///|
type Game = @director.Director[Unit]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
priv struct Ui {
  small : @text.FontFace
  medium : @text.FontFace
  large : @text.FontFace
}

///|
fn Ui::new(gpu : @app.Gpu) -> Ui {
  let family = "ui-rounded, \"SF Pro Rounded\", \"Nunito\", system-ui, sans-serif"
  let chars = @app.ascii + "\u{2192}\u{2190}\u{2605}"
  {
    small: gpu.system_font(family~, size=10, chars~),
    medium: gpu.system_font(family~, size=14, weight="700", chars~),
    large: gpu.system_font(family~, size=26, weight="800", chars~),
  }
}

///|
priv struct Art {
  ball : @scene.Image
  glow : @scene.Image
  star : @scene.Image
  sky_title : @scene.Image
  sky_menu : @scene.Image
  sky_sunset : @scene.Image
  sky_emerald : @scene.Image
  sky_arena : @scene.Image
}

///|
fn make_grad(
  gpu : @app.Gpu,
  top : @math.Color,
  bottom : @math.Color,
) -> @scene.Image {
  let tex = gpu.create_texture(
    4,
    64,
    @common.gradient_pixels(4, 64, top, bottom),
  )
  @scene.Image(tex, @math.Size(4, 64))
}

///|
fn Art::new(gpu : @app.Gpu) -> Art {
  let sq = (px : Bytes, w : Int32, blend : @render.Blend) => {
    @scene.Image(
      gpu.create_texture(w, w, px),
      @math.Size(w.to_double(), w.to_double()),
      blend~,
    )
  }
  {
    ball: sq(@common.ball_pixels(48), 48, Normal),
    glow: sq(@common.glow_pixels(64), 64, Additive),
    star: sq(@common.star_pixels(36), 36, Normal),
    sky_title: make_grad(
      gpu,
      @math.Color::rgb8(14, 18, 52),
      @math.Color::rgb8(42, 24, 78),
    ),
    sky_menu: make_grad(
      gpu,
      @math.Color::rgb8(20, 26, 48),
      @math.Color::rgb8(34, 48, 76),
    ),
    sky_sunset: make_grad(
      gpu,
      @math.Color::rgb8(64, 20, 56),
      @math.Color::rgb8(196, 86, 44),
    ),
    sky_emerald: make_grad(
      gpu,
      @math.Color::rgb8(10, 44, 48),
      @math.Color::rgb8(26, 110, 88),
    ),
    sky_arena: make_grad(
      gpu,
      @math.Color::rgb8(14, 24, 38),
      @math.Color::rgb8(24, 52, 72),
    ),
  }
}

///|
/// Shared demo state across scenes.
priv struct AppState {
  d : Game
  ui : Ui
  art : Art
  policies : Array[@math.ResolutionPolicy]
  mut policy_idx : Int32
  /// Live counters proving &Behavior on_enter / on_exit fire across switches.
  mut behaviors_entered : Int32
  mut behaviors_exited : Int32
  mut active_behaviors : Int32
}

///|
fn policy_name(p : @math.ResolutionPolicy) -> String {
  match p {
    ShowAll => "ShowAll"
    NoBorder => "NoBorder"
    FixedWidth => "FixedWidth"
    FixedHeight => "FixedHeight"
    ExactFit => "ExactFit"
  }
}

///|
fn AppState::cycle_policy(self : AppState) -> @math.ResolutionPolicy {
  self.policy_idx = (self.policy_idx + 1) % self.policies.length()
  let p = self.policies[self.policy_idx]
  self.d.set_resolution_policy(p)
  p
}

///|
/// A `&Behavior` that orbits a node around `(cx, cy)` and tracks its own
/// lifecycle in `AppState`.
priv struct OrbitBehavior {
  state : AppState
  cx : Double
  cy : Double
  rx : Double
  ry : Double
  speed : Double
  mut angle : Double
}

///|
impl @scene.Behavior for OrbitBehavior with fn on_enter(self, scene, id) {
  self.state.behaviors_entered += 1
  self.state.active_behaviors += 1
  let x = self.cx + @libm.cos(self.angle) * self.rx
  let y = self.cy + @libm.sin(self.angle) * self.ry
  scene.node(id).set_pos(v(x, y))
}

///|
impl @scene.Behavior for OrbitBehavior with fn on_update(self, scene, id, dt) {
  self.angle += self.speed * dt
  let x = self.cx + @libm.cos(self.angle) * self.rx
  let y = self.cy + @libm.sin(self.angle) * self.ry
  scene.node(id).set_pos(v(x, y))
  scene.node(id).set_rotation(self.angle * 0.7)
}

///|
impl @scene.Behavior for OrbitBehavior with fn on_exit(self, _scene, _id) {
  self.state.behaviors_exited += 1
  self.state.active_behaviors -= 1
}

///|
/// A `&Behavior` that gently pulses a node's scale.
priv struct PulseBehavior {
  base : Double
  amp : Double
  speed : Double
  mut t : Double
}

///|
impl @scene.Behavior for PulseBehavior with fn on_update(self, scene, id, dt) {
  self.t += dt * self.speed
  let s = self.base + @libm.sin(self.t) * self.amp
  scene.node(id).set_scale(v(s, s))
}

///|
/// Spawn a backdrop + corner markers showing the logical 480x320 design frame
/// (so switching ResolutionPolicy on a resized window is immediately visible).
fn add_backdrop(s : @scene.Scene, sky : @scene.Image) -> Unit {
  // Oversized dark outer margin visible under FixedWidth / FixedHeight.
  let _ = s.spawn(
    visual=Solid,
    pos=v(-400, -400),
    size=@math.Size(1280, 1120),
    color=@math.Color::rgb8(10, 12, 22),
    z=-20,
  )
  let _ = s.spawn(visual=Sprite(sky), size=design, anchor=@math.zero, z=-10)
  // Subtle border along the 480x320 design frame.
  let border = @math.Color(1, 1, 1, a=0.22)
  let _ = s.spawn(
    visual=Solid,
    pos=v(0, 0),
    size=@math.Size(480, 2),
    color=border,
    z=-5,
  )
  let _ = s.spawn(
    visual=Solid,
    pos=v(0, 318),
    size=@math.Size(480, 2),
    color=border,
    z=-5,
  )
  let _ = s.spawn(
    visual=Solid,
    pos=v(0, 0),
    size=@math.Size(2, 320),
    color=border,
    z=-5,
  )
  let _ = s.spawn(
    visual=Solid,
    pos=v(478, 0),
    size=@math.Size(2, 320),
    color=border,
    z=-5,
  )
}

///|
/// Helper: spawn a clickable button panel with centered text.
fn add_button(
  s : @scene.Scene,
  ui : Ui,
  pos : @math.Vec2,
  size : @math.Size,
  bg : @math.Color,
  text : String,
) -> @scene.NodeId {
  let btn = s.spawn(
    visual=Solid,
    pos~,
    size~,
    anchor=v(0.5, 0.5),
    color=bg,
    z=5,
  )
  let _ = ui.medium.spawn(
    s,
    text,
    pos=v(size.width / 2.0, size.height / 2.0),
    color=@math.white,
    parent=btn,
  )
  btn
}

///|
fn bind_click(d : Game, node : @scene.NodeId, action : () -> Unit) -> Unit {
  let _ = d.input.on_node(node, ev => {
    match ev {
      PointerDown(_) => {
        d.scene.node(node).set_scale(v(0.95, 0.95))
        Consume
      }
      PointerUp(_) => {
        d.scene.node(node).set_scale(v(1.0, 1.0))
        action()
        Consume
      }
      PointerCancel(_) => {
        d.scene.node(node).set_scale(v(1.0, 1.0))
        Consume
      }
      _ => Pass
    }
  })
}

///|
/// Scene 1: Title screen with orbiting `&Behavior` stars -> Fade to Menu.
fn AppState::go_title(
  self : AppState,
  transition? : @director.Transition,
) -> Unit {
  let s = @scene.Scene::new()
  add_backdrop(s, self.art.sky_title)
  for i in 0..<5 {
    let angle = i.to_double() * 1.2566
    let star = s.spawn(
      visual=Sprite(self.art.star),
      color=@common.hsv(0.1 + i.to_double() * 0.16, 0.65, 1.0),
    )
    let _ = s.add_behavior(star, OrbitBehavior::{
      state: self,
      cx: 240.0,
      cy: 195.0,
      rx: 155.0,
      ry: 65.0,
      speed: 0.9,
      angle,
    })
  }
  let (title_id, _) = self.ui.large.spawn(
    s,
    "SCENES & RUNTIME",
    pos=v(240, 215),
    color=@math.Color::rgb8(255, 232, 140),
  )
  let _ = s.add_behavior(title_id, PulseBehavior::{
    base: 1.0,
    amp: 0.04,
    speed: 2.6,
    t: 0.0,
  })
  let _ = self.ui.small.spawn(
    s,
    "Transitions  |  Scene Stack  |  &Behavior  |  Fixed Step  |  ResolutionPolicy",
    pos=v(240, 172),
    color=@math.Color::rgb8(190, 200, 240),
  )
  let start_btn = add_button(
    s,
    self.ui,
    v(240, 108),
    @math.Size(210, 42),
    @math.Color::rgb8(76, 128, 224),
    "ENTER MENU  (Fade)",
  )
  let _ = self.ui.small.spawn(
    s,
    "Click button or press ENTER / SPACE   |   R: cycle policy",
    pos=v(240, 42),
    color=@math.Color::rgb8(150, 160, 200),
  )
  let (policy_id, policy_label) = self.ui.small.spawn(
    s,
    "Policy: \{policy_name(self.d.resolution_policy())}",
    pos=v(240, 22),
    color=@math.Color::rgb8(130, 220, 200),
  )
  let enter = () => {
    bind_click(self.d, start_btn, () => {
      self.go_menu(transition=Fade(@math.black, 0.55))
    })
    let _ = self.d.input.on(Early(0), ev => {
      match ev {
        KeyDown(Enter | Space, repeat=false) => {
          self.go_menu(transition=Fade(@math.black, 0.55))
          Consume
        }
        KeyDown(Char('r'), repeat=false) => {
          let p = self.cycle_policy()
          policy_label.set_text(
            self.d.scene,
            policy_id,
            "Policy: \{policy_name(p)}",
          )
          Consume
        }
        _ => Pass
      }
    })
  }
  match transition {
    Some(tr) => self.d.replace_scene(s, transition=tr, on_enter=enter)
    None => self.d.replace_scene(s, on_enter=enter)
  }
}

///|
/// Scene 2: Main Menu — launch every transition, push overlay, or cycle policy.
fn AppState::go_menu(
  self : AppState,
  transition? : @director.Transition,
) -> Unit {
  let s = @scene.Scene::new()
  add_backdrop(s, self.art.sky_menu)
  // Two orbiting satellites in the background (frozen whenever overlay pushes!).
  for i in 0..<2 {
    let orb = s.spawn(
      visual=Sprite(self.art.glow),
      color=if i == 0 {
        @math.Color::rgb8(90, 170, 255)
      } else {
        @math.Color::rgb8(255, 130, 210)
      },
      z=-2,
    )
    let _ = s.add_behavior(orb, OrbitBehavior::{
      state: self,
      cx: 240.0,
      cy: 160.0,
      rx: 205.0,
      ry: 115.0,
      speed: 1.3,
      angle: i.to_double() * 3.14159,
    })
  }
  let _ = self.ui.large.spawn(
    s,
    "MAIN MENU",
    pos=v(240, 286),
    color=@math.white,
  )
  let (stats_id, stats_label) = self.ui.small.spawn(
    s,
    "",
    pos=v(240, 254),
    color=@math.Color::rgb8(160, 230, 210),
  )
  let b1 = add_button(
    s,
    self.ui,
    v(135, 198),
    @math.Size(196, 36),
    @math.Color::rgb8(186, 76, 56),
    "[1] Fade -> Sunset",
  )
  let b2 = add_button(
    s,
    self.ui,
    v(345, 198),
    @math.Size(196, 36),
    @math.Color::rgb8(36, 134, 108),
    "[2] CrossFade -> Emerald",
  )
  let b3 = add_button(
    s,
    self.ui,
    v(135, 146),
    @math.Size(196, 36),
    @math.Color::rgb8(64, 114, 188),
    "[3] Slide -> Fixed Arena",
  )
  let b_push = add_button(
    s,
    self.ui,
    v(345, 146),
    @math.Size(196, 36),
    @math.Color::rgb8(136, 86, 188),
    "[P] Push Modal (Slide Up)",
  )
  let b_pol = add_button(
    s,
    self.ui,
    v(135, 86),
    @math.Size(196, 36),
    @math.Color::rgb8(66, 92, 118),
    "[R] Cycle Policy",
  )
  let b_back = add_button(
    s,
    self.ui,
    v(345, 86),
    @math.Size(196, 36),
    @math.Color::rgb8(82, 76, 106),
    "[B] Title (Slide Right)",
  )
  let _ = self.ui.small.spawn(
    s,
    "Resize the window & press R to compare all 5 ResolutionPolicies",
    pos=v(240, 32),
    color=@math.Color::rgb8(180, 190, 220),
  )
  let refresh = () => {
    let p = policy_name(self.d.resolution_policy())
    stats_label.set_text(
      self.d.scene,
      stats_id,
      "Policy: \{p}  |  Stack: \{self.d.scene_depth()}  |  Behaviors: \{self.active_behaviors} live (+\{self.behaviors_entered}/-\{self.behaviors_exited})",
    )
  }
  let enter = () => {
    // Keep status line fresh via a scene-owned script (suspends on push_scene!).
    let _ = self.d.script(owner=self.d.scene.root(), () => {
      for ;; {
        refresh()
        self.d.next_frame()
      }
    })
    bind_click(self.d, b1, () => {
      self.go_stage(
        "SUNSET STAGE",
        self.art.sky_sunset,
        @math.Color::rgb8(255, 210, 110),
        Fade(@math.Color::rgb8(24, 8, 28), 0.55),
        Fade(@math.black, 0.5),
      )
    })
    bind_click(self.d, b2, () => {
      self.go_stage(
        "EMERALD STAGE",
        self.art.sky_emerald,
        @math.Color::rgb8(130, 255, 200),
        CrossFade(0.55),
        CrossFade(0.5),
      )
    })
    bind_click(self.d, b3, () => self.go_arena(transition=Slide(Left, 0.45)))
    bind_click(self.d, b_push, () => self.push_overlay("MENU OVERLAY"))
    bind_click(self.d, b_pol, () => {
      ignore(self.cycle_policy())
      refresh()
    })
    bind_click(self.d, b_back, () => {
      self.go_title(transition=Slide(Right, 0.45))
    })
    let _ = self.d.input.on(Early(0), ev => {
      match ev {
        KeyDown(Char('1'), repeat=false) => {
          self.go_stage(
            "SUNSET STAGE",
            self.art.sky_sunset,
            @math.Color::rgb8(255, 210, 110),
            Fade(@math.Color::rgb8(24, 8, 28), 0.55),
            Fade(@math.black, 0.5),
          )
          Consume
        }
        KeyDown(Char('2'), repeat=false) => {
          self.go_stage(
            "EMERALD STAGE",
            self.art.sky_emerald,
            @math.Color::rgb8(130, 255, 200),
            CrossFade(0.55),
            CrossFade(0.5),
          )
          Consume
        }
        KeyDown(Char('3'), repeat=false) => {
          self.go_arena(transition=Slide(Left, 0.45))
          Consume
        }
        KeyDown(Char('p'), repeat=false) => {
          self.push_overlay("MENU OVERLAY")
          Consume
        }
        KeyDown(Char('r'), repeat=false) => {
          ignore(self.cycle_policy())
          Consume
        }
        KeyDown(Char('b') | Escape, repeat=false) => {
          self.go_title(transition=Slide(Right, 0.45))
          Consume
        }
        _ => Pass
      }
    })
  }
  match transition {
    Some(tr) => self.d.replace_scene(s, transition=tr, on_enter=enter)
    None => self.d.replace_scene(s, on_enter=enter)
  }
}

///|
/// Stage showcase for Fade / CrossFade transitions and &Behavior orbiting props.
fn AppState::go_stage(
  self : AppState,
  title : String,
  sky : @scene.Image,
  accent : @math.Color,
  enter_tr : @director.Transition,
  exit_tr : @director.Transition,
) -> Unit {
  let s = @scene.Scene::new()
  add_backdrop(s, sky)
  let _ = self.ui.large.spawn(s, title, pos=v(240, 274), color=accent)
  for i in 0..<6 {
    let item = s.spawn(
      visual=Sprite(if i % 2 == 0 { self.art.star } else { self.art.ball }),
      color=accent,
    )
    let _ = s.add_behavior(item, OrbitBehavior::{
      state: self,
      cx: 240.0,
      cy: 168.0,
      rx: 145.0,
      ry: 55.0,
      speed: 1.15,
      angle: i.to_double() * 1.0472,
    })
  }
  let b_push = add_button(
    s,
    self.ui,
    v(150, 62),
    @math.Size(166, 36),
    @math.Color::rgb8(120, 78, 178),
    "[P] Push Pause",
  )
  let b_menu = add_button(
    s,
    self.ui,
    v(330, 62),
    @math.Size(166, 36),
    @math.Color::rgb8(56, 78, 114),
    "[M] Back to Menu",
  )
  let enter = () => {
    bind_click(self.d, b_push, () => self.push_overlay("STAGE PAUSED"))
    bind_click(self.d, b_menu, () => self.go_menu(transition=exit_tr))
    let _ = self.d.input.on(Early(0), ev => {
      match ev {
        KeyDown(Char('p'), repeat=false) => {
          self.push_overlay("STAGE PAUSED")
          Consume
        }
        KeyDown(Char('m') | Escape, repeat=false) => {
          self.go_menu(transition=exit_tr)
          Consume
        }
        KeyDown(Char('r'), repeat=false) => {
          ignore(self.cycle_policy())
          Consume
        }
        _ => Pass
      }
    })
  }
  self.d.replace_scene(s, transition=enter_tr, on_enter=enter)
}

///|
/// Fixed-timestep Arena: 60 Hz simulation + fixed_alpha() interpolation +
/// sub-frame key tap steering + push_scene pause overlay.
fn AppState::go_arena(
  self : AppState,
  transition~ : @director.Transition,
) -> Unit {
  let s = @scene.Scene::new()
  add_backdrop(s, self.art.sky_arena)
  let _ = self.ui.large.spawn(
    s,
    "FIXED-STEP ARENA (60 Hz)",
    pos=v(240, 286),
    color=@math.Color::rgb8(130, 220, 255),
  )
  let (hud_id, hud_label) = self.ui.small.spawn(
    s,
    "Arrows / WASD to steer (even quick taps!)  |  P: Push Pause  |  M: Menu",
    pos=v(240, 256),
    color=@math.Color::rgb8(180, 215, 240),
  )
  let orb = s.spawn(
    visual=Sprite(self.art.ball),
    pos=v(240, 160),
    color=@math.Color::rgb8(110, 225, 255),
  )
  let glow = s.spawn(
    parent=orb,
    visual=Sprite(self.art.glow),
    pos=v(24, 24),
    z=-1,
    color=@math.Color::rgb8(70, 180, 255),
  )
  s.node(glow).set_scale(v(1.4, 1.4))
  let b_push = add_button(
    s,
    self.ui,
    v(150, 46),
    @math.Size(166, 34),
    @math.Color::rgb8(120, 78, 178),
    "[P] Push Pause",
  )
  let b_menu = add_button(
    s,
    self.ui,
    v(330, 46),
    @math.Size(166, 34),
    @math.Color::rgb8(56, 78, 114),
    "[M] Menu (Slide Right)",
  )
  let prev = Ref(v(240, 160))
  let curr = Ref(v(240, 160))
  let vel = Ref(v(110, 80))
  let fixed_ticks = Ref(0)
  let enter = () => {
    self.d.set_fixed_step(1.0 / 60.0, max_steps=6)
    // Per-scene fixed system: automatically suspends when Pause is pushed!
    let _ = self.d.add_fixed_system(step => {
      fixed_ticks.val += 1
      prev.val = curr.val
      let ax = self.d.input.axis(Left, Right) +
        self.d.input.axis(Char('a'), Char('d'))
      let ay = self.d.input.axis(Down, Up) +
        self.d.input.axis(Char('s'), Char('w'))
      let vx = (vel.val.x + ax * 480.0 * step).clamp(min=-240.0, max=240.0)
      let vy = (vel.val.y + ay * 480.0 * step).clamp(min=-240.0, max=240.0)
      let mut nx = curr.val.x + vx * step
      let mut ny = curr.val.y + vy * step
      let mut nvx = vx * 0.992
      let mut nvy = vy * 0.992
      if nx < 36.0 {
        nx = 36.0
        nvx = nvx.abs()
      } else if nx > 444.0 {
        nx = 444.0
        nvx = -nvx.abs()
      }
      if ny < 86.0 {
        ny = 86.0
        nvy = nvy.abs()
      } else if ny > 234.0 {
        ny = 234.0
        nvy = -nvy.abs()
      }
      curr.val = v(nx, ny)
      vel.val = v(nvx, nvy)
    })
    // Scene-owned script interpolates the orb using fixed_alpha() each frame.
    let _ = self.d.script(owner=orb, () => {
      for ;; {
        let a = self.d.fixed_alpha()
        let p = prev.val.lerp(curr.val, a)
        self.d.scene.node(orb).set_pos(p)
        hud_label.set_text(
          self.d.scene,
          hud_id,
          "Fixed ticks: \{fixed_ticks.val}  |  Policy: \{policy_name(self.d.resolution_policy())}  |  Arrows/WASD",
        )
        self.d.next_frame()
      }
    })
    bind_click(self.d, b_push, () => self.push_overlay("ARENA PAUSED"))
    bind_click(self.d, b_menu, () => self.go_menu(transition=Slide(Right, 0.45)))
    let _ = self.d.input.on(Early(0), ev => {
      match ev {
        KeyDown(Char('p'), repeat=false) => {
          self.push_overlay("ARENA PAUSED")
          Consume
        }
        KeyDown(Char('m') | Escape, repeat=false) => {
          self.go_menu(transition=Slide(Right, 0.45))
          Consume
        }
        KeyDown(Char('r'), repeat=false) => {
          ignore(self.cycle_policy())
          Consume
        }
        _ => Pass
      }
    })
  }
  self.d.replace_scene(s, transition~, on_enter=enter)
}

///|
/// Modal scene pushed onto the stack via `push_scene` (suspending the scene
/// underneath) and dismissed via `pop_scene(transition=Slide(Down, 0.35))`.
fn AppState::push_overlay(self : AppState, heading : String) -> Unit {
  let s = @scene.Scene::new()
  // Dim translucent-style backdrop (separate scene on top of the stack).
  let _ = s.spawn(
    visual=Solid,
    pos=v(0, 0),
    size=design,
    color=@math.Color::rgb8(18, 16, 36),
    z=-10,
  )
  let card = s.spawn(
    visual=Solid,
    pos=v(240, 160),
    size=@math.Size(340, 210),
    anchor=v(0.5, 0.5),
    color=@math.Color::rgb8(36, 34, 68),
    z=-2,
  )
  let _ = s.add_behavior(card, PulseBehavior::{
    base: 1.0,
    amp: 0.015,
    speed: 3.0,
    t: 0.0,
  })
  let _ = self.ui.large.spawn(
    s,
    heading,
    pos=v(240, 224),
    color=@math.Color::rgb8(255, 220, 120),
  )
  let _ = self.ui.small.spawn(
    s,
    "Underlying scene scripts, actions, behaviors & fixed step are SUSPENDED",
    pos=v(240, 190),
    color=@math.Color::rgb8(200, 205, 240),
  )
  let (depth_id, depth_label) = self.ui.small.spawn(
    s,
    "",
    pos=v(240, 168),
    color=@math.Color::rgb8(130, 235, 210),
  )
  let b_pop = add_button(
    s,
    self.ui,
    v(240, 118),
    @math.Size(220, 38),
    @math.Color::rgb8(76, 164, 122),
    "RESUME  (Pop / Slide Down)",
  )
  let _ = self.ui.small.spawn(
    s,
    "Press ESC / P / ENTER or click button   |   R: Cycle Policy",
    pos=v(240, 74),
    color=@math.Color::rgb8(165, 175, 210),
  )
  let enter = () => {
    let update_label = () => {
      depth_label.set_text(
        self.d.scene,
        depth_id,
        "Scene stack depth: \{self.d.scene_depth()}  |  Policy: \{policy_name(self.d.resolution_policy())}",
      )
    }
    update_label()
    bind_click(self.d, b_pop, () => {
      self.d.pop_scene(transition=Slide(Down, 0.35))
    })
    let _ = self.d.input.on(Early(0), ev => {
      match ev {
        KeyDown(Escape | Enter | Space | Char('p'), repeat=false) => {
          self.d.pop_scene(transition=Slide(Down, 0.35))
          Consume
        }
        KeyDown(Char('r'), repeat=false) => {
          ignore(self.cycle_policy())
          update_label()
          Consume
        }
        _ => Pass
      }
    })
  }
  self.d.push_scene(s, transition=Slide(Up, 0.35), on_enter=enter)
}

///|
fn main {
  let gpu = @app.open(title="Scenes & Runtime — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Game = @director.Director::new(@render.Camera2D(design))
  let state : AppState = {
    d,
    ui: Ui::new(gpu),
    art: Art::new(gpu),
    policies: [ShowAll, NoBorder, FixedWidth, FixedHeight, ExactFit],
    policy_idx: 0,
    behaviors_entered: 0,
    behaviors_exited: 0,
    active_behaviors: 0,
  }
  state.go_title()
  @app.run_game(gpu, d, design~, policy=ShowAll)
}
