///|
test "resolution policies on wider viewport" {
  let design = @math.Size(480, 320)
  let wide = @math.Size(960, 480) // sx=2.0, sy=1.5
  debug_inspect(
    @math.ResolutionPolicy::ShowAll.fit(design, wide),
    content=(
      #|{
      #|  scale: { x: 1.5, y: 1.5 },
      #|  visible: { width: 640, height: 320 },
      #|  clip: Some({ width: 480, height: 320 }),
      #|  viewport_rect: { origin: { x: 120, y: 0 }, size: { width: 720, height: 480 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::NoBorder.fit(design, wide),
    content=(
      #|{
      #|  scale: { x: 2, y: 2 },
      #|  visible: { width: 480, height: 240 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 960, height: 480 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::FixedWidth.fit(design, wide),
    content=(
      #|{
      #|  scale: { x: 2, y: 2 },
      #|  visible: { width: 480, height: 240 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 960, height: 480 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::FixedHeight.fit(design, wide),
    content=(
      #|{
      #|  scale: { x: 1.5, y: 1.5 },
      #|  visible: { width: 640, height: 320 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 960, height: 480 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::ExactFit.fit(design, wide),
    content=(
      #|{
      #|  scale: { x: 2, y: 1.5 },
      #|  visible: { width: 480, height: 320 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 960, height: 480 } },
      #|}
    ),
  )
}

///|
test "resolution policies on taller viewport" {
  let design = @math.Size(480, 320)
  let tall = @math.Size(480, 640) // sx=1.0, sy=2.0
  debug_inspect(
    @math.ResolutionPolicy::ShowAll.fit(design, tall),
    content=(
      #|{
      #|  scale: { x: 1, y: 1 },
      #|  visible: { width: 480, height: 640 },
      #|  clip: Some({ width: 480, height: 320 }),
      #|  viewport_rect: { origin: { x: 0, y: 160 }, size: { width: 480, height: 320 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::NoBorder.fit(design, tall),
    content=(
      #|{
      #|  scale: { x: 2, y: 2 },
      #|  visible: { width: 240, height: 320 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 480, height: 640 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::FixedWidth.fit(design, tall),
    content=(
      #|{
      #|  scale: { x: 1, y: 1 },
      #|  visible: { width: 480, height: 640 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 480, height: 640 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::FixedHeight.fit(design, tall),
    content=(
      #|{
      #|  scale: { x: 2, y: 2 },
      #|  visible: { width: 240, height: 320 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 480, height: 640 } },
      #|}
    ),
  )
  debug_inspect(
    @math.ResolutionPolicy::ExactFit.fit(design, tall),
    content=(
      #|{
      #|  scale: { x: 1, y: 2 },
      #|  visible: { width: 480, height: 320 },
      #|  clip: None,
      #|  viewport_rect: { origin: { x: 0, y: 0 }, size: { width: 480, height: 640 } },
      #|}
    ),
  )
}
