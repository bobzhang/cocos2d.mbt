///|
test "pixel font renders through the engine" {
  let s = @scene.Scene::new()
  let (id, label) = @common.spawn_text(
    s,
    "Hi 42!",
    pos=@math.Vec2(0, 0),
    pixel=1,
    anchor=@math.zero,
  )
  debug_inspect(
    label.measure(),
    content=(
      #|{ width: 23, height: 5 }
    ),
  )
  let cam = @render.Camera2D(@math.Size(24, 6), center=@math.Vec2(12, 3))
  inspect(
    s.render(cam).to_ascii(cols=24, rows=6),
    content=(
      #|........................
      #|#.#.###.....#.#.###..#..
      #|#.#..#......#.#...#..#..
      #|###..#......###.###..#..
      #|#.#..#........#.#.......
      #|#.#.###.......#.###..#..
    ),
  )
  label.set(s, id, "ok")
  debug_inspect(
    (label.text(), s.node(id).size()),
    content=(
      #|("OK", { width: 7, height: 5 })
    ),
  )
}

///|
test "every glyph" {
  let s = @scene.Scene::new()
  let text = "0123456789 ABCDEFGHIJKLM NOPQRSTUVWXYZ :.!-+/?*"
  let rows = []
  for line in text.split(" ") {
    let _ = @common.spawn_text(
      s,
      line.to_owned(),
      pos=@math.Vec2(0, (rows.length() * -6).to_double()),
      pixel=1,
      anchor=@math.zero,
    )
    rows.push(line.length())
  }
  let cam = @render.Camera2D(@math.Size(56, 24), center=@math.Vec2(28, -6))
  inspect(
    s.render(cam).to_ascii(cols=56, rows=24),
    content=(
      #|........................................................
      #|###..#..###.###.#.#.###.###.###.###.###.................
      #|#.#.##....#...#.#.#.#...#.....#.#.#.#.#.................
      #|#.#..#..###.###.###.###.###..#..###.###.................
      #|#.#..#..#.....#...#...#.#.#..#..#.#...#.................
      #|###.###.###.###...#.###.###..#..###.###.................
      #|........................................................
      #|.#..##...##.##..###.###..##.#.#.###...#.#.#.#...#.#.....
      #|#.#.#.#.#...#.#.#...#...#...#.#..#....#.#.#.#...###.....
      #|###.##..#...#.#.##..##..#.#.###..#....#.##..#...###.....
      #|#.#.#.#.#...#.#.#...#...#.#.#.#..#..#.#.#.#.#...#.#.....
      #|#.#.##...##.##..###.#....##.#.#.###..#..#.#.###.#.#.....
      #|........................................................
      #|##...#..##...#..##...##.###.#.#.#.#.#.#.#.#.#.#.###.....
      #|#.#.#.#.#.#.#.#.#.#.#....#..#.#.#.#.#.#.#.#.#.#...#.....
      #|#.#.#.#.##..#.#.##...#...#..#.#.#.#.###..#...#...#......
      #|#.#.#.#.#....#..#.#...#..#..#.#.#.#.###.#.#..#..#.......
      #|#.#..#..#.....#.#.#.##...#..###..#..#.#.#.#..#..###.....
      #|........................................................
      #|.........#............#.###.#.#.........................
      #|.#.......#.......#....#...#..#..........................
      #|.........#..###.###..#...##.#.#.........................
      #|.#...............#..#...................................
      #|.....#...#..........#....#..............................
    ),
  )
}

///|
test "procedural sfx presets are deterministic, bounded and non-silent" {
  let presets = [
    ("catch", @common.sfx_catch(rate=8000)),
    ("miss", @common.sfx_miss(rate=8000)),
    ("game_over", @common.sfx_game_over(rate=8000)),
    ("swap", @common.sfx_swap(rate=8000)),
    ("match", @common.sfx_match(rate=8000)),
    ("launch", @common.sfx_launch(rate=8000)),
    ("burst", @common.sfx_burst(rate=8000)),
  ]
  let summary = []
  for item in presets {
    let (name, pcm) = item
    assert_true(pcm.frames() > 0)
    assert_eq(pcm.channels, 1)
    assert_true(pcm.peak() > 0.1 && pcm.peak() <= 1.0)
    assert_true(pcm.rms() > 0.01)
    summary.push("\{name}:\{pcm.frames()}")
  }
  debug_inspect(
    summary,
    content=(
      #|[
      #|  "catch:1760",
      #|  "miss:2000",
      #|  "game_over:6560",
      #|  "swap:680",
      #|  "match:1760",
      #|  "launch:3360",
      #|  "burst:3840",
      #|]
    ),
  )
  // Determinism check (especially noise-based presets).
  assert_eq(
    @common.sfx_burst(rate=4000).samples,
    @common.sfx_burst(rate=4000).samples,
  )
}
