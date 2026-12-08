///|
priv struct Particle {
  mut pos : @math.Vec2
  mut vel : @math.Vec2
  mut age : Double
  life : Double
  origin : @math.Vec2 // emitter position at birth (for radial forces)
  radial : Double
  tangential : Double
  size0 : Double
  size1 : Double
  spin0 : Double
  spin1 : Double
  color0 : @math.Color
  color1 : @math.Color
}

///|
/// A running particle effect. Show it with a node: `Custom(system)` — the
/// `Director` steps it every frame (`Scene::update`) and the node's position
/// is the emitter. The node's color tints and its opacity fades the
/// particles.
pub struct ParticleSystem {
  priv mut emitter : Emitter
  priv image : @scene.Image
  priv particles : Array[Particle]
  priv mut carry : Double // fractional particles owed
  priv mut elapsed : Double
  priv mut emitting : Bool
  priv mut pending_burst : Int32
  priv rng : @random.Rand
  // The image's texture corners, computed once (bottom-left, bottom-right,
  // top-right, top-left).
  priv uvs : FixedArray[(Double, Double)]
}

///|
/// Seeds for systems created without one: different for each system (so
/// two explosions don't look identical) yet the same on every run.
let next_seed : Ref[Int32] = Ref(0x5eed)

///|
/// `image` is drawn for every particle (often an additive soft glow).
/// A `seed` makes the effect repeat exactly (for tests and replays).
pub fn ParticleSystem::new(
  emitter : Emitter,
  image : @scene.Image,
  seed? : Int32,
) -> ParticleSystem {
  let s = match seed {
    Some(s) => s
    None => {
      next_seed.val = next_seed.val * 1103515245 + 12345
      next_seed.val
    }
  }
  let rng = @random.Rand::chacha8(
    seed=Bytes::makei(32, i => (s >> (i % 4 * 8)).to_byte()),
  )
  let unit = image.quad(@math.identity, { width: 1, height: 1, }, 0)
  {
    emitter,
    image,
    particles: [],
    carry: 0,
    elapsed: 0,
    emitting: true,
    pending_burst: 0,
    rng,
    uvs: FixedArray::makei(4, i => (unit[i].u, unit[i].v)),
  }
}

///|
pub fn ParticleSystem::emitter(self : ParticleSystem) -> Emitter {
  self.emitter
}

///|
/// Switch to another emitter config; live particles keep their course.
pub fn ParticleSystem::set_emitter(self : ParticleSystem, e : Emitter) -> Unit {
  self.emitter = e
  self.elapsed = 0
  self.emitting = true
}

///|
/// Live particles.
pub fn ParticleSystem::count(self : ParticleSystem) -> Int32 {
  self.particles.length()
}

///|
/// Stop emitting; live particles finish their lives.
pub fn ParticleSystem::stop(self : ParticleSystem) -> Unit {
  self.emitting = false
}

///|
/// Start over: remove live particles and emit from the beginning of
/// `duration` (cocos2d-x `resetSystem`).
pub fn ParticleSystem::restart(self : ParticleSystem) -> Unit {
  self.particles.clear()
  self.elapsed = 0
  self.carry = 0
  self.pending_burst = 0
  self.emitting = true
}

///|
/// Emit `n` particles at the next update, regardless of `rate`.
pub fn ParticleSystem::burst(self : ParticleSystem, n : Int32) -> Unit {
  if n > 0 {
    self.pending_burst += n
  }
}

///|
/// Not emitting and no particles left — safe to remove.
pub fn ParticleSystem::is_done(self : ParticleSystem) -> Bool {
  !self.emitting && self.pending_burst == 0 && self.particles.is_empty()
}

///|
fn mix(
  rng : @random.Rand,
  base : @math.Color,
  spread : @math.Color,
) -> @math.Color {
  let j = (v : Double) => if v == 0.0 { 0.0 } else { rng.double(min=-v, max=v) }
  {
    r: (base.r + j(spread.r)).clamp(min=0.0, max=1.0),
    g: (base.g + j(spread.g)).clamp(min=0.0, max=1.0),
    b: (base.b + j(spread.b)).clamp(min=0.0, max=1.0),
    a: (base.a + j(spread.a)).clamp(min=0.0, max=1.0),
  }
}

///|
/// The node's own transform (node → parent), from its world and parent
/// transforms.
fn local_of(ctx : @scene.UpdateContext) -> @math.Affine {
  match ctx.parent.inverse() {
    Some(inv) => inv * ctx.world
    None => @math.identity
  }
}

///|
fn ParticleSystem::spawn(
  self : ParticleSystem,
  ctx : @scene.UpdateContext,
) -> Unit {
  let e = self.emitter
  let rng = self.rng
  let pick = (spread : Double) => {
    if spread == 0.0 {
      0.0
    } else {
      rng.double(min=-spread, max=spread)
    }
  }
  let jitter : @math.Vec2 = {
    x: pick(e.spawn_area.x),
    y: pick(e.spawn_area.y),
  }
  let angle = e.angle.pick(rng)
  let speed = e.speed.pick(rng)
  let dir : @math.Vec2 = {
    x: @libm.cos(angle) * speed,
    y: @libm.sin(angle) * speed,
  }
  // Emit in the node's own frame, then carry position and velocity into the
  // simulation space — so a rotated, scaled or mirrored emitter shoots the
  // way it faces.
  let into = match e.space {
    World => ctx.world
    Relative => local_of(ctx)
    Local => @math.identity
  }
  let origin = into.apply(@math.zero)
  self.particles.push({
    pos: into.apply(jitter),
    vel: into.apply_vector(dir),
    age: 0,
    life: @cmp.maximum(e.life.pick(rng), 1.0e-3),
    origin,
    radial: e.radial_accel.pick(rng),
    tangential: e.tangential_accel.pick(rng),
    size0: e.start_size.pick(rng),
    size1: e.end_size.pick(rng),
    spin0: e.start_spin.pick(rng),
    spin1: e.end_spin.pick(rng),
    color0: mix(rng, e.start_color, e.start_color_var),
    color1: mix(rng, e.end_color, e.end_color_var),
  })
}

///|
pub impl @scene.Draw for ParticleSystem with fn animated(_self) {
  true
}

///|
/// Emit and move particles (called by `Scene::update`).
pub impl @scene.Draw for ParticleSystem with fn update(self, ctx) {
  let dt = if ctx.dt.is_nan() { 0.0 } else { @cmp.maximum(ctx.dt, 0.0) }
  if dt == 0.0 && self.pending_burst == 0 {
    return
  }
  let e = self.emitter
  // Exponential drag: the same fraction is lost per second at any frame rate.
  let keep = @libm.pow((1.0 - e.damping).clamp(min=0.0, max=1.0), dt)
  // Age and move existing particles first, so new ones start fresh.
  for p in self.particles {
    p.age += dt
    let radial_dir = (p.pos - p.origin).normalize()
    let tangent : @math.Vec2 = { x: -radial_dir.y, y: radial_dir.x, }
    let acc = e.gravity +
      radial_dir.scale(p.radial) +
      tangent.scale(p.tangential)
    p.vel = (p.vel + acc.scale(dt)).scale(keep)
    p.pos = p.pos + p.vel.scale(dt)
  }
  self.particles.retain(p => p.age < p.life)
  // Emit.
  let mut n = self.pending_burst
  self.pending_burst = 0
  if self.emitting {
    let span = match e.duration {
      Some(d) => @cmp.maximum(0.0, @cmp.minimum(dt, d - self.elapsed))
      None => dt
    }
    self.elapsed += dt
    self.carry += @cmp.maximum(e.rate, 0.0) * span
    // The tolerance keeps float drift (0.5 - 0.4 = 0.0999…) from losing a
    // particle at the end of a duration.
    let whole = @libm.floor(self.carry + 1.0e-9)
    self.carry = @cmp.maximum(self.carry - whole, 0.0)
    n += whole.to_int()
    if e.duration is Some(d) && self.elapsed >= d - 1.0e-9 {
      self.emitting = false
    }
  }
  for _ in 0..<n {
    if self.particles.length() >= e.max_particles {
      break
    }
    self.spawn(ctx)
  }
}

///|
pub impl @scene.Draw for ParticleSystem with fn draw(self, ctx) {
  let material = @render.Material(
    texture=self.image.texture,
    blend=self.image.blend,
    filter=self.image.filter,
  )
  let space = match self.emitter.space {
    World => @math.identity
    Relative => ctx.parent
    Local => ctx.world
  }
  let uv = self.uvs
  for p in self.particles {
    let t = (p.age / p.life).clamp(min=0.0, max=1.0)
    let half = (p.size0 + (p.size1 - p.size0) * t) / 2.0
    if half <= 0.0 {
      continue
    }
    let c = p.color0.lerp(p.color1, t) * ctx.color
    if c.a <= 0.0 {
      continue
    }
    let color = c.to_rgba8(premultiply=true)
    // The four corners of a spinning square, then into world space.
    let a = p.spin0 + (p.spin1 - p.spin0) * t
    let cx = @libm.cos(a) * half
    let sx = @libm.sin(a) * half
    let corner = (dx : Double, dy : Double, k : Int32) => {
      let w = space.apply({
        x: p.pos.x + dx * cx - dy * sx,
        y: p.pos.y + dx * sx + dy * cx,
      })
      ({ x: w.x, y: w.y, u: uv[k].0, v: uv[k].1, color, } : @render.Vertex)
    }
    ctx.push(
      Quad(material, [
        corner(-1, -1, 0),
        corner(1, -1, 1),
        corner(1, 1, 2),
        corner(-1, 1, 3),
      ]),
    )
  }
}

///|
/// Spawn a node running `system` at `pos` (the emitter). For one-shot
/// effects, destroy the node once `system.is_done()` — e.g. from a script:
/// `d.wait_until(() => fx.is_done()); d.scene.destroy(node)`.
pub fn spawn(
  scene : @scene.Scene,
  system : ParticleSystem,
  pos~ : @math.Vec2,
  parent? : @scene.NodeId,
  z~ : Int32 = 0,
  color~ : @math.Color = @math.white,
) -> @scene.NodeId {
  scene.spawn(parent?, visual=Custom(system), pos~, z~, color~)
}
