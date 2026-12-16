# cocos2d.mbt — an idiomatic MoonBit 2D engine

Status: design draft (2026-12-08). Reference sources: `.repos/cocos2d-x` (C++, v4) and
`.repos/cocos-engine` (Cocos Creator, TS). This is **not** a line-by-line port: we keep
cocos2d's *vocabulary* (Director, Scene, Node, Sprite, Action) and rebuild the *mechanics*
around what MoonBit is good at.

- ✅ = compiled and snapshot-tested against moonc v1.0.0-rc2 in [docs/prototype](docs/prototype).
- 🅖 = idea contributed by Gemini 4 Neon High (via `agy`); its full write-up, with links
  into the reference sources, is in [docs/design-gemini.md](docs/design-gemini.md).
  Its code uses some outdated MoonBit syntax (postfix `derive(...)`, `moon.pkg.json`,
  `fn[T]` placement) — the sketches below are corrected.

## 0. Principles

1. **Data over objects.** Scene state, actions, input and draw commands are plain
   structs/enums. Everything can be `debug_inspect`-ed.
2. **Closed core, open edges.** Engine-owned variants are enums (exhaustive `match`);
   user extension goes through typed stores and a few small traits.
3. **No pointers between entities.** Every cross-reference is a generational handle
   (`NodeId`, `Handle[T]`, `ListenerId`) into an arena — cycle-free on the native
   backend's reference counting, and never dangling.
4. **The GPU is the last step.** The engine produces a pure `RenderPlan`; a backend consumes
   it in **one FFI crossing per frame** 🅖. The whole engine runs and is tested headless.
5. **Deterministic by default.** Fixed timestep, seeded RNG, input as an event log.
   Replay, rollback and repro-as-a-test fall out of 1–4.
6. **No subclassing, no reflection, no editor.** Scenes are built in MoonBit code.

## 1. Scene graph: arena + generational handles ✅

cocos2d-x: `Node*` + `retain/release`, `_children` retained, raw `_parent`
(`cocos/2d/CCNode.h`). Creator: GC'd `Node` objects with `_destruct()` nulling fields to
break cycles (`cocos/core/data/object.ts`).

```moonbit
pub struct NodeId { priv index : Int; priv gen : Int }   // Eq + Hash, cheap to copy

let root  = scene.spawn()
let child = scene.spawn(parent=root)
scene.destroy(root)       // deferred to end of tick; bumps generations
scene.is_alive(child)     // false — stale ids are detected, never dangle  ✅
```

Slot layout (engine-owned):

- hierarchy as handles: `parent`, `first_child`, `next_sibling`, … (intrusive list 🅖)
- `local_z`, `arrival_order : Int64` (cocos2d-x's `uint32` counter can overflow 🅖)
- `Transform2D` (pos, scale, rotation, skew, anchor, size) + cached world `Mat3` and opacity.
  Pure 2D affine — both reference engines carry a full `Mat4`/quaternion per node 🅖
- `visual : Visual` — what it draws (closed enum)
- dirty bits

Per frame, `sync_transforms()` rebuilds a cached flat `draw_order : Array[NodeId]` and
`draw_rank` only when the tree changed, then recomputes world matrices in one linear pass 🅖.
`draw_rank` is reused for input priority (§4), so no second tree walk.

```moonbit
pub(all) enum Visual {
  Empty
  Sprite(SpriteVisual)
  NineSlice(NineSliceVisual)
  Label(LabelVisual)
  Particles(ParticleSystem)
  TileLayer(TileLayer)
  Mask(MaskVisual)
  Custom(&CustomDraw)          // escape hatch: Spine, procedural meshes…
}
```

### Custom nodes without subclassing — three tiers

1. **Typed stores (primary)** 🅖. A generational sparse set keyed by `NodeId`, owned by the
   game, fully typed, cache-friendly, serializable:
   ```moonbit
   struct Enemy { mut hp : Int; speed : Double; mut ai : EnemyAi }
   struct Battle { enemies : Store[Enemy]; bullets : Store[Bullet] }

   for id, e in battle.enemies { ... }      // a "system" is just a loop
   ```
   Small games can use one `Store[Kind]` with `enum Kind { Player(..); Enemy(..); Pickup(..) }`
   and get **exhaustive matching over every custom node type**.
2. **`&Behavior` trait objects** ✅ for reusable widgets and quick prototypes:
   ```moonbit
   pub(open) trait Behavior {
     on_enter(Self, Scene, NodeId) -> Unit = _
     on_update(Self, Scene, NodeId, Double) -> Unit = _
     on_exit(Self, Scene, NodeId) -> Unit = _
   }
   ```
3. **Async scripts** (§3) for choreography.

### Ergonomics: `NodeMut` cursor 🅖

MoonBit's `..` cascade only chains methods returning `Unit` (the compiler warns otherwise ✅),
so `spawn` returns a tiny cursor whose setters return `Unit`:

```moonbit
let hero = scene.spawn(parent=layer, visual=Sprite(hero_sprite))
  ..set_pos(120, 240)
  ..set_anchor(0.5, 0)
  ..set_z(10)
```

### As built (milestone 2, `arena/` + `scene/`)

- `arena`: `Handle[T]` (phantom-typed, prints as `#3` / `#3.1` with generation), `Arena[T]`
  slot map, `Store[K, V]` sparse set (stale handles never leak into reused slots).
- `NodeId = Handle[Node]`; `Scene` owns an `Arena[Node]`; children arrays kept sorted by
  `(z, arrival)` lazily; `set_z` bumps arrival like `reorderChild`.
- `scene.node(id)` gives a `NodeRef` (setters return `Unit`; no-ops on dead ids, getters
  return defaults). A cascade used as a statement needs `|> ignore` because the receiver is
  returned: `scene.node(id)..set_pos(p)..set_z(2) |> ignore`.
- `NodeRef` implements `@action.Target`; `Actions[E]` runs any number of actions per node
  (`ActionId`), skips nodes destroyed earlier in the same step, and returns
  `Array[(NodeId, E)]`.
- Destroy is immediate (generational ids make it safe), recursive, and order-preserving.
- Defaults per cocos2d-x: sprites get their frame's size and a centered anchor; other nodes
  anchor `(0, 0)`. **Opacity cascades, tint doesn't** (cocos2d-x cascades neither by
  default; Creator cascades opacity) 🅖.
- `Visual = Empty | Sprite(Image) | Solid | Custom(&Draw)`. (`Image` rather than a `Sprite`
  struct: a struct and a variant with the same name make `Sprite(...)` ambiguous.)
  `Custom` draws through a `DrawContext` with no scene access, so drawing can't mutate the tree.
- Rendering and hit-testing share one traversal (`walk`): children with `z < 0`, node,
  children `z >= 0`; hidden subtrees and fully clipped subtrees skipped. `nodes_at(p)` is
  its exact reverse 🅖. A clipping node clips its whole subtree (world AABB of all four
  corners, so rotation/negative scale work 🅖); nested clips intersect (cocos2d-x
  overwrites the scissor instead).

## 2. Actions are data ✅ (refined 🅖)

cocos2d-x has ~80 `Action` subclasses that mix the recipe (`_duration`, `_delta`) with
playback state (`_elapsed`, `_startPosition`, `_target`), hence `clone()`, the fragile
`currentActionSalvaged` logic in `CCActionManager.cpp`, and real bugs — e.g.
`EaseQuadraticActionIn::reverse()` returns another *In* (`CCActionEase.cpp:174-188`; same for
Cubic/Quartic/Quintic/Circle — verified). Creator's `tween` is a closure builder over dynamic
JS properties (`cocos/tween/tween.ts`).

MoonBit: an **immutable recipe** `Action[E]`, generic over the event it emits, plus a separate
**cursor** holding playback state.

```moonbit
pub(all) enum Action[E] {
  // instant
  Place(Vec2); Show; Hide; RemoveSelf; Emit(E)
  // interval
  Wait(Double)
  MoveBy(Vec2, dur~ : Double);  MoveTo(Vec2, dur~ : Double)
  RotateBy(Double, dur~ : Double)
  ScaleTo(Vec2, dur~ : Double)
  FadeTo(Double, dur~ : Double); TintTo(Color, dur~ : Double)
  // combinators
  Seq(Array[Action[E]]); Par(Array[Action[E]])
  Repeat(Action[E], Int); Forever(Action[E])
  Eased(Ease, Action[E]); Speed(Double, Action[E]); Reverse(Action[E])
}

impl Add   for Action[E]   // a + b      sequence   ✅
impl BitOr for Action[E]   // a | b      parallel   ✅
// a.times(n), a.ease(QuadOut), a.reversed()

let hop    = MoveBy({x: 0, y: 40}, dur=0.2).ease(QuadOut) + MoveBy({x: 0, y: -40}, dur=0.2).ease(QuadIn)
let attack = hop.times(3) + (FadeTo(0, dur=0.2) | Emit(Hit))
```

- **One value, many runners**: start the same `attack` on 50 enemies, zero `clone()` 🅖.
- **Pure sampling** ✅: `offset_at(t)` for any `t` → seeking/scrubbing, structural
  `duration()` (`Finite(d) | Infinite` 🅖), `debug_inspect` prints the tree ✅.
- **`Ease` is an enum** with `invert()` — reversal bugs become exhaustiveness errors 🅖.
- **Relative actions stack**: the cursor remembers `last_eased` and applies
  `(eased_now - last_eased) * delta`, so concurrent `MoveBy`s add up and overshooting
  easings (`BackOut`, `Elastic`) work 🅖.
- **Events are returned, not called** 🅖: `actions.step(scene, dt) -> Array[(NodeId, E)]`.
  Destroying nodes in response can't corrupt the manager mid-iteration. `E` is the game's own
  enum (`Hit`, `Spawn(..)`), keeping timelines serializable; `Action[() -> Unit]` still works
  for quick prototypes.

### As built (milestone 1, `action/`)

Playback model — reviewed by Gemini, which found the holes in a seek-only design:

- **Structure advances monotonically.** Every cursor has `advance(dt) -> Running | Done(leftover)`;
  a finished child hands its unused time to the next. Instants fire exactly once and in
  order, one huge `dt` runs through any number of children or `Repeat` iterations (every
  `Emit` fires), and boundaries tolerate 1 ns of float drift (`Wait(0.1) + Wait(0.2)` is
  done at `0.3`). Tested: one big step ≡ 60 fps steps ≡ odd-sized steps, for all action kinds.
- **Tween-only sub-trees are also seekable**, so `Eased` can jump them to any time,
  including before 0 / after the end: `BackOut`/`Elastic` overshoot works on single tweens
  *and* on `Seq`/`Par` of tweens (overshoot goes to the last child, undershoot to the first,
  rewinds are exact).
- **Easing a sub-tree with instants or loops warps time monotonically** (the curve's
  backward swings are flattened), so events never re-fire.
- Position/rotation/scale tweens apply *deltas*, so concurrent ones stack — including
  `MoveTo`/`ScaleTo`, whose delta is captured when they start (matches cocos2d-x
  `MoveTo : MoveBy`). `ScaleBy` multiplies the start scale. `RotateTo` takes the shortest arc.
  Opacity/color are absolute and clamped to `0..1`.
- `Forever` of a zero-length body runs it once per step instead of hanging; `Speed(f <= 0)`
  never finishes.
- Unlike cocos2d-x there's no first-tick delay: the first `step(dt)` already advances by `dt`,
  and `step(0)` fires leading instants.
- `Show`/`Hide` became `SetVisible(Bool)` (`Show` is also a trait name). `reversed()`
  raises `NotReversible("FadeTo")` instead of asserting.

Ergonomics finding: unqualified constructors only resolve where the expected type is known,
so an expression that *starts* with one needs a qualifier or annotation:
`@action.MoveBy(v, dur=1.0).ease(Out(Quad)) + Emit(Hit)` works; later operands and
`.ease(...)` arguments resolve unqualified.

## 3. Scripts: async coroutines on the game clock ✅ (refined 🅖)

```moonbit
scene.script(boss, ctx => {
  while true {
    ctx.wait(1.0)                                         // game time, not wall clock
    ctx.play(boss, MoveTo(player_pos(), dur=0.6).ease(QuadInOut))   // resumes when done
    fire_spread(boss, count=5)
    if hp(boss) < 50 {
      ctx.play(boss, ScaleTo({x: 1.3, y: 1.3}, dur=0.25).ease(BackOut))
      fire_laser(boss)
    }
  }
})
```

- A Director-owned executor resumes scripts from `Director::step(dt)` ✅ — pausing and
  `time_scale` apply to scripts, actions and updates uniformly (Creator's
  `Scheduler.timeScale` doesn't reach `Component.update` 🅖).
- **Scripts are owned by a node** 🅖: when the node is destroyed, the script is cancelled —
  no zombie callbacks, unlike `Scheduler` targets that need `unscheduleAllCallbacks()`.
- Headless tests run 1 s of script in 60 synchronous `step(1/60)` calls ✅.
- Rule of thumb 🅖: `Action[E]` for declarative/serializable animation, async scripts for
  ephemeral choreography, `Store[T]` systems for saveable simulation state.

Risk: the prototype uses the `%async.suspend` / `%async.run` intrinsics that `core/async` is
built on. Before committing, test `moonbitlang/core/async/external_loop_integration`
(`trait ExternalEventLoop`) as the supported route, and make cancellation use core async's
cancellation rather than a custom error.

### Frame order (from `CCDirector.cpp` + Creator `director.ts`) 🅖

```
Director::tick(raw_dt) -> RenderPlan
  1. clamp dt spikes, apply pause/time_scale
  2. drain platform input → dispatch (§4)
  3. fixed-step loop: game systems, scripts
  4. variable-dt: actions (collect emitted events → game handler), particles
  5. flush deferred destroys → cancel their scripts/actions/listeners
  6. deferred scene switch / transition
  7. sync_transforms → extract DrawCmds (pure) → batch into RenderPlan (pure)
```

## 4. Input: enum in, decision out (refined 🅖)

cocos2d-x keys listeners by magic strings and mixes three swallowing mechanisms
(`onTouchBegan` returning `bool`, `_needSwallow`, `stopPropagation()`) in
`CCEventDispatcher.cpp`; Creator uses a mutable `preventSwallow` flag.

```moonbit
pub(all) enum InputEvent {
  TouchBegan(id~ : TouchId, pos~ : Vec2)
  TouchMoved(id~ : TouchId, pos~ : Vec2, prev~ : Vec2)
  TouchEnded(id~ : TouchId, pos~ : Vec2)
  TouchCancelled(id~ : TouchId)
  KeyDown(Key, repeat~ : Bool); KeyUp(Key)
  Wheel(delta~ : Vec2, pos~ : Vec2)
}

pub(all) enum Priority {                // fixedPriority == 0 is now unrepresentable
  System(Int)                           // before the scene graph
  SceneGraph(NodeId)                    // front-most first, via draw_rank
  Overlay(Int)                          // after the scene graph
}

pub(all) enum Outcome {                 // replaces bool returns + hidden flags
  Pass                                  // let lower listeners see it
  Swallow                               // consume it
  Claim                                 // (TouchBegan) own this TouchId until Ended, and swallow
  ClaimAndPass                          // own it, but others may also see Began
}
```

- **Claim table** `Map[TouchId, ListenerId]`: Move/End go straight to the owner even outside
  its bounds; if the owner is destroyed or hidden mid-touch it gets a synthetic `TouchCancelled`.
- Hit-testing via inverse world matrix + ancestor masks is pure and testable.
- Listener add/remove during dispatch is queued and applied FIFO afterwards (Creator's
  swap-remove reorders listeners).
- **Polling API** too (`input.down(Space)`, `input.pressed(Space)`) for gameplay code.
- Input is data, so `Array[(frame, InputEvent)]` + seed + fixed dt = full replay.

### As built (milestone 4, `input/` + `director/`)

**Game-clock scripts.** `ExternalEventLoop` turned out to be the wrong tool: it's native-only
and lets a GUI loop host core async's *wall-clock I/O* runtime on a thread. Game scripts need
to suspend on frames. `director/coroutine.mbt` therefore wraps the same four intrinsics
`core/async` is built on (`%async.suspend`, `%async.run`, `%async.capture_cancellation`,
`%async.raise_cancellation_signal`; core's own `lexbuf` tests use them directly too) — the
only file that touches them. Verified on wasm, wasm-gc, js and native.

- `d.script(owner?, async fn)` runs until its first wait; `wait(secs)`, `next_frame()`,
  `wait_until(cond)`, `play(node, action)` suspend it. Scripts only resume inside `tick`, so
  pause and `time_scale` apply; every wait lasts at least one frame (`wait(0)` = next frame,
  can't spin).
- Cancellation (`d.cancel(id)`, or the owner node destroyed) resumes the script with the
  compiler's cancellation signal: `defer` runs, `catch` can't swallow it — same semantics as
  core async. Other errors are collected (`take_errors`), the game keeps running.
- `tick(dt)` order: dispatch queued input (screen → world via the camera; also while paused)
  → advance clock (`min(dt, max_dt) * time_scale`) → resume scripts → step actions → resume
  scripts again (so `play` continues the frame its action ends) → clear `pressed`/`released`.
- `delta()` gives the frame's game-time step for per-frame scripts.

**Input.** `Priority = Early(Int) | Node(NodeId) | Late(Int)`; `Outcome = Pass | Consume`
(simpler than the four-way plan: `Consume` on `PointerDown` *claims* the pointer — its moves
and up/cancel go to that listener wherever it goes). Node listeners are ordered front to back
by the shared traversal; pointer events only reach nodes under the pointer; keys reach every
node listener. Listeners of destroyed nodes are dropped; removal during dispatch is safe.
Polling: `is_down`, `pressed`, `released`, `axis(Left, Right)`, `pointer(id)`; `reset()` on
window blur.

**Web.** `gpu.listen(on_event, on_blur?)` forwards pointer/wheel/keyboard events (arrow keys
and space don't scroll the page; typing in inputs is ignored); `@web.run_game(gpu, director,
design~)` runs everything with a letterboxed camera.

**Hardened after Gemini's review 🅖** (each with a test or a browser check):
- Hover is its own event (`PointerHover`); `PointerMove`/`Up`/`Cancel` go *only* to the
  pointer's claimer, as in cocos2d-x/Creator — before, hovering over the moon dragged it.
- Claims can't go stale: listeners are re-checked before every call (an earlier handler may
  have destroyed their node); a hidden claimer gets `PointerCancel`; a new press on a claimed
  pointer cancels the old gesture; window blur (`Director::focus_lost`) drops pre-blur input,
  cancels every drag and releases held keys.
- While paused only `while_paused` listeners hear input (pause menus, the un-pause key).
- Scripts: the post-action pass wakes only `play` waits (nothing resumes twice a frame); a
  script cancelled while running unwinds at its next wait immediately; cancelling during
  `play` stops the action; owners that are already dead never start a script;
  cancellations unwind even while paused; `is_running` is false right after `cancel`;
  NaN/negative `dt`, `max_dt`, `time_scale` and `wait` arguments are tamed; `tick` refuses
  re-entry; the clock advances before input so handlers see this frame's time.
- Web: physical keys (`KeyboardEvent.code`) so Shift+1 can't leave `!` stuck down; key-ups
  always delivered; primary mouse button only, no canvas context menu; `run_game` logs
  script errors.
- `Director::run(node, action)` shorthand.
- Considered, not done: passing an explicit `ScriptCtx` into scripts instead of tracking the
  running script ambiently (safer composition across Directors; worth doing if scripts ever
  interleave with core async I/O).

**Demos** (`examples/index.html` links them): *Star Catcher* (a complete little game: phases
as an enum, a script per falling star, keyboard + pointer steering, screen shake, game over
and restart), *Fireworks* (each rocket is one straight-line async script: fly, trail sparks
every frame, burst; bursts stack outward + gravity moves), *Playground* (tap balls, drag the
moon, P / 1 2 3 for pause and speed). Shared helpers in `examples/common`: procedural
textures, HSV colors, and a 3×5 pixel font (`PixelText`, a `Custom` visual) until real fonts
land. Lesson from the playground: concurrent `MoveTo`s stack (cocos2d-x semantics), so a
double-tap must not start two leaps.

## 5. Rendering: pure plan, one crossing ✅ (refined 🅖)

```
Scene ──extract (pure)──▶ Array[DrawCmd] ──batch (pure)──▶ RenderPlan ──▶ &Gpu.submit(plan)
```

```moonbit
pub(all) struct MaterialKey {           // structural Eq — no hash-collision mis-batching
  texture : Handle[Texture]             // (cocos2d-x hashes a padded struct with XXH32,
  shader : Handle[Shader]               //  Creator hashes concatenated strings)
  blend : Blend
  filter : Filter
}

pub(all) enum DrawCmd {
  Quad(sort~ : SortKey, material~ : MaterialKey, verts~ : FixedArray[Vertex2D])
  Mesh(sort~ : SortKey, material~ : MaterialKey, verts~ : Array[Vertex2D], indices~ : Array[UInt16])
  PushScissor(sort~ : SortKey, Rect); PopScissor(sort~ : SortKey)
  PushMask(sort~ : SortKey, ..); PopMask(sort~ : SortKey)
}

pub(all) struct RenderPlan {
  clear : Color
  view_proj : Mat3
  vertices : FixedArray[Float]          // packed; uploaded once per frame
  indices : FixedArray[UInt16]
  ops : Array[GpuOp]                    // DrawIndexed / SetScissor / SetStencil
}
```

- Batching breaks on material change, scissor/mask, or buffer limits; skips sorting when all
  `global_z == 0` (already in draw order) 🅖.
- **Golden tests without a GPU** ✅:
  ```
  verts=12 indices=18 ops=2
    DRAW tex=1 blend=Premul idx=[0..+12]
    DRAW tex=1 blend=Additive idx=[12..+6]
  ```
- Per-frame dynamic vertex buffer (like cocos2d-x) — simple, pure, handles 10k+ sprites.
  A `StaticMesh(Handle[GpuMesh])` op can be added later for huge static tilemaps/UI.

### As built (milestone 2, `render/`)

- `DrawCmd = Quad | Triangles | PushClip | PopClip`; `batch` merges consecutive
  same-material draws, emits `SetClip` lazily (only before a draw), drops fully clipped
  draws and malformed triangles. Indices are 32-bit (WebGL2 and sokol support them 🅖).
- Vertex colors are premultiplied RGBA8; `Blend` documents the GPU factors backends must use
  (`Multiply` = `(DST_COLOR, ONE_MINUS_SRC_ALPHA)` so transparent texels don't go black 🅖).
- Sprite UVs: frame in top-left pixel coordinates (as atlases store them), `v = 0` at the
  image top; flips are a rectangle with negative extent. No half-texel inset (it breaks
  pixel art 🅖; pad atlases instead).
- `Camera2D` (center, zoom, viewport): `view()` world→NDC, `screen_to_world` for touches.
- **ASCII rasterizer** `RenderPlan::to_ascii(cols, rows)`: golden frames in plain-text
  snapshots, honoring painter's order and clips:
  ```
  ......AAAABBB.......CCCCCCCC....     A hero sprite, B its shield (z = -1, behind),
  ......AAAABBB...................     C a banner clipped by its panel, # the ground
  ################################
  ```

## 6. Assets: typed handles, async loads, scoped lifetimes (refined 🅖)

```moonbit
pub struct Handle[T] { priv index : Int; priv gen : Int }   // Handle[Texture] ≠ Handle[Font]

pub suberror AssetError {
  NotFound(path~ : String)
  Decode(path~ : String, reason~ : String)
  InvalidAtlas(path~ : String, reason~ : String)
}

let scope = assets.scope("level_1")
let atlas = assets.atlas("forest.atlas.json", scope~)    // async; raises AssetError
let frame = assets.frame(atlas, "tree_01")               // frames resolve per atlas,
...                                                      // not in one global plist map
assets.unload(scope)                                     // frees everything; bumps generations
```

- **Scopes instead of refcounts** 🅖: lifetimes by phase (`boot`, `ui`, `level_1`). Replaces
  `TextureCache`/`SpriteFrameCache` singletons (frame-name collisions across plists, eviction
  and refcount bugs) and Creator's cycle-detecting release manager.
- Concurrent loads of the same path are de-duplicated.
- Parallel preload uses `@async.with_task_group` (Gemini's `@async.all3` doesn't exist;
  `@async.all` needs a uniform result type).

### As built (milestone 5: `text/`, `atlas/`, `particles/`, `tilemap/`)

- **Custom visuals grew two optional hooks**: `animated()` + `update(UpdateContext)` (game
  time step, node and parent world transforms). `Scene::update` (called by the Director
  after actions) only visits animated visuals. Labels, particles and tile layers are all
  `Custom` visuals in their own packages — the scene core didn't grow.
- **Text** (`text/`): `Font` (glyph rects, offsets, advances, kerning, line height/base),
  `parse_bmfont` for BMFont `.fnt` text files, `Font::layout` (alignment, `\n`, word wrap at
  spaces with kerning, `line_spacing`, CRLF-safe), `Label` (a `Custom` visual; the node's
  color tints it) and `FontFace` (font + pages + scale, with `spawn`). In the browser,
  `gpu.system_font(family~, size~, weight~)` renders a CSS font into an atlas at 3× for
  crisp zoomed text — so the demos need no font files.
- **Atlases** (`atlas/`): `parse_texturepacker` (hash and array JSON, rotated and trimmed
  frames), `Atlas::image(texture, name)`, and `compose` — a shelf packer that combines
  runtime images into one texture with 1-px edge extrusion. `Image` gained `rotated`,
  `offset`, `source_size`; `Image::quad` handles trim + rotation + flips (rotation corners
  match cocos2d-x `setTextureCoords`).
- **Particles** (`particles/`): `Emitter` is plain data (cocos2d-x gravity mode: rate, life,
  angle, speed, gravity, radial/tangential acceleration, damping, spawn area, size/spin/color
  over life) with presets `fire`, `smoke`, `fountain`, `galaxy`, `snow`, `sparkle`; spaces
  `World` / `Local` / `Relative` (cocos `FREE` / `GROUPED` / `RELATIVE`); seeded
  (deterministic) or auto-seeded; `burst`, `stop`, `restart`, `is_done`.
- **Tilemaps** (`tilemap/`): `parse_tiled` for Tiled JSON (`.tmj`, orthogonal, embedded
  tilesets, CSV data): layers, object groups (incl. tile objects), custom properties, flip
  flags (diagonal → horizontal → vertical, Tiled's order); `TileLayerView` per layer,
  `cell_at` / `cell_rect` / `object_pos` / `flag(…, "solid")` helpers in world coordinates
  (y up); `set_gid` edits show next frame.
- **Gemini review 🅖, fixed**: world-space particles under a scrolling parent stayed pinned
  to the screen (→ `Relative` space; Tile World's fireflies/sparkles use it); world
  emission now honors node rotation/scale/mirroring; frame-rate-independent damping;
  `restart` clears; default seeds differ per system; word wrap kept/added stray spaces and
  lines; CRLF rendered `?`; BMFont tabs and sparse page ids; tile objects' bottom-left
  origin; validation of map/layer/tileset/font sizes; system-font atlas bleed margin,
  RTL-safe alignment, `MAX_TEXTURE_SIZE` fallback; `Scene::update` skipped static visuals;
  particle quads built without per-particle allocations. Not done yet: tile-layer culling
  to the visible area (fine for the demo map sizes).
- **Demos**: *Particle Lab* (six presets, drag the emitter) and *Tile World* (Gem Island:
  Tiled map + collision by tile property + object-layer gems + world-layer scrolling +
  fireflies). The map is generated by `examples/tile_world/gen_map.mbtx`, a MoonBit
  script (`moonx gen_map.mbtx > world.tmj`), deterministic; its tileset has extruded tiles
  (margin 1, spacing 2) so nearest filtering at fractional zoom shows no seams. All demos
  use system-font text; `run_game` clips to the design area (clean letterbox bars).

## 7. Backends: three small traits 🅖

Creator's `gfx` is a ~20-class Vulkan-style RHI; cocos2d-x v4's `backend` leaks Metal/GL
details. We need far less:

```moonbit
pub trait Gpu {
  create_texture(Self, TextureDesc, Bytes) -> Int raise GpuError
  destroy_texture(Self, Int) -> Unit
  submit(Self, RenderPlan) -> Unit raise GpuError          // the one per-frame crossing
}
pub trait Audio { load(Self, Bytes) -> Int raise AudioError; play(Self, Int, volume~ : Double, looping~ : Bool) -> Int; stop(Self, Int) -> Unit }
pub trait Host  { viewport(Self) -> Size; dpr(Self) -> Double; read(Self, String) -> Bytes raise AssetError; run(Self, on_frame : (Double, Array[InputEvent]) -> RenderPlan) -> Unit }
```

- **Recorder/Mock** backend — all targets; tests.
- **Web** (`js` / `wasm-gc`): WebGL2 + WebAudio + `fetch` + `requestAnimationFrame`; images
  decoded by the browser (`createImageBitmap`), so no PNG decoder in the bundle.
- **Native**: **sokol** (`sokol_app` + `sokol_gfx` + `sokol_audio`) + `stb_image` via C FFI —
  plain C headers, Metal/D3D11/GL from one API. SDL3 is the alternative implementing the same
  traits. Use `#borrow` on buffer arguments to avoid copies/leaks.
### As built (milestone 3, `web/` — js target)

- `WebGpu::new(canvas_id) raise WebError`, `viewport()` (CSS px; keeps the drawing buffer at
  device resolution), `create_texture(w, h, rgba : Bytes)`, `load_texture(url, on_ready?,
  on_error?)`, `destroy_texture`, `submit(plan)`; `run_frames(dt => ...)` wraps
  `requestAnimationFrame`.
- All logic is MoonBit; the JS glue (`web/ffi.mbt`, `extern "js"` with `#|` strings) only
  calls WebGL2/DOM. One shader (textured × vertex color; untextured draws bind a 1×1 white
  texture), one interleaved 20-byte vertex (`pos`, `uv` float32 + RGBA8 normalized), u32
  indices, two sampler objects (linear/nearest), `UNPACK_PREMULTIPLY_ALPHA_WEBGL` at upload.
- FFI facts learned: `Bytes` → `Uint8Array`, `FixedArray` → JS `Array`, closures callable,
  `UInt` → *signed* int32 (colors go through an `Int32Array` view; never as float bits,
  which JS may canonicalize as NaN).
- Texture handles come from an `Arena` in `WebGpu`; an image that finishes loading after
  its handle was destroyed is dropped (`Arena::replace` fails), so it can't clobber a
  reused slot. Upload failures (e.g. cross-origin images without CORS) go to `on_error`.
- Hardened after Gemini's review 🅖: WebGL context loss is survived — the pipeline is
  rebuilt and every texture re-uploaded from its kept source (verified with
  `WEBGL_lose_context`); GPU buffers grow geometrically and are refilled with
  `bufferSubData`; staging arrays are reused; texture/sampler/blend state is cached per
  draw; the canvas size never reports 0; empty or far-off clips can't leak pixels or
  overflow.
- wasm-gc blockers for later 🅖: `extern "js"` inline glue is js-only; on wasm-gc,
  `FixedArray`/`Bytes` are opaque to JS and closures aren't JS functions. Plan: move the
  glue into a host JS module, interleave vertices into bytes in MoonBit and copy through
  linear memory, dispatch callbacks via integer ids + exported trampolines.
- `examples/web_demo`: procedural textures (shaded ball, additive glow, checker,
  nearest-filtered pixel art) + one PNG, actions driving everything, letterboxed
  "show all" camera. Run: `moon build --target js`, serve the repo root, open
  `/examples/web_demo/index.html`.
- Action-building style that type-checks unqualified: constructor wrappers pass the
  expected type down (`Forever(Eased(InOut(Sine), RotateBy(0.3, dur=2.0)) + ...)`), while
  method sugar (`.forever()`, `.ease()`) needs a receiver whose type is already known.

- Ship ~5 built-in shaders (sprite, SDF text, mask, solid color) precompiled with
  `sokol-shdc` for GLSL ES 3.0 / MSL / HLSL.
- Resolution policy (`ShowAll`, `NoBorder`, `FixedWidth`, …) is pure math in `math/`, not
  platform code (cf. `CCGLView.h`).

### As built (milestone 6: `native/` + `app/`, macOS)

- **One API, two platforms.** `app/` picks the backend per target with `#cfg`-gated imports
  and target-gated files: `@app.open(title~, width~, height~)`, `@app.run_game`,
  `@app.fetch_text`, `@app.log`, and `@app.Gpu` (an alias of `@web.WebGpu` on js,
  `@native.NativeGpu` on native, which have the same methods). All seven demos build
  unchanged for both (`supported_targets = "js+native"`). Additional demos: *Gem Swap* (atlas sprites, one async script per move, cascades & combos) and *Reef* (240-fish boids in one atlas draw call).
- **`native/`**: sokol (vendored in `native/sokol/`, zlib license, commit 554816957a) on
  **Metal**, driven by `stub.m` — Objective-C because `sokol_app.h` must be on Apple
  platforms (the `.m` extension, since `moon` puts stub flags *after* the source file, so
  `-x objective-c` can't work). It owns the window/loop (`sapp_run` with `SOKOL_NO_ENTRY`),
  one hand-written MSL shader, four premultiplied-alpha blend pipelines, transient vertex /
  u32 index buffers rewritten once per frame, texture slots keyed by the MoonBit arena
  handle, scissor via the shared `@render.scissor_pixels`.
- **Callbacks**: sokol's callbacks carry no user data, so the C side keeps the MoonBit
  closures (owned, released at cleanup) and calls them through closed `FuncRef`
  trampolines, incref'ing per call. Textures created before the window opens are queued and
  uploaded in the init callback, so game setup code runs before `run_game` as on the web.
- **Text and images without extra libraries**: CoreText renders system fonts into the same
  glyph-atlas format the browser builds (with per-glyph fallback fonts, so ♥ ★ CJK come
  from whichever system font has them); ImageIO decodes PNG/JPEG. Relative paths fall back
  to the app bundle's `Resources`.
- **Run natively**: `moon build --target native --release`, then either run
  `_build/native/release/build/examples/<demo>/<demo>.exe` from the demo's folder, or
  `moonx examples/make_macos_app.mbtx` to get double-clickable bundles in `_build/macos/`
  (data files copied into `Contents/Resources`). Each demo's `moon.pkg` carries the macOS
  framework link flags (library link flags don't propagate to executables).
- **Verified on macOS** with computer-use: every demo renders like the browser version
  (sprites, additive glows, clipping, pixel-art nearest filtering, PNG, system-font text);
  mouse clicks/drags restart Star Catcher and walk Tile World's player onto a gem; keyboard
  P pauses the Playground.
- **Gemini review 🅖, fixed**: texture #128 would have aborted (sokol's default image pool is
  128; pools now match the 4096 slots and creation is checked); an empty scissor leaked a
  1×1 px (sokol/Metal can't express 0-size scissors — empty clips now skip drawing);
  32-bit size overflows and unchecked `CGBitmapContextCreate`; unpremultiply wrap-around
  (now clamped, sRGB); closures never released; wheel sign/scale opposite to the browser;
  missing punctuation keys; no CoreText glyph fallback / atlas size cap; buffer-creation and
  allocation failures unguarded; a multiply blend factor D3D11 would reject.
- **Not yet**: Linux/Windows. They need a C (not Objective-C) stub with GL/D3D shaders
  (or `sokol-shdc`), a non-CoreText font path, per-platform link flags, and the `.app`
  packaging replaced. Keyboard taps shorter than a frame only register as `pressed`
  (not `is_down`), on both backends.

## 8. Package layout

Everything except `backend/web` and `backend/native` is target-independent and runs under
`moon test`.

```
cocos2d.mbt/
  moon.mod
  math/      Vec2, Mat3, Rect, Color, Transform2D, ResolutionPolicy
  action/    Ease, Action[E], cursor, ActionManager         deps: math
  render/    DrawCmd, MaterialKey, RenderPlan, batch        deps: math
  scene/     Scene arena, NodeId, NodeMut, Visual, Store[T], Behavior, extract
  input/     InputEvent, Priority, Outcome, dispatcher, polling
  runtime/   Director, fixed step, scripts (async executor), transitions
  asset/     Handle[T], scopes, atlas/BMFont/TMX parsers (pure) + async loading
  backend/iface   Gpu, Audio, Host traits + recorder
  backend/web     supported_targets = js | wasm-gc
  backend/native  supported_targets = native; C stubs for sokol/stb
  app/       picks a backend per target; `@app.run(game)`
  examples/  shmup, platformer, ui-demo
```

## 9. What maps to what

| cocos2d-x / Creator | cocos2d.mbt |
|---|---|
| `Ref`, `retain/release`, `AutoreleasePool` | gone (GC/RC + arena handles) |
| `Node` subclasses / `@ccclass` components | `Visual` + `Store[T]` + `&Behavior` |
| `Action` hierarchy, `clone()`, `tween()` | immutable `Action[E]` + cursor |
| `CallFunc` | `Emit(E)` returned as data, or an async script |
| `Scheduler::schedule` | `ctx.wait` in a node-owned script, or a system in the fixed step |
| `EventDispatcher`, `setSwallowTouches` | `Priority` + `Outcome` + claim table |
| `RenderCommand`, `Renderer` | `DrawCmd` → `RenderPlan` → `Gpu.submit` |
| `TextureCache`, `SpriteFrameCache` | `Assets` value, `Handle[T]`, scopes |
| `Director::getInstance()` | an ordinary `Director` value; no globals |
| `GLView` + per-platform code | `Host` trait; sokol or browser |

## 10. MoonBit-specific wins

1. **Bug repro = a test** 🅖: `{seed, Array[(frame, InputEvent)]}` replays thousands of frames
   headlessly in `moon test`; `inspect` the frame where state or `RenderPlan` diverges.
2. **Headless regression tests** of whole flows (tap → transition → tween → batching).
3. **Impossible states unrepresentable**: `Priority`, `Outcome`, `Ease::invert`,
   `Handle[T]`, checked `AssetError`, game modes as enums.
4. **One codebase, web + native** from the same cycle-free design.
5. **Save/undo/rollback**: arena + stores + action cursors are plain data. Not "free" in full —
   `&Behavior`, `Custom(&CustomDraw)` and suspended scripts aren't serializable — so savegames
   cover stores, transforms and actions, and scripts restart from a known point.

## 11. MVP milestones

1. ✅ `math`, `action` + tests (no graphics) — 38 tests passing on wasm, wasm-gc, js, native.
2. ✅ `arena`, `render`, `scene` + golden-frame tests (ASCII rasterizer instead of a
   recorder backend — the `RenderPlan` itself is the recording) — 65 tests on all backends.
3. ✅ `web/` (WebGL2 + frame loop, js target) + `examples/web_demo`: textured sprites,
   PNG loading, clipping, additive blending on screen. (wasm-gc web target: later.)
4. ✅ `director` (game loop, async scripts on the game clock), `input`, web input, and three
   demos — 99 tests, all passing on every backend.
5. ✅ BMFont + system-font labels, TexturePacker + runtime atlases, particles, Tiled maps,
   two more demos — 129 tests, all passing on every backend.
6. ✅ `native/` (sokol + Metal + CoreText + ImageIO, macOS) and `app/` (one API for web
   and desktop); all seven demos run natively — 129 tests on every backend.

## 12. Open questions

- Async executor: intrinsics vs `ExternalEventLoop` (§3).
- `Double` throughout vs `Float` only in vertex buffers.
- Text: BMFont in MVP; TTF via browser canvas (web) and stb_truetype (native) later.
- How much of `Store[T]` belongs in the engine vs a separate optional ECS package.
