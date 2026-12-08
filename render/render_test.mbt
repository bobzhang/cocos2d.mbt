///|
fn tex(i : Int32) -> @render.Material {
  @render.Material(texture=@arena.Handle::from_raw(i))
}

///|
fn at(x : Double, y : Double) -> @math.Affine {
  @math.Affine::translation(@math.Vec2(x, y))
}

///|
let unit : @math.Rect = @math.Rect(0, 0, 10, 10)

///|
test "batching merges same-material neighbors only" {
  let cmds : Array[@render.DrawCmd] = [
    Quad(tex(1), @render.quad(at(0, 0), unit)),
    Quad(tex(1), @render.quad(at(10, 0), unit)),
    Quad(tex(2), @render.quad(at(20, 0), unit)),
    Quad(tex(1), @render.quad(at(30, 0), unit)),
    Quad(
      @render.Material(texture=@arena.Handle::from_raw(1), blend=Additive),
      @render.quad(at(40, 0), unit),
    ),
  ]
  inspect(
    @render.batch(cmds).summary(),
    content=(
      #|verts=20 indices=30
      #|draw tex=#1 Normal Linear tris=4
      #|draw tex=#2 Normal Linear tris=2
      #|draw tex=#1 Normal Linear tris=2
      #|draw tex=#1 Additive Linear tris=2
    ),
  )
}

///|
test "clip changes split batches and nest by intersection" {
  let cmds : Array[@render.DrawCmd] = [
    Quad(tex(1), @render.quad(at(0, 0), unit)),
    PushClip(@math.Rect(0, 0, 100, 100)),
    Quad(tex(1), @render.quad(at(10, 0), unit)),
    PushClip(@math.Rect(50, 50, 100, 100)),
    Quad(tex(1), @render.quad(at(60, 60), unit)),
    PopClip,
    Quad(tex(1), @render.quad(at(20, 0), unit)),
    PopClip,
    PopClip, // unbalanced pops are ignored
    Quad(tex(1), @render.quad(at(30, 0), unit)),
  ]
  inspect(
    @render.batch(cmds).summary(),
    content=(
      #|verts=20 indices=30
      #|draw tex=#1 Normal Linear tris=2
      #|clip 0,0 100x100
      #|draw tex=#1 Normal Linear tris=2
      #|clip 50,50 50x50
      #|draw tex=#1 Normal Linear tris=2
      #|clip 0,0 100x100
      #|draw tex=#1 Normal Linear tris=2
      #|clip off
      #|draw tex=#1 Normal Linear tris=2
    ),
  )
}

///|
test "triangles keep their own indices, rebased" {
  let v = (x : Double, y : Double) => {
    ({ x, y, u: 0, v: 0, color: 0xFFFFFFFF, } : @render.Vertex)
  }
  let cmds : Array[@render.DrawCmd] = [
    Quad(@render.Material(), @render.quad(at(0, 0), unit)),
    Triangles(@render.Material(), [v(0, 0), v(1, 0), v(0, 1)], [0, 1, 2]),
  ]
  let plan = @render.batch(cmds)
  debug_inspect(
    (plan.indices, plan.ops),
    content=(
      #|(
      #|  [0, 1, 2, 0, 2, 3, 4, 5, 6],
      #|  [
      #|    Draw(
      #|      material={ texture: None, blend: Normal, filter: Linear },
      #|      first=0,
      #|      count=9,
      #|    ),
      #|  ],
      #|)
    ),
  )
}

///|
test "quad corners and uvs" {
  let q = @render.quad(
    at(5, 5),
    @math.Rect(0, 0, 2, 1),
    uv=@math.Rect(0.5, 0, 0.5, 0.25),
  )
  debug_inspect(
    q.map(v => (v.x, v.y, v.u, v.v)),
    content=(
      #|<FixedArray:
      #|  [(5, 5, 0.5, 0.25), (7, 5, 1, 0.25), (7, 6, 1, 0), (5, 6, 0.5, 0)]>
    ),
  )
}

///|
test "camera" {
  let cam = @render.Camera2D(@math.Size(480, 320))
  let view = cam.view()
  debug_inspect(
    (view.apply(@math.Vec2(0, 0)), view.apply(@math.Vec2(480, 320))),
    content=(
      #|({ x: -1, y: -1 }, { x: 1, y: 1 })
    ),
  )
  debug_inspect(
    cam.screen_to_world(@math.Vec2(0, 0)),
    content=(
      #|{ x: 0, y: 320 }
    ),
  ) // top-left of the screen
  let zoomed = @render.Camera2D(
    @math.Size(480, 320),
    center=@math.Vec2(0, 0),
    zoom=2.0,
  )
  debug_inspect(
    zoomed.visible_rect(),
    content=(
      #|{ origin: { x: -120, y: -80 }, size: { width: 240, height: 160 } }
    ),
  )
}

///|
test "ascii golden frame: painter's order and clipping" {
  let cam = @render.Camera2D(@math.Size(320, 160))
  let cmds : Array[@render.DrawCmd] = [
    Quad(
      @render.Material(),
      @render.quad(@math.identity, @math.Rect(0, 0, 320, 40)),
    ), // ground
    Quad(tex(0), @render.quad(at(40, 40), @math.Rect(0, 0, 60, 60))),
    Quad(tex(1), @render.quad(at(70, 60), @math.Rect(0, 0, 60, 60))), // overlaps A
    PushClip(@math.Rect(200, 40, 60, 60)),
    Quad(tex(2), @render.quad(at(180, 60), @math.Rect(0, 0, 120, 120))), // clipped
    PopClip,
  ]
  let plan = @render.batch(cmds, view=cam.view())
  inspect(
    plan.to_ascii(cols=32, rows=16),
    content=(
      #|................................
      #|................................
      #|................................
      #|................................
      #|.......BBBBBB...................
      #|.......BBBBBB...................
      #|....AAABBBBBB.......CCCCCC......
      #|....AAABBBBBB.......CCCCCC......
      #|....AAABBBBBB.......CCCCCC......
      #|....AAABBBBBB.......CCCCCC......
      #|....AAAAAA......................
      #|....AAAAAA......................
      #|################################
      #|################################
      #|################################
      #|################################
    ),
  )
}

///|
test "ascii: rotated quads and invisible vertices" {
  let cam = @render.Camera2D(@math.Size(160, 160), center=@math.Vec2(0, 0))
  let diamond = @math.Affine::rotation(0.7853981633974483) *
    @math.Affine::translation(@math.Vec2(-40, -40))
  let plan = @render.batch(
    [
      Quad(@render.Material(), @render.quad(diamond, @math.Rect(0, 0, 80, 80))),
      Quad(
        tex(0),
        @render.quad(@math.identity, @math.Rect(0, 0, 80, 80), color=0x00FFFFFF),
      ),
    ],
    view=cam.view(),
  )
  inspect(
    plan.to_ascii(cols=16, rows=8),
    content=(
      #|................
      #|.......##.......
      #|.....######.....
      #|...##########...
      #|...##########...
      #|.....######.....
      #|.......##.......
      #|................
    ),
  )
}
