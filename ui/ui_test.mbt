///|
fn v(x : Double, y : Double) -> @math.Vec2 {
  @math.Vec2(x, y)
}

///|
fn test_font() -> @text.FontFace {
  let font = @text.Font::new(
    line_height=10.0,
    base=8.0,
    page_size=@math.Size(64, 64),
  )
  for i in 32..<127 {
    font.add_glyph(Int32::unsafe_to_char(i), {
      rect: @math.Rect(0, 0, 6, 8),
      offset: @math.zero,
      advance: 6.0,
      page: 0,
    })
  }
  @text.FontFace::new(font, [@arena.Handle::from_raw(3)])
}

///|
test "button: press scale, drag off/back, click, consume and disabled state" {
  let s = @scene.Scene::new()
  let inp = @input.Input::new()
  let img = @scene.Image(@arena.Handle::from_raw(0), @math.Size(32, 32))
  let clicks = Ref(0)
  let behind_hits = Ref(0)
  // A background node behind the button to verify Consume swallows clicks.
  let bg = s.spawn(visual=Solid, pos=v(0, 0), size=@math.Size(200, 100), z=-1)
  let _ = inp.on_node(bg, ev => {
    if ev is PointerDown(_) {
      behind_hits.val += 1
    }
    Pass
  })
  let btn = @ui.Button::new(
    s,
    inp,
    visual=NineSlice(img, @scene.Insets::uniform(6)),
    pos=v(100, 50),
    size=@math.Size(80, 40),
    press_scale=0.9,
    font=test_font(),
    text="GO",
    on_click=() => clicks.val += 1,
  )
  // Press inside button (center 100, 50): scales down, consumes event.
  inp.dispatch(s, PointerDown(id=1, pos=v(100, 50)))
  debug_inspect(
    (btn.is_pressed(), s.node(btn.node()).scale(), behind_hits.val),
    content="(true, { x: 0.9, y: 0.9 }, 0)",
  )
  // Drag outside button: pops back to rest scale, still claimed.
  inp.dispatch(s, PointerMove(id=1, pos=v(10, 10)))
  debug_inspect(
    (btn.is_pressed(), s.node(btn.node()).scale()),
    content="(false, { x: 1, y: 1 })",
  )
  // Release outside: does NOT trigger on_click.
  inp.dispatch(s, PointerUp(id=1, pos=v(10, 10)))
  debug_inspect((clicks.val, btn.is_pressed()), content="(0, false)")
  // Press near the right edge (x=139, inside [60..140] un-pressed, outside shrunk [64..136]),
  // then release at same spot: un-pressed hit-test still fires on_click!
  inp.dispatch(s, PointerDown(id=1, pos=v(139, 50)))
  inp.dispatch(s, PointerMove(id=1, pos=v(139, 50)))
  debug_inspect(btn.is_pressed(), content="true")
  inp.dispatch(s, PointerUp(id=1, pos=v(139, 50)))
  debug_inspect(
    (clicks.val, btn.is_pressed(), s.node(btn.node()).scale()),
    content="(1, false, { x: 1, y: 1 })",
  )
  // PointerCancel resets without clicking.
  inp.dispatch(s, PointerDown(id=1, pos=v(100, 50)))
  inp.dispatch(s, PointerCancel(id=1))
  debug_inspect((clicks.val, btn.is_pressed()), content="(1, false)")
  // Disabled button ignores clicks and passes events through.
  btn.set_enabled(false)
  inp.dispatch(s, PointerDown(id=1, pos=v(100, 50)))
  inp.dispatch(s, PointerUp(id=1, pos=v(100, 50)))
  debug_inspect(
    (btn.is_enabled(), clicks.val, behind_hits.val),
    content="(false, 1, 1)",
  )
  // Updating label text and destroying cleans up listener and node.
  btn.set_text("OK")
  btn.destroy()
  debug_inspect((s.is_alive(btn.node()), inp.length()), content="(false, 1)")
}

///|
test "progress bar: horizontal bar modes and ASCII snapshots" {
  let s = @scene.Scene::new()
  let bar_tex = @scene.Image(@arena.Handle::from_raw(0), @math.Size(32, 16))
  let bar = @ui.ProgressBar::new(
    s,
    size=@math.Size(160, 20),
    value=0.5,
    mode=LeftToRight,
    track=Solid,
    fill=Sprite(bar_tex),
    pos=v(80, 10),
  )
  let cam = @render.Camera2D(@math.Size(160, 20))
  inspect(
    s.render(cam).to_ascii(cols=16, rows=2),
    content=(
      #|AAAAAAAA########
      #|AAAAAAAA########
    ),
  )
  // Verify Sprite UV crops to half width [0..0.5].
  let cmds = s.draw_commands()
  guard cmds[1] is Quad(_, q) else { fail("expected fill quad") }
  debug_inspect((q[0].u, q[1].u), content="(0, 0.5)")
  // RightToLeft at 25%.
  bar.set_mode(RightToLeft)
  bar.set_value(0.25)
  inspect(
    s.render(cam).to_ascii(cols=16, rows=2),
    content=(
      #|############AAAA
      #|############AAAA
    ),
  )
  // 0% draws only track; value is clamped.
  bar.set_value(-0.5)
  debug_inspect(bar.value(), content="0")
  inspect(
    s.render(cam).to_ascii(cols=16, rows=2),
    content=(
      #|################
      #|################
    ),
  )
}

///|
test "progress bar: radial CW and CCW modes" {
  let s = @scene.Scene::new()
  let bar = @ui.ProgressBar::new(
    s,
    size=@math.Size(80, 80),
    value=0.25,
    mode=RadialCW,
    fill=Sprite(@scene.Image(@arena.Handle::from_raw(0), @math.Size(32, 32))),
    pos=v(40, 40),
  )
  let cam = @render.Camera2D(@math.Size(80, 80))
  // 25% clockwise fills top-right quadrant.
  inspect(
    s.render(cam).to_ascii(cols=8, rows=4),
    content=(
      #|....AAAA
      #|....AAAA
      #|........
      #|........
    ),
  )
  // 50% clockwise fills right half.
  bar.set_value(0.5)
  inspect(
    s.render(cam).to_ascii(cols=8, rows=4),
    content=(
      #|....AAAA
      #|....AAAA
      #|....AAAA
      #|....AAAA
    ),
  )
  // 25% counter-clockwise fills top-left quadrant.
  bar.set_mode(RadialCCW)
  bar.set_value(0.25)
  inspect(
    s.render(cam).to_ascii(cols=8, rows=4),
    content=(
      #|AAAA....
      #|AAAA....
      #|........
      #|........
    ),
  )
}

///|
test "button swaps pressed/disabled visuals and progress bar honors vertical + NineSlice + padding" {
  let s = @scene.Scene::new()
  let inp = @input.Input::new()
  let norm = @scene.Image(@arena.Handle::from_raw(0), @math.Size(40, 20))
  let down = @scene.Image(@arena.Handle::from_raw(1), @math.Size(40, 20))
  let off = @scene.Image(@arena.Handle::from_raw(2), @math.Size(40, 20))
  let btn = @ui.Button::new(
    s,
    inp,
    visual=Sprite(norm),
    pressed=Sprite(down),
    disabled=Sprite(off),
    pos=v(20, 10),
    press_scale=1.0,
  )
  let cam = @render.Camera2D(@math.Size(40, 20))
  inspect(s.render(cam).to_ascii(cols=4, rows=1), content="AAAA")
  inp.dispatch(s, PointerDown(id=0, pos=v(20, 10)))
  inspect(s.render(cam).to_ascii(cols=4, rows=1), content="BBBB")
  inp.dispatch(s, PointerUp(id=0, pos=v(20, 10)))
  inspect(s.render(cam).to_ascii(cols=4, rows=1), content="AAAA")
  btn.set_enabled(false)
  inspect(s.render(cam).to_ascii(cols=4, rows=1), content="CCCC")
  btn.destroy()
  // Vertical BottomToTop progress bar with NineSlice fill and padding.
  let fill_img = @scene.Image(@arena.Handle::from_raw(0), @math.Size(16, 16))
  let vbar = @ui.ProgressBar::new(
    s,
    size=@math.Size(40, 80),
    value=0.5,
    mode=BottomToTop,
    track=Solid,
    fill=NineSlice(fill_img, @scene.Insets::uniform(4)),
    padding=@scene.Insets::uniform(10),
    pos=v(20, 40),
  )
  let vcam = @render.Camera2D(@math.Size(40, 80))
  inspect(
    s.render(vcam).to_ascii(cols=4, rows=8),
    content=(
      #|####
      #|####
      #|####
      #|####
      #|#AA#
      #|#AA#
      #|#AA#
      #|####
    ),
  )
  vbar.destroy()
}

///|
test "button honors cancel, focus_lost, external scale on disable, and clip/mask containment" {
  let s = @scene.Scene::new()
  let inp = @input.Input::new()
  let clicks = Ref(0)
  // Clipped parent panel [0..60] × [0..60]; button spans [20..100] × [15..45]
  // so [60..100] is clipped out!
  let panel = s.spawn(pos=v(0, 0), size=@math.Size(60, 60))
  s.node(panel).set_clip(true)
  // Stencil mask on panel: only [20..60] × [0..60], with an inverted hole at [20..30] × [0..60].
  let hole = s.spawn(
    parent=panel,
    visual=Solid,
    pos=v(20, 0),
    size=@math.Size(10, 60),
  )
  s.node(panel).set_mask(Some(@scene.Mask(hole, inverted=true)))
  let btn = @ui.Button::new(
    s,
    inp,
    visual=Solid,
    parent=panel,
    pos=v(60, 30),
    size=@math.Size(80, 30),
    press_scale=0.9,
    on_click=() => clicks.val += 1,
  )
  // Press on visible portion (x=45), drag into clipped-out portion (x=80): pops out of pressed.
  inp.dispatch(s, PointerDown(id=1, pos=v(45, 30)))
  debug_inspect(btn.is_pressed(), content="true")
  inp.dispatch(s, PointerMove(id=1, pos=v(80, 30)))
  debug_inspect(btn.is_pressed(), content="false")
  // Release on clipped-out portion (x=80): must NOT fire on_click!
  inp.dispatch(s, PointerUp(id=1, pos=v(80, 30)))
  debug_inspect(clicks.val, content="0")
  // Press on visible portion (x=45), drag into inverted stencil hole (x=25): pops out, no click!
  inp.dispatch(s, PointerDown(id=1, pos=v(45, 30)))
  inp.dispatch(s, PointerMove(id=1, pos=v(25, 30)))
  debug_inspect(btn.is_pressed(), content="false")
  inp.dispatch(s, PointerUp(id=1, pos=v(25, 30)))
  debug_inspect(clicks.val, content="0")
  // Press and release on visible portion (x=45): fires on_click!
  inp.dispatch(s, PointerDown(id=1, pos=v(45, 30)))
  inp.dispatch(s, PointerUp(id=1, pos=v(45, 30)))
  debug_inspect(clicks.val, content="1")
  // focus_lost delivers PointerCancel and resets cleanly without clicking.
  inp.dispatch(s, PointerDown(id=2, pos=v(45, 30)))
  inp.focus_lost(s)
  debug_inspect(
    (btn.is_pressed(), s.node(btn.node()).scale(), clicks.val),
    content="(false, { x: 1, y: 1 }, 1)",
  )
  // External scale on an unpressed button is preserved when disabling.
  s.node(btn.node()).set_scale(v(2, 2))
  btn.set_enabled(false)
  debug_inspect(s.node(btn.node()).scale(), content="{ x: 2, y: 2 }")
  // Explicit cancel resets an active press without clicking.
  btn.set_enabled(true)
  inp.dispatch(s, PointerDown(id=3, pos=v(45, 30)))
  btn.cancel()
  debug_inspect(
    (btn.is_pressed(), s.node(btn.node()).scale(), clicks.val),
    content="(false, { x: 2, y: 2 }, 1)",
  )
  // Cancelling unpaused claims resets an active button press without clicking.
  inp.dispatch(s, PointerDown(id=4, pos=v(45, 30)))
  assert_true(btn.is_pressed())
  inp.cancel_claims(s, only_unpaused=true)
  debug_inspect(
    (btn.is_pressed(), s.node(btn.node()).scale(), clicks.val),
    content="(false, { x: 2, y: 2 }, 1)",
  )
  inp.dispatch(s, PointerUp(id=4, pos=v(45, 30)))
  debug_inspect(clicks.val, content="1")
  btn.destroy()
}

///|
test "progress bar crops trimmed atlas sprites against untrimmed source_size" {
  let s = @scene.Scene::new()
  // 100×20 untrimmed bar with 10px trimmed off left and right -> packed 80×20 at offset (10, 0).
  let trimmed = @scene.Image(
    @arena.Handle::from_raw(0),
    @math.Size(80, 20),
    frame=@math.Rect(0, 0, 80, 20),
    offset=v(10, 0),
    source_size=@math.Size(100, 20),
  )
  let bar = @ui.ProgressBar::new(
    s,
    size=@math.Size(100, 20),
    value=0.5,
    mode=LeftToRight,
    fill=Sprite(trimmed),
    pos=v(50, 10),
  )
  let cmds = s.draw_commands()
  guard cmds[0] is Quad(_, q) else { fail("expected fill quad") }
  // Filled [0..50] intersects packed [10..90] -> draws [10..50] with UV u in [0..0.5].
  debug_inspect((q[0].x, q[1].x, q[0].u, q[1].u), content="(10, 50, 0, 0.5)")
  // At 5% (0..5), entirely inside trimmed left margin -> emits no draw.
  bar.set_value(0.05)
  inspect(s.draw_commands().length(), content="0")
  bar.destroy()
  // RadialCW on trimmed square sprite: 100×100 untrimmed, 20px margin all around (packed [20..80]×[20..80]).
  let trimmed_ring = @scene.Image(
    @arena.Handle::from_raw(0),
    @math.Size(60, 60),
    frame=@math.Rect(0, 0, 60, 60),
    offset=v(20, 20),
    source_size=@math.Size(100, 100),
  )
  let rbar = @ui.ProgressBar::new(
    s,
    size=@math.Size(100, 100),
    value=0.25,
    mode=RadialCW,
    fill=Sprite(trimmed_ring),
    pos=v(50, 50),
  )
  let rcmds = s.draw_commands()
  guard rcmds[0] is Triangles(_, verts, _) else { fail("expected radial tris") }
  // All clipped vertices must lie within packed bounds [20..80] × [20..80],
  // and top-right quadrant stays in [50..80] × [50..80].
  for vx in verts {
    assert_true(vx.x >= 49.999 && vx.x <= 80.001)
    assert_true(vx.y >= 49.999 && vx.y <= 80.001)
    assert_true(vx.u >= 0.499 && vx.u <= 1.001)
    assert_true(vx.v >= -0.001 && vx.v <= 0.501)
  }
  rbar.destroy()
}
