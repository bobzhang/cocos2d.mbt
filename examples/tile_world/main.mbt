// Tile World: walk around Gem Island (arrows / WASD, or tap and hold) and
// collect the gems. The map (`world.tmj`) and its tileset (`tiles.png`) are
// loaded through `@asset.Assets` scopes; solid tiles are marked with a tile
// property and water ripples use Tiled tile animations.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
type Game = @director.Director[Unit]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
/// Half the player's collision box.
let half : Double = 5.0

///|
/// Would a player box centered at `p` overlap a solid tile?
fn blocked(
  map : @tilemap.TileMap,
  layers : Array[@tilemap.TileLayer],
  p : @math.Vec2,
) -> Bool {
  let corners = [
    v(p.x - half, p.y - half),
    v(p.x + half, p.y - half),
    v(p.x - half, p.y + half),
    v(p.x + half, p.y + half),
  ]
  corners
  .iter()
  .any(c => {
    match map.cell_at(c) {
      None => true // off the map
      Some((col, row)) => layers.iter().any(l => map.flag(l, col, row, "solid"))
    }
  })
}

///|
fn start(
  gpu : @app.Gpu,
  d : Game,
  tm : @asset.TileMapAsset,
  ball : @asset.TextureAsset,
  star : @asset.TextureAsset,
  glow : @asset.TextureAsset,
) -> Unit {
  let s = d.scene
  let map = tm.map
  let family = "ui-rounded, \"SF Pro Rounded\", \"Nunito\", system-ui, sans-serif"
  let small = gpu.system_font(family~, size=11, weight="600")
  let big = gpu.system_font(family~, size=20, weight="800")
  let world = s.spawn(name="world")
  let _ = tm.spawn_layers(s, parent=world)
  let solid_layers = [
    map.tile_layer("ground").unwrap(),
    map.tile_layer("decor").unwrap(),
  ]
  let size = map.pixel_size()

  // Fireflies over the forest. `Relative`: they live on the map, so they
  // scroll with it.
  let fireflies = @particles.ParticleSystem::new(
    {
      ..@particles.Emitter::default(),
      space: Relative,
      rate: 6,
      max_particles: 40,
      life: @particles.Range(3, max=6),
      angle: @particles.Range(0, max=2.0 * @libm.PI),
      speed: @particles.Range(4, max=12),
      tangential_accel: @particles.Range(-6, max=6),
      spawn_area: v(90, 50),
      start_size: @particles.Range(5, max=8),
      end_size: @particles.Range(2),
      start_color: @math.Color(1.0, 0.95, 0.5, a=0.9),
      end_color: @math.Color(0.8, 1.0, 0.4, a=0),
    },
    glow.image(blend=Additive),
  )
  let _ = @particles.spawn(s, fireflies, pos=v(160, 260), parent=world, z=5)

  // Gems from the map's object layer.
  let gems = []
  for o in map.objects("things") {
    if o.kind == "pickup" {
      let at = map.object_pos(o)
      let g = s.spawn(
        parent=world,
        visual=Sprite(star.image()),
        pos=at,
        z=2,
        color=@common.hsv(0.5 + gems.length().to_double() * 0.06, 0.5, 1.0),
      )
      s.node(g).set_scale(v(0.5, 0.5))
      let _ = d.run(g, Forever(RotateBy(2.0, dur=1.0)))
      let _ = d.run(
        g,
        Forever(
          Eased(InOut(Sine), MoveBy(v(0, 3), dur=0.6)) +
          Eased(InOut(Sine), MoveBy(v(0, -3), dur=0.6)),
        ),
      )
      gems.push(g)
    }
  }
  let total = gems.length()

  // The player: a ball with a soft shadow.
  let spawn = map.objects("things").iter().find_first(o => o.name == "player")
  let start_at = spawn
    .map(o => map.object_pos(o))
    .unwrap_or(v(size.width / 2.0, size.height / 2.0))
  let player = s.spawn(parent=world, pos=start_at, z=3)
  let shadow = s.spawn(
    parent=player,
    visual=Sprite(glow.image()),
    pos=v(0, -5),
    color=@math.Color(0, 0, 0, a=0.45),
  )
  s.node(shadow).set_scale(v(0.6, 0.25))
  let body = s.spawn(
    parent=player,
    visual=Sprite(ball.image()),
    pos=v(0, 2),
    color=@math.Color::rgb8(255, 120, 90),
  )
  s.node(body).set_scale(v(0.45, 0.45))

  // HUD, kept in place over the scrolling world.
  let hud = s.spawn(name="hud", z=100)
  let _ = s.spawn(
    parent=hud,
    visual=Solid,
    pos=v(0, 286),
    size=@math.Size(480, 34),
    color=@math.Color(0.02, 0.05, 0.12, a=0.45),
  )
  let title = match map.props.get("title") {
    Some(String(t)) => t
    _ => "Tile World"
  }
  let _ = big.spawn(s, title, pos=v(14, 302), anchor=v(0, 0.5), parent=hud)
  let (counter, counter_label) = small.spawn(
    s,
    "Gems 0 / \{total}",
    pos=v(466, 302),
    anchor=v(1, 0.5),
    parent=hud,
    color=@math.Color::rgb8(255, 230, 140),
  )
  let _ = small.spawn(
    s,
    "Arrows / WASD, or tap and hold to walk",
    pos=v(240, 12),
    parent=hud,
    color=@math.Color(1, 1, 1, a=0.75),
  )

  // Tap and hold to walk toward the pointer.
  let target : Ref[@math.Vec2?] = Ref(None)
  let to_world = (p : @math.Vec2) => p - s.node(world).pos()
  let _ = d.input.on(Late(0), ev => {
    match ev {
      PointerDown(pos~, ..) | PointerMove(pos~, ..) => {
        target.val = Some(to_world(pos))
        Consume
      }
      PointerUp(_) | PointerCancel(_) => {
        target.val = None
        Consume
      }
      _ => Pass
    }
  })

  // The game loop: movement, collision, pickups, scrolling.
  let found = Ref(0)
  let clamp_view = (p : @math.Vec2) => {
    v(
      p.x.clamp(min=design.width / 2.0, max=size.width - design.width / 2.0),
      p.y.clamp(min=design.height / 2.0, max=size.height - design.height / 2.0),
    )
  }
  // The camera stays put (so the HUD does too); the world layer scrolls
  // under it, like cocos2d-x's `Follow` action.
  let view = Ref(clamp_view(start_at))
  let scroll = () => {
    s.node(world).set_pos(v(design.width / 2.0, design.height / 2.0) - view.val)
  }
  scroll()
  let _ = d.script(() => {
    for ;; {
      d.next_frame()
      let dt = d.delta()
      let inp = d.input
      let keys = v(
        (inp.axis(Left, Right) + inp.axis(Char('a'), Char('d'))).clamp(
          min=-1.0,
          max=1.0,
        ),
        (inp.axis(Down, Up) + inp.axis(Char('s'), Char('w'))).clamp(
          min=-1.0,
          max=1.0,
        ),
      )
      let p = s.node(player).pos()
      let dir = if keys != @math.zero {
        keys.normalize()
      } else {
        match target.val {
          Some(t) if t.distance(p) > 4.0 => (t - p).normalize()
          _ => @math.zero
        }
      }
      let step = dir.scale(90.0 * dt)
      // Move along each axis separately, so walls let you slide.
      let p = if blocked(map, solid_layers, v(p.x + step.x, p.y)) {
        p
      } else {
        v(p.x + step.x, p.y)
      }
      let p = if blocked(map, solid_layers, v(p.x, p.y + step.y)) {
        p
      } else {
        v(p.x, p.y + step.y)
      }
      s.node(player).set_pos(p)
      // A little waddle while walking.
      let wobble = if dir == @math.zero {
        0.0
      } else {
        @libm.sin(d.time() * 18.0) * 0.12
      }
      s.node(body).set_rotation(wobble)
      // Pick up gems.
      for g in gems {
        if s.is_alive(g) && s.node(g).pos().distance(p) < 11.0 {
          let at = s.node(g).pos()
          s.destroy(g)
          found.val += 1
          counter_label.set_text(s, counter, "Gems \{found.val} / \{total}")
          let fx = @particles.ParticleSystem::new(
            { ..@particles.sparkle(), space: Relative, },
            star.image(blend=Additive),
          )
          let fx_node = @particles.spawn(s, fx, pos=at, parent=world, z=4)
          let _ = d.script(owner=fx_node, () => {
            d.wait_until(() => fx.is_done())
            s.destroy(fx_node)
          })
          if found.val == total {
            let (banner, _) = big.spawn(
              s,
              "You found all \{total} gems!",
              pos=v(240, 170),
              parent=hud,
              color=@math.Color::rgb8(255, 230, 140),
            )
            s.node(banner).set_scale(v(0.2, 0.2))
            let _ = d.run(
              banner,
              Eased(Out(Back(overshoot=2.0)), ScaleTo(v(1, 1), dur=0.5)),
            )
          }
        }
      }
      // Follow the player smoothly, never showing past the map's edges.
      view.val = view.val.lerp(clamp_view(p), @cmp.minimum(1.0, 6.0 * dt))
      scroll()
    }
  })
}

///|
fn main {
  let gpu = @app.open(title="Tile World — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Game = @director.Director::new(@render.Camera2D(design))
  let assets = @app.assets(gpu)
  let sprites = assets.scope("sprites")
  let ball = assets.register_texture(
    "procedural/ball",
    gpu.create_texture(32, 32, @common.ball_pixels(32)),
    @math.Size(32, 32),
    scope=sprites,
  )
  let star = assets.register_texture(
    "procedural/star",
    gpu.create_texture(32, 32, @common.star_pixels(32)),
    @math.Size(32, 32),
    scope=sprites,
  )
  let glow = assets.register_texture(
    "procedural/glow",
    gpu.create_texture(32, 32, @common.glow_pixels(32)),
    @math.Size(32, 32),
    scope=sprites,
  )
  let island = assets.scope("island")
  let map_load = assets.load_tilemap("world.tmj", scope=island)
  let _ = d.script(() => {
    let tm = map_load.wait(d) catch {
      err => {
        @app.log("cocos2d.mbt: \{err}")
        return
      }
    }
    start(gpu, d, tm, ball, star, glow)
  })
  @app.run_game(gpu, d, design~, clear=@math.Color::rgb8(40, 90, 170))
}
