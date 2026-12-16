///|
test "stencil mask: diamond cuts out a full quad, then restores stencil" {
  let cam = @render.Camera2D(@math.Size(160, 160), center=@math.Vec2(0, 0))
  let diamond = @math.Affine::rotation(0.7853981633974483) *
    @math.Affine::translation(@math.Vec2(-40, -40))
  let plan = @render.batch(
    [
      BeginMask(alpha_threshold=0.0, inverted=false),
      Quad(@render.Material(), @render.quad(diamond, @math.Rect(0, 0, 80, 80))),
      UseMask,
      Quad(tex(0), @render.quad(@math.identity, @math.Rect(-80, -80, 160, 160))),
      EndMask,
      // Draw a strip along the bottom after EndMask to prove stencil is off.
      Quad(tex(1), @render.quad(@math.identity, @math.Rect(-80, -80, 160, 20))),
    ],
    view=cam.view(),
  )
  inspect(
    plan.summary(),
    content=(
      #|verts=12 indices=18
      #|stencil write ref=0
      #|draw solid Normal Linear tris=2
      #|stencil test ref=1
      #|draw tex=#0 Normal Linear tris=2
      #|stencil erase ref=1
      #|draw solid Normal Linear tris=2
      #|stencil off
      #|draw tex=#1 Normal Linear tris=2
    ),
  )
  inspect(
    plan.to_ascii(cols=16, rows=8),
    content=(
      #|................
      #|.......AA.......
      #|.....AAAAAA.....
      #|...AAAAAAAAAA...
      #|...AAAAAAAAAA...
      #|.....AAAAAA.....
      #|.......AA.......
      #|BBBBBBBBBBBBBBBB
    ),
  )
}

///|
test "nested stencil masks intersect via stencil ref and clean up for siblings" {
  let cam = @render.Camera2D(@math.Size(160, 160), center=@math.Vec2(0, 0))
  let diamond = @math.Affine::rotation(0.7853981633974483) *
    @math.Affine::translation(@math.Vec2(-50, -50))
  let plan = @render.batch(
    [
      // Outer mask: diamond
      BeginMask(alpha_threshold=0.0, inverted=false),
      Quad(
        @render.Material(),
        @render.quad(diamond, @math.Rect(0, 0, 100, 100)),
      ),
      UseMask,
      // Outer masked fill: 'A' inside diamond
      Quad(tex(0), @render.quad(@math.identity, @math.Rect(-80, -80, 160, 160))),
      // Inner mask: center horizontal band
      BeginMask(alpha_threshold=0.0, inverted=false),
      Quad(
        @render.Material(),
        @render.quad(@math.identity, @math.Rect(-80, -20, 160, 40)),
      ),
      UseMask,
      // Inner masked fill: 'B' only in diamond ∩ band
      Quad(tex(1), @render.quad(@math.identity, @math.Rect(-80, -80, 160, 160))),
      EndMask,
      EndMask,
      // Sibling mask on the top-left corner: must not be polluted by earlier masks
      BeginMask(alpha_threshold=0.0, inverted=false),
      Quad(
        @render.Material(),
        @render.quad(@math.identity, @math.Rect(-80, 40, 40, 40)),
      ),
      UseMask,
      Quad(tex(2), @render.quad(@math.identity, @math.Rect(-80, -80, 160, 160))),
      EndMask,
    ],
    view=cam.view(),
  )
  inspect(
    plan.summary(),
    content=(
      #|verts=24 indices=36
      #|stencil write ref=0
      #|draw solid Normal Linear tris=2
      #|stencil test ref=1
      #|draw tex=#0 Normal Linear tris=2
      #|stencil write ref=1
      #|draw solid Normal Linear tris=2
      #|stencil test ref=2
      #|draw tex=#1 Normal Linear tris=2
      #|stencil erase ref=2
      #|draw solid Normal Linear tris=2
      #|stencil erase ref=1
      #|draw solid Normal Linear tris=2
      #|stencil write ref=0
      #|draw solid Normal Linear tris=2
      #|stencil test ref=1
      #|draw tex=#2 Normal Linear tris=2
      #|stencil erase ref=1
      #|draw solid Normal Linear tris=2
    ),
  )
  inspect(
    plan.to_ascii(cols=16, rows=8),
    content=(
      #|CCCC............
      #|CCCC..AAAA......
      #|....AAAAAAAA....
      #|..BBBBBBBBBBBB..
      #|..BBBBBBBBBBBB..
      #|....AAAAAAAA....
      #|......AAAA......
      #|................
    ),
  )
}

///|
test "inverted stencil mask punches a hole and supports nested masks" {
  let cam = @render.Camera2D(@math.Size(160, 160), center=@math.Vec2(0, 0))
  let plan = @render.batch(
    [
      BeginMask(alpha_threshold=0.0, inverted=true),
      Quad(
        @render.Material(),
        @render.quad(@math.identity, @math.Rect(-40, -40, 80, 80)),
      ),
      UseMask,
      Quad(tex(0), @render.quad(@math.identity, @math.Rect(-80, -80, 160, 160))),
      // Nested normal mask inside inverted mask: top half minus the center hole
      BeginMask(alpha_threshold=0.0, inverted=false),
      Quad(
        @render.Material(),
        @render.quad(@math.identity, @math.Rect(-80, 0, 160, 80)),
      ),
      UseMask,
      Quad(tex(1), @render.quad(@math.identity, @math.Rect(-80, -80, 160, 160))),
      EndMask,
      EndMask,
    ],
    view=cam.view(),
  )
  inspect(
    plan.to_ascii(cols=16, rows=8),
    content=(
      #|BBBBBBBBBBBBBBBB
      #|BBBBBBBBBBBBBBBB
      #|BBBB........BBBB
      #|BBBB........BBBB
      #|AAAA........AAAA
      #|AAAA........AAAA
      #|AAAAAAAAAAAAAAAA
      #|AAAAAAAAAAAAAAAA
    ),
  )
}

///|
test "stencil alpha_threshold filters low-alpha stencil geometry" {
  let cam = @render.Camera2D(@math.Size(160, 80))
  // Left half stencil has alpha 0.25 (0x40), right half has alpha 1.0 (0xFF).
  let low_alpha = 0x40404040U
  let full_alpha = 0xFFFFFFFFU
  let plan = @render.batch(
    [
      BeginMask(alpha_threshold=0.5, inverted=false),
      Quad(
        @render.Material(),
        @render.quad(@math.identity, @math.Rect(0, 0, 80, 80), color=low_alpha),
      ),
      Quad(
        @render.Material(),
        @render.quad(
          @math.identity,
          @math.Rect(80, 0, 80, 80),
          color=full_alpha,
        ),
      ),
      UseMask,
      Quad(tex(0), @render.quad(@math.identity, @math.Rect(0, 0, 160, 80))),
      EndMask,
    ],
    view=cam.view(),
  )
  inspect(
    plan.to_ascii(cols=16, rows=4),
    content=(
      #|........AAAAAAAA
      #|........AAAAAAAA
      #|........AAAAAAAA
      #|........AAAAAAAA
    ),
  )
}
