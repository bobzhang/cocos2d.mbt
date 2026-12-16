// Widgets showcase: nine-slice panels, buttons, horizontal & radial progress
// bars, stencil-masked avatar/spotlight (with alpha_threshold & invert),
// sprite-frame animation (`@action.Animate`), and a parallax background.

///|
let design : @math.Size = { width: 480, height: 320, }

///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
/// Procedural rounded-bezel 9-slice texture (32×32, 10px corners).
fn panel_pixels(
  fill : @math.Color,
  border : @math.Color,
  highlight : @math.Color,
) -> Bytes {
  let size = 32
  @common.rgba(size, size, (u, v) => {
    let x = u * size.to_double()
    let y = v * size.to_double()
    let rad = 7.0
    let cx = (x - size.to_double() / 2.0).abs() - (size.to_double() / 2.0 - rad)
    let cy = (y - size.to_double() / 2.0).abs() - (size.to_double() / 2.0 - rad)
    let ox = if cx > 0.0 { cx } else { 0.0 }
    let oy = if cy > 0.0 { cy } else { 0.0 }
    let dist = (ox * ox + oy * oy).sqrt() +
      (if cx < 0.0 && cy < 0.0 { if cx > cy { cx } else { cy } } else { 0.0 }) -
      rad
    if dist > 0.6 {
      @math.transparent
    } else if dist > -1.8 {
      let a = (0.6 - dist).clamp(min=0.0, max=1.0)
      { ..border, a: border.a * a, }
    } else if y < 6.0 {
      fill.lerp(highlight, (1.0 - y / 6.0) * 0.45)
    } else {
      fill
    }
  })
}

///|
/// Procedural ring texture for the radial progress bar.
fn ring_pixels(size : Int32) -> Bytes {
  @common.rgba(size, size, (u, v) => {
    let dx = u - 0.5
    let dy = v - 0.5
    let r = (dx * dx + dy * dy).sqrt() * 2.0
    let outer = ((0.96 - r) * size.to_double() * 0.5).clamp(min=0.0, max=1.0)
    let inner = ((r - 0.58) * size.to_double() * 0.5).clamp(min=0.0, max=1.0)
    let a = if outer < inner { outer } else { inner }
    { r: 1.0, g: 1.0, b: 1.0, a, }
  })
}

///|
/// Procedural colorful portrait pattern to show inside the stencil-masked avatar.
fn avatar_pixels(size : Int32) -> Bytes {
  @common.rgba(size, size, (u, v) => {
    let bg = @common.hsv(0.55 + u * 0.25, 0.65, 0.85 - v * 0.25)
    // A stylized smiling character silhouette inside the portrait.
    let hx = (u - 0.5) / 0.24
    let hy = (v - 0.38) / 0.24
    let head = hx * hx + hy * hy
    let bx = (u - 0.5) / 0.34
    let by = (v - 0.86) / 0.30
    let body = bx * bx + by * by
    if head < 1.0 {
      let e1 = (u - 0.42) * (u - 0.42) + (v - 0.35) * (v - 0.35)
      let e2 = (u - 0.58) * (u - 0.58) + (v - 0.35) * (v - 0.35)
      if e1 < 0.0014 || e2 < 0.0014 {
        @math.Color::rgb8(30, 32, 48)
      } else {
        @math.Color::rgb8(255, 218, 170)
      }
    } else if body < 1.0 {
      @math.Color::rgb8(230, 92, 110)
    } else {
      let stripe = (u * 8.0 + v * 8.0).to_int() % 2 == 0
      if stripe {
        bg
      } else {
        bg.lerp(@math.white, 0.16)
      }
    }
  })
}

///|
/// Procedural parallax mountain/hill ridge layer.
fn ridge_pixels(
  width : Int32,
  height : Int32,
  freq : Double,
  phase : Double,
  amp : Double,
  base_h : Double,
  top : @math.Color,
  bottom : @math.Color,
) -> Bytes {
  @common.rgba(width, height, (u, v) => {
    let y = 1.0 - v
    let h = base_h +
      amp * @libm.sin(u * freq * 2.0 * @libm.PI + phase) +
      amp * 0.45 * @libm.cos(u * freq * 4.3 * @libm.PI + phase * 1.7)
    if y <= h {
      top.lerp(bottom, (1.0 - y / (h + 0.01)).clamp(min=0.0, max=1.0))
    } else {
      @math.transparent
    }
  })
}

///|
/// Procedural 6-frame spinning golden coin sprite sheet (6 × 16×16 = 96×16).
fn coin_sheet_pixels() -> Bytes {
  let fw = 16
  let fh = 16
  let frames = 6
  let w = fw * frames
  @common.rgba(w, fh, (u, v) => {
    let px = (u * w.to_double()).to_int()
    let fi = (px / fw).clamp(min=0, max=frames - 1)
    let lu = (px % fw).to_double() / fw.to_double()
    let angle = fi.to_double() / frames.to_double() * @libm.PI
    let width_scale = @libm.cos(angle).abs()
    let rx = if width_scale < 0.18 { 0.18 } else { width_scale }
    let dx = (lu - 0.5) / (0.42 * rx)
    let dy = (v - 0.5) / 0.42
    let d = dx * dx + dy * dy
    if d > 1.0 {
      @math.transparent
    } else if d > 0.74 {
      @math.Color::rgb8(196, 132, 24)
    } else {
      let shine = (1.0 - ((lu - 0.38).abs() + (v - 0.35).abs())).clamp(
        min=0.0,
        max=1.0,
      )
      @math.Color::rgb8(245, 198, 48).lerp(
        @math.Color::rgb8(255, 246, 170),
        shine * 0.65,
      )
    }
  })
}

///|
fn main {
  let gpu = @app.open(title="cocos2d.mbt — widgets", width=960, height=640) catch {
    e => {
      @app.log("error: \{e}")
      return
    }
  }
  let d : @director.Director[Unit] = @director.Director::new(
    @render.Camera2D(design),
  )
  let s = d.scene
  let title_font = gpu.system_font(size=15.0, weight="bold")
  let ui_font = gpu.system_font(size=11.0, weight="bold")
  let small_font = gpu.system_font(size=9.5)

  // --- 1. Parallax background (sky, mountains, hills, foreground) ---
  let sky_tex = gpu.create_texture(
    4,
    64,
    @common.gradient_pixels(
      4,
      64,
      @math.Color::rgb8(18, 22, 54),
      @math.Color::rgb8(46, 56, 108),
    ),
  )
  let far_tex = gpu.create_texture(
    256,
    96,
    ridge_pixels(
      256,
      96,
      2.0,
      0.4,
      0.24,
      0.52,
      @math.Color::rgb8(54, 68, 124),
      @math.Color::rgb8(34, 42, 82),
    ),
  )
  let mid_tex = gpu.create_texture(
    256,
    72,
    ridge_pixels(
      256,
      72,
      3.0,
      1.7,
      0.20,
      0.44,
      @math.Color::rgb8(46, 94, 118),
      @math.Color::rgb8(28, 58, 76),
    ),
  )
  let near_tex = gpu.create_texture(
    256,
    48,
    ridge_pixels(
      256,
      48,
      5.0,
      2.6,
      0.16,
      0.40,
      @math.Color::rgb8(34, 118, 92),
      @math.Color::rgb8(18, 66, 54),
    ),
  )
  let parallax = @scene.Parallax::new(s, z=-10, name="parallax")
  let sky = s.spawn(
    visual=Sprite(@scene.Image(sky_tex, @math.Size(4, 64))),
    size=design,
    anchor=@math.zero,
  )
  parallax.add(sky, ratio=v(0.0, 0.0), offset=v(0, 0), z=0)
  let far = s.spawn(
    visual=Sprite(@scene.Image(far_tex, @math.Size(256, 96))),
    size=@math.Size(760, 140),
    anchor=@math.zero,
  )
  parallax.add(far, ratio=v(0.2, 0.05), offset=v(-140, 40), z=1)
  let mid = s.spawn(
    visual=Sprite(@scene.Image(mid_tex, @math.Size(256, 72))),
    size=@math.Size(760, 100),
    anchor=@math.zero,
  )
  parallax.add(mid, ratio=v(0.5, 0.1), offset=v(-140, 18), z=2)
  let near = s.spawn(
    visual=Sprite(@scene.Image(near_tex, @math.Size(256, 48))),
    size=@math.Size(760, 62),
    anchor=@math.zero,
  )
  parallax.add(near, ratio=v(0.9, 0.15), offset=v(-140, 0), z=3)

  // --- 2. Nine-slice panels ---
  let panel_tex = gpu.create_texture(
    32,
    32,
    panel_pixels(
      @math.Color::rgb8(24, 30, 48, a=225),
      @math.Color::rgb8(102, 134, 210),
      @math.Color::rgb8(82, 102, 168),
    ),
  )
  let btn_tex = gpu.create_texture(
    32,
    32,
    panel_pixels(
      @math.Color::rgb8(58, 118, 216),
      @math.Color::rgb8(152, 198, 255),
      @math.Color::rgb8(120, 178, 255),
    ),
  )
  let btn_down_tex = gpu.create_texture(
    32,
    32,
    panel_pixels(
      @math.Color::rgb8(38, 86, 172),
      @math.Color::rgb8(120, 168, 240),
      @math.Color::rgb8(64, 114, 200),
    ),
  )
  let fill_tex = gpu.create_texture(
    32,
    32,
    panel_pixels(
      @math.Color::rgb8(66, 214, 140),
      @math.Color::rgb8(168, 255, 204),
      @math.Color::rgb8(130, 245, 186),
    ),
  )
  let panel_img = @scene.Image(panel_tex, @math.Size(32, 32))
  let btn_img = @scene.Image(btn_tex, @math.Size(32, 32))
  let btn_down_img = @scene.Image(btn_down_tex, @math.Size(32, 32))
  let fill_img = @scene.Image(fill_tex, @math.Size(32, 32))
  let insets = @scene.Insets::uniform(10)

  // Top banner (wide nine-slice).
  let _ = s.spawn(
    visual=NineSlice(panel_img, insets),
    pos=v(240, 294),
    size=@math.Size(448, 36),
  )
  let _ = title_font.spawn(
    s,
    "Widgets · NineSlice · Stencil · Animate · Parallax",
    pos=v(240, 294),
    anchor=v(0.5, 0.5),
    color=@math.Color::rgb8(236, 242, 255),
  )

  // Left card: Stencil mask + animated sprite.
  let left_card = s.spawn(
    visual=NineSlice(panel_img, insets),
    pos=v(114, 152),
    size=@math.Size(196, 224),
  )
  let _ = ui_font.spawn(
    s,
    "Stencil Mask & Sprite Anim",
    pos=v(98, 204),
    anchor=v(0.5, 0.5),
    parent=left_card,
    color=@math.Color::rgb8(190, 212, 255),
  )

  // --- 3. Stencil-masked spotlight/avatar (alpha_threshold=0.5) ---
  let circle_tex = gpu.create_texture(64, 64, @common.ball_pixels(64))
  let avatar_tex = gpu.create_texture(96, 96, avatar_pixels(96))
  let clipper = s.spawn(parent=left_card, pos=v(98, 136), name="avatar_mask")
  let stencil = s.spawn(
    parent=clipper,
    visual=Sprite(@scene.Image(circle_tex, @math.Size(64, 64))),
    size=@math.Size(76, 76),
    name="circle_stencil",
  )
  let inverted = Ref(false)
  s.node(clipper).set_mask(Some(@scene.Mask(stencil, alpha_threshold=0.5)))
  let _ = s.spawn(
    parent=clipper,
    visual=Sprite(@scene.Image(avatar_tex, @math.Size(96, 96))),
    size=@math.Size(88, 88),
  )
  // Orbit the spotlight slightly so the mask motion is unmistakable.
  let _ = d.run(
    stencil,
    (@action.MoveBy(v(10, 0), dur=1.2).ease(InOut(Sine)) +
    @action.MoveBy(v(-10, 0), dur=1.2).ease(InOut(Sine))).forever(),
  )

  // --- 4. Sprite-frame animation (`@action.Animate` + `set_frames`) ---
  let coin_tex = gpu.create_texture(96, 16, coin_sheet_pixels())
  let coin_frames : Array[@scene.Image] = []
  for i in 0..<6 {
    coin_frames.push(
      @scene.Image(
        coin_tex,
        @math.Size(96, 16),
        frame=@math.Rect(i.to_double() * 16.0, 0.0, 16.0, 16.0),
        filter=Nearest,
      ),
    )
  }
  let coin = s.spawn(
    parent=left_card,
    visual=Sprite(coin_frames[0]),
    pos=v(60, 48),
    size=@math.Size(44, 44),
  )
  s.node(coin).set_frames(coin_frames)
  let anim_fwd : @action.Action[Unit] = @action.animate(6, dur=0.72)
  let anim_rev : @action.Action[Unit] = anim_fwd.reversed() catch {
    _ => anim_fwd
  }
  let reversed_anim = Ref(false)
  let anim_id = Ref(d.run(coin, anim_fwd.forever()))
  let _ = small_font.spawn(
    s,
    "6-frame coin",
    pos=v(60, 18),
    anchor=v(0.5, 0.5),
    parent=left_card,
    color=@math.Color::rgb8(170, 185, 220),
  )
  let _ = @ui.Button::new(
    s,
    d.input,
    visual=NineSlice(btn_img, insets),
    pressed=NineSlice(btn_down_img, insets),
    pos=v(140, 48),
    size=@math.Size(76, 30),
    parent=left_card,
    font=small_font,
    text="Reverse",
    on_click=() => {
      d.actions.stop(anim_id.val)
      reversed_anim.val = !reversed_anim.val
      anim_id.val = d.run(
        coin,
        (if reversed_anim.val { anim_rev } else { anim_fwd }).forever(),
      )
    },
  )

  // --- 5. Right card: ProgressBars & Buttons ---
  let right_card = s.spawn(
    visual=NineSlice(panel_img, insets),
    pos=v(346, 152),
    size=@math.Size(236, 224),
  )
  let _ = ui_font.spawn(
    s,
    "UI Buttons & Progress Bars",
    pos=v(118, 204),
    anchor=v(0.5, 0.5),
    parent=right_card,
    color=@math.Color::rgb8(190, 212, 255),
  )

  let progress = Ref(0.65)
  let hbar = @ui.ProgressBar::new(
    s,
    size=@math.Size(196, 24),
    value=progress.val,
    mode=LeftToRight,
    track=NineSlice(panel_img, @scene.Insets::uniform(6)),
    track_color=@math.Color::rgb8(180, 190, 220),
    fill=NineSlice(fill_img, @scene.Insets::uniform(6)),
    fill_color=@math.white,
    padding=@scene.Insets::uniform(3),
    pos=v(118, 172),
    parent=right_card,
  )
  let ring_tex = gpu.create_texture(64, 64, ring_pixels(64))
  let ring_img = @scene.Image(ring_tex, @math.Size(64, 64))
  let rbar = @ui.ProgressBar::new(
    s,
    size=@math.Size(58, 58),
    value=progress.val,
    mode=RadialCW,
    track=Sprite(ring_img),
    track_color=@math.Color::rgb8(48, 58, 86),
    fill=Sprite(ring_img),
    fill_color=@math.Color::rgb8(90, 224, 170),
    pos=v(52, 118),
    parent=right_card,
  )
  let (pct_node, pct_label) = ui_font.spawn(
    s,
    "65%",
    pos=v(52, 118),
    anchor=v(0.5, 0.5),
    parent=right_card,
    color=@math.white,
  )
  let sync_progress = (delta : Double) => {
    progress.val = (progress.val + delta).clamp(min=0.0, max=1.0)
    hbar.set_value(progress.val)
    rbar.set_value(progress.val)
    let pct = @libm.round(progress.val * 100.0).to_int()
    pct_label.set_text(s, pct_node, "\{pct}%")
  }

  let _ = @ui.Button::new(
    s,
    d.input,
    visual=NineSlice(btn_img, insets),
    pressed=NineSlice(btn_down_img, insets),
    pos=v(122, 130),
    size=@math.Size(64, 28),
    parent=right_card,
    font=small_font,
    text="-20%",
    on_click=() => sync_progress(-0.2),
  )
  let _ = @ui.Button::new(
    s,
    d.input,
    visual=NineSlice(btn_img, insets),
    pressed=NineSlice(btn_down_img, insets),
    pos=v(192, 130),
    size=@math.Size(64, 28),
    parent=right_card,
    font=small_font,
    text="+20%",
    on_click=() => sync_progress(0.2),
  )
  let _ = @ui.Button::new(
    s,
    d.input,
    visual=NineSlice(btn_img, insets),
    pressed=NineSlice(btn_down_img, insets),
    pos=v(157, 94),
    size=@math.Size(134, 28),
    parent=right_card,
    font=small_font,
    text="Toggle Invert Mask",
    on_click=() => {
      inverted.val = !inverted.val
      s
      .node(clipper)
      .set_mask(
        Some(@scene.Mask(stencil, alpha_threshold=0.5, inverted=inverted.val)),
      )
    },
  )

  // Disabled button demo + toggle.
  let clicks = Ref(0)
  let target_btn = @ui.Button::new(
    s,
    d.input,
    visual=NineSlice(btn_img, insets),
    pressed=NineSlice(btn_down_img, insets),
    pos=v(162, 42),
    size=@math.Size(124, 30),
    parent=right_card,
    font=small_font,
    text="Disabled",
    enabled=false,
    on_click=() => clicks.val += 1,
  )
  let _ = @ui.Button::new(
    s,
    d.input,
    visual=NineSlice(btn_img, insets),
    pressed=NineSlice(btn_down_img, insets),
    pos=v(56, 42),
    size=@math.Size(76, 30),
    parent=right_card,
    font=small_font,
    text="Toggle",
    on_click=() => {
      let next = !target_btn.is_enabled()
      target_btn.set_enabled(next)
      target_btn.set_text(
        if next {
          "Clicks: \{clicks.val}"
        } else {
          "Disabled"
        },
      )
    },
  )
  let _ = small_font.spawn(
    s,
    "Arrows / WASD scroll parallax",
    pos=v(240, 14),
    anchor=v(0.5, 0.5),
    color=@math.Color::rgb8(210, 224, 250),
  )

  // Gentle auto-scroll + arrow/WASD control for the parallax background.
  let _ = d.script(() => {
    let mut scroll_x = 0.0
    let mut scroll_y = 0.0
    let mut manual = false
    while true {
      let dt = d.delta()
      let ax = d.input.axis(Left, Right) + d.input.axis(Char('a'), Char('d'))
      let ay = d.input.axis(Down, Up) + d.input.axis(Char('s'), Char('w'))
      if ax != 0.0 || ay != 0.0 {
        manual = true
        scroll_x = (scroll_x - ax * 120.0 * dt).clamp(min=-140.0, max=140.0)
        scroll_y = (scroll_y - ay * 60.0 * dt).clamp(min=-30.0, max=30.0)
      } else if !manual {
        scroll_x = @libm.sin(d.time() * 0.65) * 95.0
        scroll_y = @libm.cos(d.time() * 0.45) * 10.0
      }
      parallax.set_pos(v(scroll_x, scroll_y))
      if target_btn.is_enabled() {
        target_btn.set_text("Clicks: \{clicks.val}")
      }
      d.next_frame()
    }
  })

  @app.run_game(gpu, d, design~, clear=@math.Color::rgb8(16, 20, 40))
}
