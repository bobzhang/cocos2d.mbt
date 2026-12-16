///|
test "nine-slice batches into one draw call with exact corner sizes and uvs" {
  let s = @scene.Scene::new()
  let img = @scene.Image(@arena.Handle::from_raw(0), @math.Size(32, 32))
  let panel = s.spawn(
    visual=NineSlice(img, @scene.Insets::uniform(8)),
    pos=v(20, 20),
    size=@math.Size(120, 60),
    anchor=@math.zero,
  )
  debug_inspect(s.node(panel).size(), content="{ width: 120, height: 60 }")
  let cmds = s.draw_commands()
  // 9 non-empty quads, all batched into one Draw op (36 verts, 18 tris).
  inspect(cmds.length(), content="9")
  let plan = s.render(@render.Camera2D(@math.Size(160, 100)))
  inspect(
    plan.summary(),
    content=(
      #|verts=36 indices=54
      #|draw tex=#0 Normal Linear tris=18
    ),
  )
  // Check bottom-left corner (quad 0): world [20..28] × [20..28], uv u=[0..0.25], v=[0.75..1]
  guard cmds[0] is Quad(_, bl) else { fail("expected quad") }
  debug_inspect(
    bl.map(vx => (vx.x, vx.y, vx.u, vx.v)),
    content=(
      #|<FixedArray:
      #|  [
      #|    (20, 20, 0, 1),
      #|    (28, 20, 0.25, 1),
      #|    (28, 28, 0.25, 0.75),
      #|    (20, 28, 0, 0.75),
      #|  ]>
    ),
  )
  // Check center slice (quad 4): world [28..132] × [28..72], uv u=[0.25..0.75], v=[0.25..0.75]
  guard cmds[4] is Quad(_, mid) else { fail("expected quad") }
  debug_inspect(
    mid.map(vx => (vx.x, vx.y, vx.u, vx.v)),
    content=(
      #|<FixedArray:
      #|  [
      #|    (28, 28, 0.25, 0.75),
      #|    (132, 28, 0.75, 0.75),
      #|    (132, 72, 0.75, 0.25),
      #|    (28, 72, 0.25, 0.25),
      #|  ]>
    ),
  )
  // Check top-right corner (quad 8): world [132..140] × [72..80], uv u=[0.75..1], v=[0..0.25]
  guard cmds[8] is Quad(_, tr) else { fail("expected quad") }
  debug_inspect(
    tr.map(vx => (vx.x, vx.y, vx.u, vx.v)),
    content=(
      #|<FixedArray:
      #|  [
      #|    (132, 72, 0.75, 0.25),
      #|    (140, 72, 1, 0.25),
      #|    (140, 80, 1, 0),
      #|    (132, 80, 0.75, 0),
      #|  ]>
    ),
  )
  // ASCII golden frame of the panel.
  inspect(
    plan.to_ascii(cols=16, rows=10),
    content=(
      #|................
      #|................
      #|..AAAAAAAAAAAA..
      #|..AAAAAAAAAAAA..
      #|..AAAAAAAAAAAA..
      #|..AAAAAAAAAAAA..
      #|..AAAAAAAAAAAA..
      #|..AAAAAAAAAAAA..
      #|................
      #|................
    ),
  )
}

///|
test "nine-slice edge cases: shrunk below insets, 3-slice, zero insets, default size" {
  let s = @scene.Scene::new()
  let img = @scene.Image(@arena.Handle::from_raw(1), @math.Size(32, 32))
  // Shrunk smaller than left+right (16) and top+bottom (16): 4 corners only.
  let small = s.spawn(
    visual=NineSlice(img, @scene.Insets::uniform(8)),
    size=@math.Size(10, 10),
    anchor=@math.zero,
  )
  inspect(s.draw_commands().length(), content="4")
  s.destroy(small)
  // Horizontal 3-slice (top = bottom = 0).
  let bar = s.spawn(
    visual=NineSlice(img, @scene.Insets::symmetric(8, 0)),
    size=@math.Size(100, 16),
    anchor=@math.zero,
  )
  inspect(s.draw_commands().length(), content="3")
  s.destroy(bar)
  // Zero insets: 1 quad, defaults to image size and centered anchor.
  let plain = s.spawn(visual=NineSlice(img, @scene.Insets::uniform(0)))
  debug_inspect(
    (s.node(plain).size(), s.node(plain).anchor(), s.draw_commands().length()),
    content="({ width: 32, height: 32 }, { x: 0.5, y: 0.5 }, 1)",
  )
}

///|
test "nine-slice honors atlas sub-frame, flip_x and rotated frames" {
  let atlas_img = @scene.Image(
    @arena.Handle::from_raw(0),
    @math.Size(64, 64),
    frame=@math.Rect(32, 0, 16, 16),
    flip_x=true,
  )
  // Asymmetric insets: left=4, right=2. With flip_x, left destination gets 2px
  // sampling the original right edge, right destination gets 4px sampling left edge.
  let quads = atlas_img.nine_slice_quads(
    @scene.Insets(4, 2, 0, 0),
    @math.identity,
    @math.Size(20, 10),
    0xFFFFFFFF,
  )
  inspect(quads.length(), content="3")
  // Left slice width should be 2 (0..2), right slice width should be 4 (16..20).
  debug_inspect(
    (quads[0][0].x, quads[0][1].x, quads[2][0].x, quads[2][1].x),
    content="(0, 2, 16, 20)",
  )
  // Left slice samples from u=0.75 (original right of [32..48]/64) inward to 0.71875.
  debug_inspect((quads[0][0].u, quads[0][1].u), content="(0.75, 0.71875)")
}

///|
test "nine-slice preserves trimmed atlas margins (source_size + offset + flips)" {
  // 32×32 untrimmed source with a 2px transparent border trimmed on all sides:
  // packed frame is 28×28 at offset (2, 2).
  let trimmed = @scene.Image(
    @arena.Handle::from_raw(0),
    @math.Size(28, 28),
    frame=@math.Rect(0, 0, 28, 28),
    offset=v(2, 2),
    source_size=@math.Size(32, 32),
  )
  // Stretched to 100×60 with 8px uniform insets: corners keep their 2px
  // transparent margins, drawing at [2..8] and [92..98] in X.
  let quads = trimmed.nine_slice_quads(
    @scene.Insets::uniform(8),
    @math.identity,
    @math.Size(100, 60),
    0xFFFFFFFF,
  )
  inspect(quads.length(), content="9")
  // Bottom-left corner: [2..8] × [2..8]
  debug_inspect(
    (quads[0][0].x, quads[0][1].x, quads[0][0].y, quads[0][2].y),
    content="(2, 8, 2, 8)",
  )
  // Center slice: [8..92] × [8..52]
  debug_inspect(
    (quads[4][0].x, quads[4][1].x, quads[4][0].y, quads[4][2].y),
    content="(8, 92, 8, 52)",
  )
  // Top-right corner: [92..98] × [52..58]
  debug_inspect(
    (quads[8][0].x, quads[8][1].x, quads[8][0].y, quads[8][2].y),
    content="(92, 98, 52, 58)",
  )
  // Asymmetric trim with flip_x: 4px left margin, 0px right margin -> flipped
  // puts the 4px transparent margin on the right!
  let asym = @scene.Image(
    @arena.Handle::from_raw(0),
    @math.Size(28, 32),
    frame=@math.Rect(0, 0, 28, 32),
    offset=v(4, 0),
    source_size=@math.Size(32, 32),
    flip_x=true,
  )
  let fquads = asym.nine_slice_quads(
    @scene.Insets(8, 8, 0, 0),
    @math.identity,
    @math.Size(100, 32),
    0xFFFFFFFF,
  )
  // Left corner [0..8], center [8..92], right corner [92..96] (4px trimmed margin on right).
  debug_inspect(
    (fquads[0][0].x, fquads[0][1].x, fquads[2][0].x, fquads[2][1].x),
    content="(0, 8, 92, 96)",
  )
}

///|
test "nine-slice leaves no center gap when opposite insets >= source dimension" {
  let s = @scene.Scene::new()
  let img = @scene.Image(@arena.Handle::from_raw(0), @math.Size(32, 32))
  // Insets sum to 48 > 32 in both axes, stretched onto a 100×60 panel.
  let _ = s.spawn(
    visual=NineSlice(img, @scene.Insets(24, 24, 20, 20)),
    size=@math.Size(100, 60),
    anchor=@math.zero,
  )
  let cmds = s.draw_commands()
  // 2×2 partition (no empty center gap): 4 quads covering [0..50] & [50..100] × [0..30] & [30..60].
  inspect(cmds.length(), content="4")
  guard cmds[0] is Quad(_, bl) else { fail("expected quad") }
  guard cmds[1] is Quad(_, br) else { fail("expected quad") }
  debug_inspect(
    (bl[0].x, bl[1].x, br[0].x, br[1].x),
    content="(0, 50, 50, 100)",
  )
  let plan = s.render(@render.Camera2D(@math.Size(100, 60)))
  inspect(
    plan.to_ascii(cols=10, rows=4),
    content=(
      #|AAAAAAAAAA
      #|AAAAAAAAAA
      #|AAAAAAAAAA
      #|AAAAAAAAAA
    ),
  )
}
