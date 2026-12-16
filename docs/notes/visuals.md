# Visuals Workstream Notes (`ws/visuals`)

Design choices and implementation notes for `NineSlice`, stencil masks,
sprite-frame animation (`Animate`), `Parallax`, `ui/`, and `examples/widgets`.

## 1. Nine-slice (`scene/`)

- Added `Insets` (`left`, `right`, `top`, `bottom`, plus `Insets::uniform` and
  `Insets::symmetric`) and a first-class `Visual::NineSlice(Image, Insets)`
  variant (no separate wrapper struct named `NineSlice`, avoiding the
  constructor-name ambiguity noted in `DESIGN.md` §1 for `Sprite`/`Image`).
- `Image::uv_at(nx, ny)` and `Image::nine_slice_quads(insets, world, size, color)`
  in `scene/nine_slice.mbt` share the exact UV corner computation of
  `Image::quad`, so atlas sub-frames, 90°-rotated TexturePacker frames, and
  `flip_x`/`flip_y` all work identically on sprites, 9-slices, and progress bars.
- Opposite insets swap when `flip_x`/`flip_y` is set; source insets clamp
  proportionally if `left + right > source_size.width` (same for vertical);
  destination corner widths shrink proportionally when the node is smaller than
  the sum of insets; trimmed atlas margins (`source_size` / `offset`) are
  preserved by intersecting each source slice with the packed frame. Degenerate
  cells are omitted (so zero insets emit 1 quad; horizontal 3-slices emit 3
  quads; full 9-slices emit 9 quads batched into 1 `Draw` op).

## 2. Stencil masks (`render/`, `scene/`, `web/`, `native/`)

- **Protocol**:
  - `DrawCmd`: `BeginMask(alpha_threshold~ : Double, inverted~ : Bool)`,
    `UseMask`, `EndMask`.
  - `GpuOp`: `SetStencil(StencilState)` where
    `StencilState = Off | Write(level~, alpha_threshold~) | Erase(level~, alpha_threshold~) | Test(level~)`
    (named `level` rather than `ref`, which is a reserved keyword in MoonBit).
- **Nesting via stencil ref counter**:
  - The stencil buffer clears to `0` each frame.
  - Entering a normal mask at depth `d` draws stencil geometry with color writes
    off and `EQUAL(d) -> INCR_CLAMP` (idempotent on overlapping stencil
    triangles and automatically intersecting with enclosing masks), tests masked
    content with `EQUAL(d + 1)`, and on `EndMask` replays the exact recorded
    stencil draw ranges (zero vertex/index duplication) with
    `EQUAL(d + 1) -> DECR_CLAMP`.
  - Entering an `inverted` mask at depth `d` emits a world-space fullscreen quad
    (NDC `[-1, 1]^2` inverted through `view`) with `Write(level=d, alpha_threshold=0)`,
    punches out the stencil shape with `Erase(level=d + 1, alpha_threshold~)`,
    draws content with `Test(level=d + 1)` (so arbitrary nested masks inside
    inverted masks work identically), and restores with the fullscreen quad on
    `EndMask`.
- **Alpha threshold semantics**:
  - Fragment shaders discard when `alpha_threshold > 0.0 && c.a < alpha_threshold`.
    `0.0` disables alpha testing (all stencil geometry writes stencil); values
    in `(0, 1]` keep pixels with `alpha >= alpha_threshold`. This avoids
    cocos2d-x's inverted discontinuity where `1.0` meant disabled.
  - `RenderPlan::to_ascii` maintains a per-cell `stencil` buffer and checks
    barycentrically interpolated vertex alpha against `alpha_threshold`, enabling
    full headless golden tests of normal, nested, inverted, and alpha-threshold
    masks.
- **Scene integration**:
  - `Mask(stencil, alpha_threshold~, inverted~)` on `NodeRef::set_mask(Mask?)`
    reparents the stencil node under the masked node (rejecting dead/cyclic
    handles), skips the stencil during normal child rendering, excludes stencil
    nodes from `draw_order()` and `nodes_at(p)`, and walks the stencil with
    `parent_alpha = 1.0` so fading a masked parent does not erode its stencil's
    alpha threshold.
  - Mask nesting is capped consistently across all backends at
    `@render.max_mask_depth = 32` in `render::batch`; deeper masks drop their
    stencil geometry and draw content under the enclosing mask.
  - `Scene::nodes_at` tracks active ancestor stencil masks (normal, inverted,
    nested up to `@render.max_mask_depth = 32`, and combined clip+mask) so
    masked-out content does not intercept pointer events. Stencil hit-testing
    evaluates stencil geometry (`Solid`/`Sprite`/`NineSlice` bounds or exact
    `Custom` triangles) plus node opacity/color alpha against
    `alpha_threshold`; GPU texture texels are not duplicated in CPU RAM (per
    `DESIGN.md` §0).
  - `Scene::detach` clears mask ownership if a stencil is reparented away, and
    `NodeRef::set_mask(None)` (or replacing the stencil) hides the displaced
    stencil node so it does not leak as visible content. Zero-alpha stencil
    geometry is preserved when `alpha_threshold == 0.0`.
- **Backends**:
  - **WebGL2 (`web/ffi.mbt`, `web/gpu.mbt`)**: requests `stencil: true` at
    context creation, clears `COLOR_BUFFER_BIT | STENCIL_BUFFER_BIT` each frame
    after resetting `colorMask` and `stencilMask`, adds `u_alpha_threshold` to
    the fragment shader, and resets all stencil/colorMask/uniform caches in
    `g.init()` on startup and `webglcontextrestored`.
  - **sokol/Metal (`native/stub.m`, `native/ffi.mbt`, `native/gpu.mbt`)**:
    requests `SAPP_PIXELFORMAT_DEPTH_STENCIL` on the swapchain, clears stencil to
    `0` in the pass action, adds a 16-byte fragment uniform block (`float` +
    three `float` pads, avoiding MSL `float3` 16-byte alignment inflation) for
    `alpha_threshold`, sets `SG_PIXELFORMAT_DEPTH_STENCIL` on all pipelines,
    pre-warms depth-1 stencil pipelines, and lazily caches deeper stencil
    pipelines per `(mode, blend, level)` up to `MAX_STENCIL_DEPTH = 32`
    (`pipeline_pool_size = 256`), since sokol bakes stencil ref into
    `sg_pipeline`.

## 3. Sprite-frame animation (`action/`, `scene/`)

- Added `Action::Animate(Array[Int32], dur~ : Double)` plus helper
  `@action.animate(count, dur~, start~)` and default method
  `Target::set_frame(Self, Int32) -> Unit = _`.
- Using an explicit frame-index array makes `Action::reversed()` exact for any
  sequence (`Animate(frames.rev(), dur~)`), supports sub-ranges and ping-pong
  cycles, and makes `Animate` fully seekable (clamping safely on overshooting
  easings such as `Back`/`Elastic`).
- `NodeRef::set_frames(Array[Image])`, `NodeRef::frames()`, and
  `NodeRef::set_frame(Int32)` store the frame list on `Node` and swap
  `Visual::Sprite(frames[index])` while preserving node transform/size.

## 4. Parallax (`scene/`)

- `ParallaxOffset(ratio~, offset~)` on `Node` (exposed via `NodeRef::set_parallax`
  and the `Parallax` container wrapper) adjusts a child's effective local
  position during both `Scene::walk`, `Scene::world_transform`, and
  `Scene::update` so `P * ratio + offset + child.pos` matches across rendering,
  `to_world`/`to_local`, hit-testing, animated visuals, and `MoveBy` actions
  without a separate sync pass.

## 5. UI widgets (`ui/`)

- `ui::Button`: wraps a scene node (`Sprite`, `NineSlice`, or `Solid`) with
  optional `pressed`/`disabled` visuals, optional centered `@text.Label`,
  `press_scale`, `enabled`/`disabled` state (preserving externally modified
  scale when disabling an unpressed button), `cancel()`, clip/mask-aware
  drag/release containment via `Scene::nodes_at` at unpressed scale, and
  pointer-claiming input via `Input::on_node` + `Consume`. `ButtonState` holds
  no back-reference to `Input`, keeping native reference counting cycle-free.
- `ui::ProgressBar`: `Custom(&Draw)` widget supporting `LeftToRight`,
  `RightToLeft`, `BottomToTop`, `TopToBottom`, `RadialCW`, and `RadialCCW`
  modes, optional `track` visual, `padding`, UV-cropped `Sprite` fill (honoring
  trimmed atlas `source_size`/`offset` in both linear and radial modes),
  `NineSlice` fill, and box-perimeter triangle-fan radial wedges. Note: in
  radial modes (`RadialCW`/`RadialCCW`), a `NineSlice` fill uses its underlying
  image stretched to the inner box rather than 9-slicing corners.

## 6. Demo (`examples/widgets/`)

- Demonstrates all features together using procedural textures and system fonts,
  building for both `js` and `native` (macOS framework link flags included in
  `examples/widgets/moon.pkg`).
- Note: `examples/index.html` and `examples/make_macos_app.mbtx` were left
  untouched to avoid cross-workstream merge conflicts; add `"widgets"` there
  during integration.
