// Gem Swap: swap neighbouring gems to line up three or more. Drag a gem
// toward a neighbour, or tap one and then the other. Matches pop, gems fall,
// cascades chain into combos — each move is one async script.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
let cols : Int32 = 8

///|
let rows : Int32 = 8

///|
let cell : Double = 32.0

///|
/// Bottom-left corner of the board.
let origin : @math.Vec2 = { x: 112, y: 24, }

///|
type Game = @director.Director[Unit]

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
/// Centre of a cell (row 0 = bottom) in board coordinates.
fn cell_pos(c : Int32, r : Int32) -> @math.Vec2 {
  v(c.to_double() * cell + cell / 2.0, r.to_double() * cell + cell / 2.0)
}

///|
priv struct Gem {
  node : @scene.NodeId
  kind : Int32
}

///|
priv struct Sfx {
  audio : @app.Audio
  swap : @app.Sound
  match_ : @app.Sound
}

///|
priv struct Board {
  d : Game
  rng : @random.Rand
  sfx : Sfx
  atlas : @atlas.Atlas
  tex : @arena.Handle[@render.Texture]
  ui : @text.FontFace
  big : @text.FontFace
  layer : @scene.NodeId // clips the gems to the board
  fx : @scene.NodeId // effects above the board, unclipped
  grid : Array[Gem?] // cols × rows, index c + r * cols
  mut score : Int32
  mut best_combo : Int32
  mut busy : Bool
  mut selected : (Int32, Int32)?
  mut idle : Double
  score_label : (@scene.NodeId, @text.Label)
}

///|
fn Board::at(self : Board, c : Int32, r : Int32) -> Gem? {
  if c < 0 || r < 0 || c >= cols || r >= rows {
    None
  } else {
    self.grid[c + r * cols]
  }
}

///|
fn Board::set(self : Board, c : Int32, r : Int32, g : Gem?) -> Unit {
  self.grid[c + r * cols] = g
}

///|
fn Board::kind(self : Board, c : Int32, r : Int32) -> Int32 {
  match self.at(c, r) {
    Some(g) => g.kind
    None => -1
  }
}

///|
fn Board::image(
  self : Board,
  name : String,
  blend~ : @render.Blend = Normal,
) -> @scene.Image {
  self.atlas.image(self.tex, name, blend~).unwrap()
}

///|
fn Board::new_gem(self : Board, kind : Int32, at : @math.Vec2) -> Gem {
  let node = self.d.scene.spawn(
    parent=self.layer,
    visual=Sprite(self.image("gem\{kind}")),
    pos=at,
  )
  { node, kind, }
}

///|
/// Cells in runs of three or more, across or down.
fn Board::matches(self : Board) -> Array[(Int32, Int32)] {
  let hit = Array::make(cols * rows, false)
  for r in 0..<rows {
    for c = 0; c < cols; {
      let k = self.kind(c, r)
      let mut e = c + 1
      while e < cols && self.kind(e, r) == k {
        e += 1
      }
      if k >= 0 && e - c >= 3 {
        for i in c..<e {
          hit[i + r * cols] = true
        }
      }
      continue e
    }
  }
  for c in 0..<cols {
    for r = 0; r < rows; {
      let k = self.kind(c, r)
      let mut e = r + 1
      while e < rows && self.kind(c, e) == k {
        e += 1
      }
      if k >= 0 && e - r >= 3 {
        for i in r..<e {
          hit[c + i * cols] = true
        }
      }
      continue e
    }
  }
  let out = []
  for i, h in hit {
    if h {
      out.push((i % cols, i / cols))
    }
  }
  out
}

///|
/// Swap two cells' gems in the grid only (no animation).
fn Board::swap_cells(
  self : Board,
  a : (Int32, Int32),
  b : (Int32, Int32),
) -> Unit {
  let ga = self.at(a.0, a.1)
  self.set(a.0, a.1, self.at(b.0, b.1))
  self.set(b.0, b.1, ga)
}

///|
/// A swap that would make a match, if any (for hints and shuffles).
fn Board::find_move(self : Board) -> ((Int32, Int32), (Int32, Int32))? {
  for r in 0..<rows {
    for c in 0..<cols {
      for n in [(c + 1, r), (c, r + 1)] {
        if n.0 < cols && n.1 < rows {
          self.swap_cells((c, r), n)
          let ok = !self.matches().is_empty()
          self.swap_cells((c, r), n)
          if ok {
            return Some(((c, r), n))
          }
        }
      }
    }
  }
  None
}

///|
/// Fill the board with gems, avoiding ready-made matches.
fn Board::fill(self : Board) -> Unit {
  for r in 0..<rows {
    for c in 0..<cols {
      let mut k = self.rng.int(limit=6)
      while (c >= 2 && self.kind(c - 1, r) == k && self.kind(c - 2, r) == k) ||
            (r >= 2 && self.kind(c, r - 1) == k && self.kind(c, r - 2) == k) {
        k = self.rng.int(limit=6)
      }
      // Drop in from above, row by row.
      let g = self.new_gem(k, cell_pos(c, r) + v(0, 300))
      let _ = self.d.run(
        g.node,
        Wait(c.to_double() * 0.03 + r.to_double() * 0.05) +
        Eased(Out(Bounce), MoveTo(cell_pos(c, r), dur=0.6)),
      )
      self.set(c, r, Some(g))
    }
  }
}

///|
fn Board::burst(self : Board, at : @math.Vec2, kind : Int32) -> Unit {
  let s = self.d.scene
  let fx = @particles.ParticleSystem::new(
    {
      ..@particles.sparkle(),
      rate: 400,
      max_particles: 24,
      duration: Some(0.06),
      speed: @particles.Range(50, max=130),
      start_size: @particles.Range(6, max=11),
      start_color: gem_colors[kind],
      end_color: gem_colors[kind].with_alpha(0),
      space: Relative,
    },
    self.image("star", blend=Additive),
  )
  let node = @particles.spawn(s, fx, pos=origin + at, parent=self.fx)
  let _ = self.d.script(owner=node, () => {
    self.d.wait_until(() => fx.is_done())
    s.destroy(node)
  })
}

///|
/// A short floating text, e.g. "+30" or "COMBO x3".
fn Board::float_text(
  self : Board,
  text : String,
  at : @math.Vec2,
  face : @text.FontFace,
  color : @math.Color,
) -> Unit {
  let (node, _) = face.spawn(
    self.d.scene,
    text,
    pos=at,
    color~,
    parent=self.fx,
    z=5,
  )
  self.d.scene.node(node).set_scale(v(0.4, 0.4))
  let _ = self.d.run(
    node,
    Eased(Out(Back(overshoot=2.5)), ScaleTo(v(1, 1), dur=0.25)) +
    (
      Eased(Out(Quad), MoveBy(v(0, 30), dur=0.8)) |
      Eased(In(Quad), FadeTo(0, dur=0.8))
    ) +
    RemoveSelf,
  )
}

///|
/// Play one move: swap, then pop, drop and refill until the board is
/// still. Runs as a script; the board ignores input until it ends.
async fn Board::play_move(
  self : Board,
  a : (Int32, Int32),
  b : (Int32, Int32),
) -> Unit {
  let d = self.d
  let s = d.scene
  guard self.at(a.0, a.1) is Some(ga) && self.at(b.0, b.1) is Some(gb) else {
    return
  }
  self.busy = true
  defer {
    self.busy = false
  }
  let slide = (g : Gem, to : (Int32, Int32)) => {
    d.run(g.node, Eased(InOut(Quad), MoveTo(cell_pos(to.0, to.1), dur=0.16)))
  }
  let _ = self.sfx.audio.play(self.sfx.swap, volume=0.6)
  let _ = slide(ga, b)
  d.play(gb.node, Eased(InOut(Quad), MoveTo(cell_pos(a.0, a.1), dur=0.16)))
  self.swap_cells(a, b)
  let mut found = self.matches()
  if found.is_empty() {
    // Not a match: shake and swap back.
    let _ = self.sfx.audio.play(self.sfx.swap, volume=0.4, pitch=0.78)
    let _ = slide(ga, a)
    d.play(gb.node, Eased(InOut(Quad), MoveTo(cell_pos(b.0, b.1), dur=0.16)))
    self.swap_cells(a, b)
    return
  }
  let mut combo = 1
  while !found.is_empty() {
    // Pop.
    let gained = found.length() * 10 * combo
    self.score += gained
    let (sid, slabel) = self.score_label
    slabel.set_text(s, sid, "Score \{self.score}")
    let mut center = @math.zero
    for p in found {
      let (c, r) = p
      guard self.at(c, r) is Some(g) else { continue }
      self.burst(cell_pos(c, r), g.kind)
      let _ = d.run(
        g.node,
        ScaleTo(v(1.3, 1.3), dur=0.08) +
        (ScaleTo(v(0.1, 0.1), dur=0.18) | FadeTo(0, dur=0.18)) +
        RemoveSelf,
      )
      self.set(c, r, None)
      center = center + cell_pos(c, r)
    }
    center = center.scale(1.0 / found.length().to_double())
    let pitch = @libm.pow(
      2.0,
      @cmp.minimum(combo - 1, 10).to_double() * 2.0 / 12.0,
    )
    let pan = (center.x / (cols.to_double() * cell) * 2.0 - 1.0) * 0.5
    let _ = self.sfx.audio.play(self.sfx.match_, volume=0.75, pitch~, pan~)
    self.float_text("+\{gained}", origin + center, self.ui, @math.white)
    if combo >= 2 {
      self.float_text(
        "COMBO x\{combo}!",
        v(240, 160),
        self.big,
        @math.Color::rgb8(255, 220, 100),
      )
      self.best_combo = @cmp.maximum(self.best_combo, combo)
    }
    d.wait(0.22)
    // Drop what's above the holes, and refill from the top.
    let falling = []
    for c in 0..<cols {
      let mut to = 0
      for r in 0..<rows {
        if self.at(c, r) is Some(g) {
          if r != to {
            self.set(c, to, Some(g))
            self.set(c, r, None)
            falling.push(
              d.run(
                g.node,
                Eased(
                  Out(Bounce),
                  MoveTo(
                    cell_pos(c, to),
                    dur=0.35 + (r - to).to_double() * 0.04,
                  ),
                ),
              ),
            )
          }
          to += 1
        }
      }
      for r in to..<rows {
        let g = self.new_gem(
          self.rng.int(limit=6),
          cell_pos(c, rows + r - to) + v(0, 8),
        )
        self.set(c, r, Some(g))
        falling.push(
          d.run(
            g.node,
            Eased(
              Out(Bounce),
              MoveTo(cell_pos(c, r), dur=0.4 + (rows - to).to_double() * 0.04),
            ),
          ),
        )
      }
    }
    d.wait_until(() => falling.iter().all(id => !d.actions.is_running(id)))
    found = self.matches()
    combo += 1
  }
  // No moves left: reshuffle (gems fly up and drop back in).
  if self.find_move() is None {
    self.float_text("Shuffle!", v(240, 160), self.big, @math.white)
    for i, g in self.grid {
      if g is Some(gem) {
        let _ = d.run(
          gem.node,
          Eased(In(Back(overshoot=1.5)), MoveBy(v(0, 320), dur=0.4)) +
          RemoveSelf,
        )
      }
      self.grid[i] = None
    }
    d.wait(0.45)
    self.fill()
    d.wait(1.0)
  }
}

///|
fn Board::try_swap(
  self : Board,
  a : (Int32, Int32),
  b : (Int32, Int32),
) -> Unit {
  if (a.0 - b.0).abs() + (a.1 - b.1).abs() != 1 || self.busy {
    return
  }
  self.selected = None
  self.idle = 0.0
  let _ = self.d.script(() => self.play_move(a, b))
}

///|
fn Board::cell_at(_self : Board, p : @math.Vec2) -> (Int32, Int32)? {
  let q = p - origin
  let c = @libm.floor(q.x / cell).to_int()
  let r = @libm.floor(q.y / cell).to_int()
  if c < 0 || r < 0 || c >= cols || r >= rows {
    None
  } else {
    Some((c, r))
  }
}

///|
fn main {
  let gpu = @app.open(title="Gem Swap — cocos2d.mbt") catch {
    err => {
      @app.log("cocos2d.mbt: \{err}")
      return
    }
  }
  let d : Game = @director.Director::new(@render.Camera2D(design))
  let s = d.scene
  let (atlas, tex) = make_atlas(gpu)
  let family = "ui-rounded, \"SF Pro Rounded\", system-ui, sans-serif"
  let ui = gpu.system_font(family~, size=14, weight="800")
  let big = gpu.system_font(family~, size=30, weight="900")
  let small = gpu.system_font(family~, size=10, weight="600")
  let sky = gpu.create_texture(
    4,
    64,
    @common.gradient_pixels(
      4,
      64,
      @math.Color::rgb8(50, 30, 90),
      @math.Color::rgb8(15, 10, 35),
    ),
  )
  let _ = s.spawn(
    visual=Sprite(@scene.Image(sky, @math.Size(4, 64))),
    size=design,
    anchor=@math.zero,
    z=-10,
  )
  // The board: a checkered panel, and a clipping layer for the gems.
  let panel = s.spawn(
    visual=Solid,
    pos=origin - v(6, 6),
    size=@math.Size(
      cols.to_double() * cell + 12.0,
      rows.to_double() * cell + 12.0,
    ),
    color=@math.Color(0, 0, 0, a=0.35),
    z=-5,
  )
  ignore(panel)
  for r in 0..<rows {
    for c in 0..<cols {
      let _ = s.spawn(
        visual=Solid,
        pos=origin + v(c.to_double() * cell, r.to_double() * cell),
        size=@math.Size(cell, cell),
        color=@math.Color(1, 1, 1, a=if (c + r) % 2 == 0 { 0.06 } else { 0.02 }),
        z=-4,
      )
    }
  }
  let layer = s.spawn(
    pos=origin,
    size=@math.Size(cols.to_double() * cell, rows.to_double() * cell),
  )
  s.node(layer).set_clip(true)
  let fx = s.spawn(z=10)
  let score_label = ui.spawn(
    s,
    "Score 0",
    pos=v(56, 250),
    z=20,
    color=@math.Color::rgb8(255, 230, 140),
  )
  let _ = big.spawn(s, "Gem", pos=v(56, 290), z=20)
  let _ = big.spawn(s, "Swap", pos=v(424, 290), z=20)
  let _ = small.spawn(
    s,
    "Drag a gem onto a neighbour, or tap two gems, to line up three",
    pos=v(240, 10),
    z=20,
    color=@math.Color(1, 1, 1, a=0.7),
  )
  let (combo_node, combo_label) = small.spawn(
    s,
    "Best combo: -",
    pos=v(56, 230),
    z=20,
    color=@math.Color(1, 1, 1, a=0.7),
  )
  let audio = @app.open_audio()
  let sfx : Sfx = {
    audio,
    swap: audio.create_pcm(@common.sfx_swap()),
    match_: audio.create_pcm(@common.sfx_match()),
  }
  let (mute_node, mute_label) = small.spawn(
    s,
    "M: Mute",
    pos=v(424, 250),
    z=20,
    color=@math.Color(1, 1, 1, a=0.7),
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
              "Muted (M)"
            } else {
              "M: Mute"
            },
          )
          Consume
        }
        _ => Pass
      }
    },
    while_paused=true,
  )
  let board : Board = {
    d,
    rng: @random.Rand(),
    sfx,
    atlas,
    tex,
    ui,
    big,
    layer,
    fx,
    grid: Array::make(cols * rows, None),
    score: 0,
    best_combo: 0,
    busy: false,
    selected: None,
    idle: 0,
    score_label,
  }
  board.fill()

  // A glowing ring marks the selected gem.
  let marker = s.spawn(
    parent=layer,
    visual=Sprite(board.image("glow", blend=Additive)),
    z=-1,
    color=@math.Color::rgb8(255, 240, 180),
  )
  s.node(marker)..set_scale(v(1.3, 1.3))..set_visible(false) |> ignore
  let _ = d.run(
    marker,
    Forever(
      Eased(InOut(Sine), FadeTo(0.5, dur=0.4)) +
      Eased(InOut(Sine), FadeTo(1.0, dur=0.4)),
    ),
  )

  // Input: drag across a cell edge to swap, or tap two neighbours.
  let press : Ref[((Int32, Int32), @math.Vec2)?] = Ref(None)
  let _ = d.input.on(Late(0), ev => {
    match ev {
      PointerDown(pos~, ..) => {
        board.idle = 0.0
        match board.cell_at(pos) {
          Some(c) if !board.busy => {
            match board.selected {
              Some(sel) if (sel.0 - c.0).abs() + (sel.1 - c.1).abs() == 1 => {
                board.try_swap(sel, c)
                press.val = None
              }
              _ => {
                board.selected = Some(c)
                press.val = Some((c, pos))
              }
            }
            Consume
          }
          _ => Pass
        }
      }
      PointerMove(pos~, ..) =>
        match press.val {
          Some((c, start)) => {
            let delta = pos - start
            if delta.length() > cell * 0.45 {
              let step = if delta.x.abs() > delta.y.abs() {
                (if delta.x > 0.0 { 1 } else { -1 }, 0)
              } else {
                (0, if delta.y > 0.0 { 1 } else { -1 })
              }
              press.val = None
              board.try_swap(c, (c.0 + step.0, c.1 + step.1))
            }
            Consume
          }
          None => Pass
        }
      PointerUp(_) | PointerCancel(_) => {
        press.val = None
        Consume
      }
      _ => Pass
    }
  })

  // Per frame: the selection marker, best-combo text, and an idle hint.
  let _ = d.script(() => {
    for ;; {
      d.next_frame()
      match board.selected {
        Some((c, r)) if !board.busy =>
          s.node(marker)..set_visible(true)..set_pos(cell_pos(c, r)) |> ignore
        _ => s.node(marker).set_visible(false)
      }
      if board.best_combo >= 2 {
        combo_label.set_text(s, combo_node, "Best combo: x\{board.best_combo}")
      }
      board.idle += d.delta()
      if board.idle > 6.0 && !board.busy {
        board.idle = 0.0
        if board.find_move() is Some((a, _)) && board.at(a.0, a.1) is Some(g) {
          let _ = d.run(
            g.node,
            RotateBy(0.25, dur=0.08) +
            RotateBy(-0.5, dur=0.16) +
            RotateBy(0.25, dur=0.08),
          )
        }
      }
    }
  })
  @app.run_game(gpu, d, design~)
}
