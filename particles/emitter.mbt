///|
/// A random value between `min` and `max` (inclusive of `min`).
#derive(Debug, Eq)
pub(all) struct Range {
  min : Double
  max : Double
}

///|
/// `Range(x)` is exactly `x`; `Range(a, b)` is anything in between.
pub fn Range::Range(min : Double, max? : Double) -> Range {
  { min, max: max.unwrap_or(min), }
}

///|
fn Range::pick(self : Range, rng : @random.Rand) -> Double {
  if self.max <= self.min {
    self.min
  } else {
    rng.double(min=self.min, max=self.max)
  }
}

///|
/// Where particles live once emitted.
#derive(Debug, Eq)
pub(all) enum Space {
  /// In the world: moving the emitter leaves a trail (smoke from a moving
  /// rocket). cocos2d-x `PositionType::FREE`.
  World
  /// In the emitter node's space: they move with it (a torch's flame).
  /// cocos2d-x `PositionType::GROUPED`.
  Local
  /// In the emitter's *parent's* space: moving the emitter leaves a trail,
  /// but moving or scrolling the parent carries the particles along (smoke
  /// from a ship on a scrolling map). cocos2d-x `PositionType::RELATIVE`.
  Relative
}

///|
/// How a particle system emits and moves particles — the knobs of a
/// cocos2d-x `ParticleSystem` in gravity mode, as plain data. Start from a
/// preset (`fire()`, `smoke()`, …) and adjust with `{ ..fire(), rate: 80 }`.
/// Angles are radians (0 = right, counter-clockwise); distances are world
/// units; colors fade from `start_color ± start_color_var` to
/// `end_color ± end_color_var`.
#derive(Debug, Eq)
pub(all) struct Emitter {
  /// Particles emitted per second.
  rate : Double
  /// Cap on live particles.
  max_particles : Int32
  /// How long to emit, or `None` for ever.
  duration : Double?
  life : Range
  angle : Range
  speed : Range
  /// Constant acceleration (e.g. `(0, -300)` to fall).
  gravity : @math.Vec2
  /// Acceleration away from (positive) or toward the emitter.
  radial_accel : Range
  /// Acceleration perpendicular to that: makes swirls.
  tangential_accel : Range
  /// Fraction of velocity lost per second (air drag), `0..1` — the same at
  /// any frame rate.
  damping : Double
  /// Particles start anywhere within ± this of the emitter.
  spawn_area : @math.Vec2
  start_size : Range
  end_size : Range
  start_spin : Range
  end_spin : Range
  start_color : @math.Color
  start_color_var : @math.Color
  end_color : @math.Color
  end_color_var : @math.Color
  space : Space
}

///|
let no_var : @math.Color = { r: 0, g: 0, b: 0, a: 0, }

///|
/// A plain emitter: 20 white particles a second, flying up and fading.
pub fn Emitter::default() -> Emitter {
  {
    rate: 20,
    max_particles: 200,
    duration: None,
    life: Range(1.0, max=2.0),
    angle: Range(@libm.PI / 2.0),
    speed: Range(40, max=80),
    gravity: @math.zero,
    radial_accel: Range(0),
    tangential_accel: Range(0),
    damping: 0,
    spawn_area: @math.zero,
    start_size: Range(16),
    end_size: Range(4),
    start_spin: Range(0),
    end_spin: Range(0),
    start_color: @math.white,
    start_color_var: no_var,
    end_color: @math.white.with_alpha(0),
    end_color_var: no_var,
    space: World,
  }
}

///|
/// Flickering flame: rises, shrinks, yellow → red → gone. Use an additive
/// soft-glow image.
pub fn fire() -> Emitter {
  {
    ..Emitter::default(),
    rate: 140,
    max_particles: 300,
    life: Range(0.4, max=1.0),
    angle: Range(@libm.PI / 2.0 - 0.25, max=@libm.PI / 2.0 + 0.25),
    speed: Range(30, max=80),
    radial_accel: Range(-10),
    spawn_area: { x: 10, y: 3, },
    start_size: Range(26, max=40),
    end_size: Range(6, max=12),
    start_color: { r: 1, g: 0.75, b: 0.25, a: 0.9, },
    start_color_var: { r: 0, g: 0.1, b: 0.1, a: 0.1, },
    end_color: { r: 0.9, g: 0.15, b: 0.05, a: 0, },
  }
}

///|
/// Slow grey puffs that grow as they rise and drift.
pub fn smoke() -> Emitter {
  {
    ..Emitter::default(),
    rate: 18,
    max_particles: 80,
    life: Range(2.5, max=4.0),
    angle: Range(@libm.PI / 2.0 - 0.3, max=@libm.PI / 2.0 + 0.3),
    speed: Range(20, max=45),
    gravity: { x: 8, y: 4, },
    spawn_area: { x: 6, y: 2, },
    start_size: Range(18, max=28),
    end_size: Range(60, max=90),
    start_spin: Range(-1, max=1),
    end_spin: Range(-2, max=2),
    start_color: { r: 0.55, g: 0.55, b: 0.6, a: 0.55, },
    start_color_var: { r: 0.05, g: 0.05, b: 0.05, a: 0.1, },
    end_color: { r: 0.3, g: 0.3, b: 0.35, a: 0, },
  }
}

///|
/// A fountain of drops arcing up and falling under gravity.
pub fn fountain() -> Emitter {
  {
    ..Emitter::default(),
    rate: 120,
    max_particles: 400,
    life: Range(1.6, max=2.2),
    angle: Range(@libm.PI / 2.0 - 0.18, max=@libm.PI / 2.0 + 0.18),
    speed: Range(190, max=240),
    gravity: { x: 0, y: -260, },
    start_size: Range(8, max=12),
    end_size: Range(4),
    start_color: { r: 0.5, g: 0.8, b: 1.0, a: 1, },
    start_color_var: { r: 0.1, g: 0.1, b: 0, a: 0, },
    end_color: { r: 0.2, g: 0.4, b: 1.0, a: 0.2, },
  }
}

///|
/// A swirling spiral galaxy (radial pull + tangential spin).
pub fn galaxy() -> Emitter {
  {
    ..Emitter::default(),
    rate: 160,
    max_particles: 500,
    life: Range(2.5, max=4.0),
    angle: Range(0, max=2.0 * @libm.PI),
    speed: Range(50, max=70),
    radial_accel: Range(-60, max=-40),
    tangential_accel: Range(70, max=90),
    start_size: Range(10, max=18),
    end_size: Range(2, max=4),
    start_color: { r: 0.55, g: 0.45, b: 1.0, a: 1, },
    start_color_var: { r: 0.3, g: 0.2, b: 0, a: 0, },
    end_color: { r: 1.0, g: 0.4, b: 0.8, a: 0, },
  }
}

///|
/// Snow drifting down over a wide area.
pub fn snow() -> Emitter {
  {
    ..Emitter::default(),
    rate: 40,
    max_particles: 300,
    life: Range(5, max=7),
    angle: Range(-@libm.PI / 2.0 - 0.2, max=-@libm.PI / 2.0 + 0.2),
    speed: Range(25, max=45),
    gravity: { x: 6, y: -6, },
    spawn_area: { x: 260, y: 0, },
    start_size: Range(4, max=10),
    end_size: Range(3, max=8),
    start_spin: Range(0),
    end_spin: Range(-3, max=3),
    start_color: { r: 1, g: 1, b: 1, a: 0.9, },
    end_color: { r: 1, g: 1, b: 1, a: 0.6, },
  }
}

///|
/// A one-off burst of glittering sparks (set `duration` short or use
/// `ParticleSystem::burst`).
pub fn sparkle() -> Emitter {
  {
    ..Emitter::default(),
    rate: 300,
    max_particles: 120,
    duration: Some(0.15),
    life: Range(0.5, max=1.0),
    angle: Range(0, max=2.0 * @libm.PI),
    speed: Range(60, max=160),
    gravity: { x: 0, y: -120, },
    damping: 0.9,
    start_size: Range(6, max=12),
    end_size: Range(0),
    start_spin: Range(0),
    end_spin: Range(-6, max=6),
    start_color: { r: 1, g: 0.9, b: 0.5, a: 1, },
    start_color_var: { r: 0, g: 0.1, b: 0.4, a: 0, },
    end_color: { r: 1, g: 0.6, b: 0.2, a: 0, },
  }
}
