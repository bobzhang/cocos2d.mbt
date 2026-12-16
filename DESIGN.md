# cocos2d.mbt — an idiomatic MoonBit 2D engine

Status: living design & architecture reference (updated 2026-12-16 through Milestones 1–10;
initial draft 2026-12-08). Reference sources: `.repos/cocos2d-x` (C++, v4) and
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

### As built (milestones 2, 8, 9, 10: `arena/`, `scene/`, `ui/`)

- `arena`: `Handle[T]` (phantom-typed, prints as `#3` / `#3.1` with generation), `Arena[T]`
  slot map, `Store[K, V]` sparse set (stale handles never leak into reused slots).
- `NodeId = Handle[Node]`; `Scene` owns an `Arena[Node]`; children arrays kept sorted by
  `(z, arrival)` lazily; `set_z` bumps arrival like `reorderChild`; `reparent` preserves
  sibling invariants (and handles same-parent reparent cleanly).
- `scene.node(id)` gives a `NodeRef` (setters return `Unit`; no-ops on dead ids, getters
  return defaults). A cascade used as a statement needs `|> ignore` because the receiver is
  returned: `scene.node(id)..set_pos(p)..set_z(2) |> ignore`.
- `NodeRef` implements `@action.Target` (including `set_frames(Array[Image])` / `frames()` /
  `set_frame(Int32)` for sprite-frame animation, swapping `Visual::Sprite` while keeping
  transform and size). `Actions[E]` runs any number of actions per node (`ActionId`), skips
  nodes destroyed earlier in the same step, and returns `Array[(NodeId, E)]`.
- Destroy is immediate (generational ids make it safe), recursive, and order-preserving.
- Defaults per cocos2d-x: sprites get their frame's size and a centered anchor; other nodes
  anchor `(0, 0)`. **Opacity cascades, tint doesn't** (cocos2d-x cascades neither by
  default; Creator cascades opacity) 🅖.
- `Visual = Empty | Sprite(Image) | NineSlice(Image, Insets) | Solid | Custom(&Draw)`.
  (`Image` rather than a `Sprite` struct, and inline `NineSlice(Image, Insets)`, avoid
  struct/variant constructor ambiguity.) `Custom` draws through a `DrawContext` with no
  scene access, so drawing can't mutate the tree.
- **Nine-slice (`scene/nine_slice.mbt`)**: `Insets` (`left`, `right`, `top`, `bottom`,
  `uniform`, `symmetric`). `Image::uv_at` and `Image::nine_slice_quads` share UV corner math
  with `Image::quad`, so atlas sub-frames, 90°-rotated TexturePacker frames, trimmed
  margins, and `flip_x`/`flip_y` work identically; corners shrink proportionally when the
  node is smaller than the insets, and degenerate cells are omitted (batched into 1 draw).
- **Stencil masks (`scene/`)**: `Mask(stencil, alpha_threshold~, inverted~)` via
  `NodeRef::set_mask(Mask?)` reparents the stencil under the masked node (rejecting
  dead/cyclic handles), excludes it from normal child rendering, `draw_order()`, and
  `nodes_at(p)`, and walks it with `parent_alpha = 1.0` so fading a masked parent does not
  erode its stencil threshold. Clearing or replacing a mask hides the displaced stencil;
  detaching clears mask ownership.
- **Parallax (`scene/`)**: `ParallaxOffset(ratio~, offset~)` via `NodeRef::set_parallax`
  and the `Parallax` container wrapper applies `P * ratio + offset + child.pos` uniformly in
  `walk`, `world_transform`, and `update` so rendering, `to_world`/`to_local`, hit-testing,
  animated visuals, and `MoveBy` stay in sync without a separate pass.
- **`&Behavior` (`scene/behavior.mbt`)**: `pub(open) trait Behavior { on_enter; on_update;
  on_exit }` (all default no-ops), `BehaviorId`, `Scene::add_behavior` /
  `NodeRef::add_behavior`, `remove_behavior(s)`, `behavior_count`, and `Scene::exit`.
  `on_enter` fires immediately on live nodes; `on_exit` fires while transforms/names are
  still readable (children before parent on destroy, idempotent on `Scene::exit`).
- **Rendering, culling & hit-testing**: `Scene::walk` traverses children `z < 0`, node,
  children `z >= 0`, skipping hidden and fully clipped subtrees. `DrawContext::visible()`
  (world-space visible rect intersected with enclosing clips) and `visible_local()` feed
  culling to custom visuals (used by `TileLayerView`); `Scene::draw_commands(visible?)` and
  `Director::draw_commands()` pass `camera.visible_rect()`. `nodes_at(p)` is the exact
  reverse of `walk`, honoring nested clip intersections and active ancestor stencil masks
  (normal, inverted, nested up to `@render.max_mask_depth = 32`, evaluating stencil bounds /
  `Custom` triangles and alpha against `alpha_threshold`).
- **UI widgets (`ui/`)**: built on `scene/` and `input/` without growing the core:
  - `ui::Button`: `Sprite`/`NineSlice`/`Solid` node with optional `pressed`/`disabled`
    visuals, centered `@text.Label`, `press_scale`, clip/mask-aware hit containment at
    unpressed scale, and pointer-claiming `Input::on_node` (no back-reference to `Input`,
    keeping native RC cycle-free).
  - `ui::ProgressBar`: `Custom(&Draw)` widget with `FillMode` (`LeftToRight`, `RightToLeft`,
    `BottomToTop`, `TopToBottom`, `RadialCW`, `RadialCCW`), optional `track` and `padding`,
    UV-cropped `Sprite` or `NineSlice` fill, and box-perimeter triangle-fan radial wedges.
  - Showcased in `examples/widgets`.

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
- **Sprite-frame animation (milestone 9)**: `Action::Animate(Array[Int32], dur~ : Double)`
  plus `@action.animate(count, dur~, start~)` and default `Target::frame`/`set_frame` hooks.
  Storing an explicit frame-index array makes `reversed()` exact (`Animate(frames.rev(),
  dur~)`), supports sub-ranges and ping-pong sequences, and makes `Animate` seekable with
  index clamping on overshooting easings (`In`/`Out(Back)`, `Elastic`).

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

### As built (milestones 4 & 8: `input/`, `director/`, `math/resolution.mbt`)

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
- `tick(dt)` order (`director/director.mbt`): clamp real `dt` to `[0, max_dt]` and compute
  scaled `gdt` (`0` while paused) → advance global & active-slot `frame`/`time` (so input
  handlers see this frame's time) → flush `focus_lost` & dispatch queued input (screen →
  world via camera; discarded while unpaused in a transition; while paused only
  `while_paused` listeners hear input) → while paused, unwind cancelled scripts only;
  otherwise run fixed-step accumulator loop → resume scripts (`All`) → step actions →
  `Scene::update` (behaviors + animated visuals) → resume `play`-waiting scripts
  (`ActionsOnly`) → `input.end_frame()` (clear `pressed`/`released`) → advance any active
  transition on clamped real `dt` → apply deferred scene stack operations
  (`replace_scene`/`push_scene`/`pop_scene`).
- `delta()` gives the frame's game-time step for per-frame scripts.

**Fixed timestep (`director/`).** `set_fixed_step(step, max_steps?)` configures the
simulation interval (default `1/60` s; `<= 0` or NaN disables) and spiral-of-death sub-step
cap (default `8`, clearing excess accumulator when capped). `fixed_alpha()` returns
`accum / step` in `[0, 1]` for render interpolation. `add_fixed_system(f, global~ = false)`
registers per-scene systems (paused when covered, dropped on replace/pop) or Director-global
systems (`global=true`). Deterministic replay with seeded `@random.Rand::chacha8`, variable
frame `dt`s, and a scripted input log produces identical `RenderPlan`s (`director/runtime_test.mbt`).

**Scene stack & transitions (`director/`).** `Director[E]` owns a non-empty stack of
`SceneSlot[E]` entries (each with its own `Scene`, `Actions[E]`, `Input`, per-scene fixed
systems, and local `time`/`frame`), while keeping `d.scene`, `d.actions`, and `d.input`
synced to the top slot.
- `replace_scene`, `push_scene`, and `pop_scene` apply FIFO at the end of `tick` (`pop_scene`
  on depth 1 is a no-op; `on_enter?` runs once incoming is active; outgoing scenes receive
  `focus_lost` so held keys/drags never stick and `Scene::exit()` runs on completion or
  interruption).
- **Script ownership**: node-owned scripts (`owner=Some(node)`) bind to the active slot —
  cancelled on replace/pop, suspended with their scene-local clock preserved while covered by
  `push_scene`. Unowned scripts (`owner=None`) are Director-global across scene switches
  (and `play` exits cleanly if its target slot leaves the stack).
- **Pure `DrawCmd` transitions**: `Transition = Fade(Color, Double) | CrossFade(Double) |
  Slide(SlideDir, Double)` composed in `Director::draw_commands()` with no render targets
  (works identically on WebGL2, Metal, wasm-gc, and ASCII tests). `CrossFade` scales
  premultiplied vertex colors while preserving stencil write/erase geometry; `Slide` clips
  both scenes cleanly at the seam. Transitions advance on clamped real `dt` so pausing or
  `time_scale == 0` never deadlocks navigation.

**Input (`input/`).** `Priority = Early(Int) | Node(NodeId) | Late(Int)`; `Outcome = Pass |
Consume` (`Consume` on `PointerDown` claims the pointer until Up/Cancel). Node listeners are
ordered front to back by the shared traversal; pointer events hit-test nodes (honoring clips
and stencil masks); keys reach every node listener. Listeners of destroyed nodes are dropped;
removal during dispatch is safe. Polling: `is_down`, `pressed`, `released`, `axis(Left,
Right)`, `pointer(id)`; `reset()` on window blur. Sub-frame key taps (`KeyDown` + `KeyUp` in
the same frame) still register as `is_down == true` (and in `axis`) until `end_frame()`.
Pausing cancels active unpaused pointer claims via `cancel_claims(scene, only_unpaused~)`.

**Resolution policy (`math/resolution.mbt`, `render/camera.mbt`).**
`ResolutionPolicy = ShowAll | NoBorder | FixedWidth | FixedHeight | ExactFit` with
`fit(design, viewport) -> ViewportFit { scale, visible, clip, viewport_rect }`. `Camera2D`
supports non-uniform `zoom_y` (defaulting to `zoom`, plus `with_zoom(Double)`) for
`ExactFit`. `run_game` accepts an optional `policy?` and respects live
`Director::set_resolution_policy` changes.

**Hardened after Gemini's review 🅖** (each with a test or a browser check):
- Hover is its own event (`PointerHover`); `PointerMove`/`Up`/`Cancel` go *only* to the
  pointer's claimer, as in cocos2d-x/Creator — before, hovering over the moon dragged it.
- Claims can't go stale: listeners are re-checked before every call (an earlier handler may
  have destroyed their node); a hidden claimer gets `PointerCancel`; a new press on a claimed
  pointer cancels the old gesture; window blur (`Director::focus_lost`) drops pre-blur input,
  cancels every drag and releases held keys; pausing cancels unpaused claims.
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

**Demos** (`examples/index.html` links all 9): *Star Catcher* (phases as an enum, a script
per star, keyboard + pointer steering, screen shake, SFX + `M` mute), *Fireworks* (one
straight-line async script per rocket, additive glow, SFX), *Playground* (tap balls, drag the
moon, P / 1 2 3 for pause and speed), *Scenes & Runtime* (title → menu → stages & pause
overlay, all transitions, `&Behavior` stats, 60 Hz fixed-step interpolation, live
`ResolutionPolicy` cycling). Shared helpers in `examples/common`: procedural textures, HSV
colors, procedural SFX presets (`sfx.mbt`), and `PixelText`. Lesson from the playground:
concurrent `MoveTo`s stack (cocos2d-x semantics), so a double-tap must not start two leaps.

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

### As built (milestones 2 & 9, `render/`)

- `DrawCmd = Quad | Triangles | PushClip | PopClip | BeginMask(alpha_threshold~, inverted~)
  | UseMask | EndMask`; `GpuOp = Draw | SetClip | SetStencil(StencilState)`. `batch` merges
  consecutive same-material draws, emits `SetClip` lazily (only before a draw), drops fully
  clipped draws and malformed triangles. Indices are 32-bit (WebGL2 and sokol support them 🅖).
- **Stencil masks**: `StencilState = Off | Write(level~, alpha_threshold~) | Erase(level~,
  alpha_threshold~) | Test(level~)` (`level` avoids MoonBit's reserved `ref` keyword). The
  stencil buffer clears to `0` each frame; normal masks write with `EQUAL(d) -> INCR_CLAMP`
  (automatically intersecting enclosing masks), test content with `EQUAL(d + 1)`, and on
  `EndMask` replay the recorded stencil index ranges (zero vertex duplication) with
  `DECR_CLAMP`. Inverted masks emit a fullscreen NDC quad (`Write(d, 0)`), punch out the
  stencil with `Erase(d + 1, alpha_threshold~)`, test with `Test(d + 1)`, and restore on
  `EndMask`. Nesting is capped consistently at `max_mask_depth = 32`. Fragment shaders
  discard when `alpha_threshold > 0.0 && c.a < alpha_threshold` (`0.0` disables alpha test).
- Vertex colors are premultiplied RGBA8; `Blend` documents the GPU factors backends must use
  (`Multiply` = `(DST_COLOR, ONE_MINUS_SRC_ALPHA)` for RGB and `(DST_ALPHA,
  ONE_MINUS_SRC_ALPHA)` for alpha, compatible with D3D11/Metal/WebGL2 🅖).
- Sprite UVs: frame in top-left pixel coordinates (as atlases store them), `v = 0` at the
  image top; flips are a rectangle with negative extent. No half-texel inset (it breaks
  pixel art 🅖; pad atlases instead).
- `Camera2D` (`center`, `zoom`, `zoom_y`, `viewport`): `view()` world→NDC,
  `screen_to_world`, `visible_rect()`, `with_zoom(z)`.
- **ASCII rasterizer** `RenderPlan::to_ascii(cols, rows)`: golden frames in plain-text
  snapshots, honoring painter's order, clips, and a per-cell stencil buffer with
  barycentrically interpolated vertex alpha against `alpha_threshold`:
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

### As built (milestones 5 & 10: `text/`, `atlas/`, `particles/`, `tilemap/`, `asset/`)

- **Custom visuals grew two optional hooks**: `animated()` + `update(UpdateContext)` (game
  time step, node and parent world transforms). `Scene::update` (called by the Director
  after actions) only visits animated visuals. Labels, particles, progress bars and tile
  layers are all `Custom` visuals in their own packages — the scene core didn't grow.
- **Text** (`text/`): `Font` (glyph rects, offsets, advances, kerning, line height/base),
  `parse_bmfont` for BMFont `.fnt` text files, `Font::layout` (alignment, `\n`, word wrap at
  spaces with kerning, `line_spacing`, CRLF-safe), `Label` (a `Custom` visual; the node's
  color tints it) and `FontFace` (font + pages + scale, with `spawn`). In the browser and
  on macOS, `gpu.system_font(family~, size~, weight~)` renders a system font into an atlas
  at 3× for crisp zoomed text — so the demos need no font files.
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
- **Tilemaps** (`tilemap/`): `parse_tiled` for Tiled JSON (`.tmj`, orthogonal, isometric,
  and staggered `X`/`Y` + `Odd`/`Even` orientations; embedded and external `.tsj` tilesets;
  CSV and Base64 raw / DEFLATE / zlib / gzip layer data via pure MoonBit `tilemap/inflate.mbt`):
  layers, object groups (incl. tile objects), custom properties, flip flags (diagonal →
  horizontal → vertical, Tiled's order), and Tiled tile animations (`Tileset.animations`,
  `Tileset::animated_tile`; `TileLayerView::animated()` is `true` only when animations exist,
  so static maps have zero per-frame update overhead). `TileLayerView::draw` culls to
  `ctx.visible_local()` (expanded by maximum tileset overhang) across all three orientations.
  `parse_tileset` and `external_tilesets` support concurrent `.tsj` loading (normalizing
  image paths relative to the `.tsj` directory; XML `.tsx` is rejected with a clear message).
  Helpers: `cell_at`, `cell_rect`, `object_pos`, `flag(…, "solid")`, `set_gid`.
- **Scoped Asset Manager** (`asset/`, milestone 10):
  - Backend-generic `&AssetLoader` trait (`load_text`, `load_texture`, `destroy_texture`;
    `@app.assets(gpu)` adapts `WebGpu`/`NativeGpu` and frees placeholder handles on failure).
  - Named `Scope`s with monotonic IDs (`assets.scope("level_1")`); stale/duplicate
    `unload(old_scope)` calls are safe no-ops.
  - Path normalization (`normalize_path`, `resolve_path`), concurrent load deduplication,
    and shared-scope retention: a resource is evicted and its GPU textures destroyed only
    when every retaining scope is unloaded. Cancelling an in-flight texture destroys it on
    arrival; failed loads evict immediately so callers can retry.
  - Compound loaders (`load_atlas`, `load_font`, `load_tilemap`) propagate scope retention
    across sub-resources; `register_texture(path, handle, size, scope~, owned~)` places
    procedural textures under scope management.
  - `Load[T]` exposes `state`, `get`, `result`, `on_complete`, plus `Load::wait(director)`
    and `Assets::wait_scope(director, scope)` for `@director.Director` scripts; `progress`
    and `ready` track scope progress; `AssetError` covers `NotFound`, `Decode`,
    `InvalidAtlas`, `InvalidFont`, `InvalidTilemap`, `Unloaded`, `Pending`.
  - Future hookup: adding an optional `AudioLoader` trait (sketched in `docs/notes/content.md`)
    will bring `load_sound`/`register_sound` into the same scope model.
- **Gemini review 🅖, fixed**: world-space particles under a scrolling parent stayed pinned
  to the screen (→ `Relative` space; Tile World's fireflies/sparkles use it); world
  emission now honors node rotation/scale/mirroring; frame-rate-independent damping;
  `restart` clears; default seeds differ per system; word wrap kept/added stray spaces and
  lines; CRLF rendered `?`; BMFont tabs and sparse page ids; tile objects' bottom-left
  origin; validation of map/layer/tileset/font sizes; system-font atlas bleed margin,
  RTL-safe alignment, `MAX_TEXTURE_SIZE` fallback; `Scene::update` skipped static visuals;
  particle quads built without per-particle allocations; in-flight compound scope sync,
  handle-level retirement tracking, and root-relative/query URL resolution in `asset/`.
- **Demos**: *Particle Lab* (six presets, drag the emitter) and *Tile World* (Gem Island:
  Tiled map + collision by tile property + object-layer gems + animated water tiles +
  world-layer scrolling + fireflies). The map is generated by `examples/tile_world/gen_map.mbtx`
  (`moonx gen_map.mbtx > world.tmj`) with extruded 16×16 tiles in `tiles.png`, loaded via
  `@app.assets(gpu)` in an `"island"` scope (`map_load.wait(d)`). All demos use system-font
  text; `run_game` clips to the design area per the active `ResolutionPolicy`.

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
### As built (milestones 3, 7, 8, 9: `audio/` + `web/` — js target)

- **Pure `audio/` package (milestone 7, all targets)**: generational handles `Sound =
  @arena.Handle[SoundInfo]` and `Voice = @arena.Handle[VoiceInfo]`, `Pcm` float32 buffers,
  RIFF/WAVE parser & encoder (`audio/wav.mbt`: PCM 8/16/24/32-bit, IEEE float 32/64-bit,
  `WAVE_FORMAT_EXTENSIBLE`, arbitrary metadata chunk skipping, checked `AudioError`), and
  a deterministic procedural synthesizer (`audio/synth.mbt`: `Sine | Square | Triangle | Saw |
  Noise`, `Linear | Exp` pitch sweeps, proportional `Adsr`, optional 1-pole lowpass/highpass
  filters, layered `mix`/`synth`). Shared SFX presets live in `examples/common/sfx.mbt`
  (used in `star_catcher`, `gem_swap`, `fireworks` with `M` mute).
- **`WebGpu`** (`web/gpu.mbt`, `web/ffi.mbt`): `WebGpu::new(canvas_id) raise WebError`,
  `viewport()` (CSS px; drawing buffer at device resolution), `create_texture`,
  `load_texture`, `destroy_texture`, `system_font`, `submit(plan)`, `run_frames`, `listen`,
  and `run_game` (using `Director::draw_commands()` + `ResolutionPolicy`).
- All logic is MoonBit; the JS glue (`web/ffi.mbt`, `extern "js"` with `#|` strings) only
  calls WebGL2/DOM. One shader (textured × vertex color + `u_alpha_threshold` discard for
  stencil masks; untextured draws bind a 1×1 white texture), `stencil: true` context
  attribute clearing `COLOR_BUFFER_BIT | STENCIL_BUFFER_BIT`, interleaved 20-byte vertex
  (`pos`, `uv` float32 + RGBA8 normalized), u32 indices, two sampler objects
  (linear/nearest), `UNPACK_PREMULTIPLY_ALPHA_WEBGL` at upload.
- **`WebAudio`** (`web/audio.mbt`, `web/audio_ffi.mbt`): lazy `AudioContext` creation with
  capture-phase first-gesture unlock (`pointerdown`/`pointerup`/`touchstart`/`touchend`/
  `mousedown`/`click`/`keydown` for iOS Safari / mobile Chrome compatibility). `play(...)`
  before unlock or while paused drops immediately (inert handle) rather than queuing sounds;
  voice graph `AudioBufferSourceNode -> GainNode -> StereoPannerNode -> master GainNode`;
  `onended` reclaims the MoonBit voice arena slot; `pause_all`/`resume_all` suspend/resume
  the context without losing unlock state.
- FFI facts learned: `Bytes` → `Uint8Array`, `FixedArray` → JS `Array`, closures callable,
  `UInt` → *signed* int32 (colors go through an `Int32Array` view; never as float bits,
  which JS may canonicalize as NaN).
- Texture handles come from an `Arena` in `WebGpu`; an image that finishes loading after
  its handle was destroyed is dropped (`Arena::replace` fails), so it can't clobber a
  reused slot. Upload failures (e.g. cross-origin images without CORS) go to `on_error`.
- Hardened after Gemini's review 🅖: WebGL context loss is survived — the pipeline,
  stencil/colorMask/uniform caches, and every texture are rebuilt from kept sources
  (verified with `WEBGL_lose_context`); GPU buffers grow geometrically and are refilled with
  `bufferSubData`; staging arrays are reused; texture/sampler/blend/stencil state is cached
  per draw; the canvas size never reports 0; empty or far-off clips can't leak pixels or
  overflow.
- **`wasm-gc` web target (Milestone 11, ✅)**: `extern "js"` inline glue is js-only;
  on `wasm-gc`, `FixedArray`/`Bytes` are opaque to JS and closures aren't JS functions.
  Implemented with full parity via `web/host.js` (`"cocos_host"` ES module + `runWasm`
  `compileStreaming`/buffered fallback) and `web/*_wasmgc.mbt`:
  - **Zero-copy strings**: `"use-js-builtin-string": true` compiles `String` directly to
    WasmGC `(ref extern)` via `wasm:js-string` (Chrome 130+, Firefox 134+, Safari 18.2+).
  - **Linear-memory binary transfer** (`web/mem_wasmgc.mbt`): executables import
    `cocos_host.memory` before Wasm `start` (so top-level `let` initializers work), with
    2×`f64` scratch `[0..16)` and an 8-byte-aligned staging buffer at `256..` grown in
    64 KiB pages via WAT `memory.size`/`memory.grow`. Frame matrices, interleaved 20-byte
    vertices, `u32` indices, RGBA8 textures, Float32 PCM audio, and 2-step font metrics
    cross in bulk; `web/host.js` refreshes `TypedArray` views whenever `memory.buffer` detaches.
  - **Opaque `externref` handles & callbacks** (`web/callbacks_wasmgc.mbt`): `Gl`, `JsImage`,
    and `RawAudioState` cross as `#external` `externref` handles with `WeakRef` DOM/audio
    listeners + `FinalizationRegistry` cleanup; closures live in monotonic `CbTable[T]` maps
    dispatched through lazily registered closed `FuncRef` trampolines (zero per-demo exports).
  - **`supported_targets = "js+wasm-gc+native"`**: `web/`, `app/`, and all 9 demos build for
    all three targets; demo `index.html` pages load JS by default or WasmGC with `?wasm`.
- Action-building style that type-checks unqualified: constructor wrappers pass the
  expected type down (`Forever(Eased(InOut(Sine), RotateBy(0.3, dur=2.0)) + ...)`), while
  method sugar (`.forever()`, `.ease()`) needs a receiver whose type is already known.

### As built (milestones 6, 7, 8, 9, 10: `native/` + `app/`, macOS)

- **One API, three targets.** `app/` picks the backend per target with `#cfg`-gated imports
  and target-gated files: `@app.open(title~, width~, height~)`, `@app.open_audio()`,
  `@app.assets(gpu)`, `@app.run_game` (with optional `policy?`), `@app.fetch_text`,
  `@app.log`, `@app.Gpu`, `@app.Audio`, `@app.Sound`, `@app.Voice`. All **nine** demos build
  unchanged for all three (`supported_targets = "js+wasm-gc+native"`): *Star Catcher*,
  *Tile World*, *Particle Lab*, *Fireworks*, *Playground*, *Gem Swap*, *Reef*,
  *Scenes & Runtime*, and *Widgets*.
- **`native/` graphics (`native/stub.m`, `native/gpu.mbt`, `native/app.mbt`)**: sokol
  (vendored in `native/sokol/`, zlib license, commit `554816957a`) on **Metal**, driven by
  `stub.m` — Objective-C because `sokol_app.h` must be on Apple platforms (the `.m`
  extension, since `moon` puts stub flags *after* the source file, so `-x objective-c` can't
  work). It owns the window/loop (`sapp_run` with `SOKOL_NO_ENTRY`,
  `SAPP_PIXELFORMAT_DEPTH_STENCIL` swapchain), one hand-written MSL shader with a 16-byte
  `fs_params` uniform block (`alpha_threshold` + 3 float pads), four premultiplied-alpha
  blend pipelines plus pre-warmed and lazily cached stencil pipelines up to
  `MAX_STENCIL_DEPTH = 32` (`pipeline_pool_size = 256`), transient vertex / u32 index
  buffers rewritten once per frame, texture slots keyed by the MoonBit arena handle, and
  scissor via the shared `@render.scissor_pixels`.
- **`native/` audio (`native/audio.m`, `native/audio.mbt`)**: process-wide singleton
  `NativeAudio` backed by macOS CoreAudio `AudioQueue` (fixed 44.1 kHz stereo float32,
  3×512 frames, opened lazily on first `play()` so headless tests touch no hardware) and a
  `pthread_mutex_t`-guarded C stereo mixer (linear-interpolating resampler with pitch shift,
  equal-power panning matching WebAudio, seamless loop wraparound, master volume, click-free
  pause/resume, refcounted `sound_buf_t` with a main-thread deferred free list so the
  realtime audio callback never calls `free()`). `load_sound` resolves relative paths
  against CWD and bundle `Resources` and decodes WAV/MP3/M4A/AAC/AIFF/CAF/FLAC via
  `ExtAudioFile`.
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
  framework link flags (`Cocoa`, `QuartzCore`, `Metal`, `MetalKit`, `CoreText`,
  `CoreGraphics`, `ImageIO`, `CoreFoundation`, `AudioToolbox`).
- **Verified on macOS** with computer-use: demos render like the browser version (sprites,
  additive glows, clipping, stencil masks, pixel-art nearest filtering, PNG, system-font
  text); mouse clicks/drags and keyboard input behave identically.
- **Gemini review 🅖, fixed**: texture #128 would have aborted (sokol's default image pool is
  128; pools now match the 4096 slots and creation is checked); an empty scissor leaked a
  1×1 px (sokol/Metal can't express 0-size scissors — empty clips now skip drawing);
  32-bit size overflows and unchecked `CGBitmapContextCreate`; unpremultiply wrap-around
  (now clamped, sRGB); closures never released; wheel sign/scale opposite to the browser;
  missing punctuation keys; no CoreText glyph fallback / atlas size cap; buffer-creation and
  allocation failures unguarded; a multiply blend factor D3D11 would reject.
- **Not yet**: Linux and Windows desktop backends — see
  [docs/porting-linux-windows.md](docs/porting-linux-windows.md) for the exact inventory of
  macOS-specific code and the full porting blueprint (`sokol-shdc`, GL/D3D11,
  `stb_image`/`stb_truetype`, cross-platform audio).

## 8. Package layout

Everything except `web/`, `native/`, and `app/` is target-independent and runs under
`moon test` on `js`, `native`, and `wasm-gc`.

```
cocos2d.mbt/
  moon.mod
  README.md
  DESIGN.md
  math/       Vec2, Affine, Rect, Size, Color, Transform2D, ResolutionPolicy
  arena/      Handle[T], Arena[T], Store[K, V]
  action/     Ease, Curve, Action[E] (incl. Animate), Runner, Target        deps: math
  render/     DrawCmd, Material, StencilState, RenderPlan, batch, Camera2D  deps: math, arena
  scene/      Scene, NodeId, NodeRef, Visual (Sprite/NineSlice/Solid/Custom),
              Mask, Parallax, Behavior, Actions[E]                          deps: math, arena, action, render
  input/      InputEvent, Key, Priority, Outcome, Input (claims + polling)  deps: math, arena, scene
  director/   Director[E], fixed step, game-clock coroutines, scene stack,
              transitions (Fade/CrossFade/Slide)                            deps: math, arena, action, render, scene, input
  text/       Font, BMFont parser, word-wrap layout, Label, FontFace
  atlas/      TexturePacker parser, shelf packer (`compose`), SpriteFrame
  particles/  Emitter data + presets, ParticleSystem (`World`/`Local`/`Relative`)
  tilemap/    Tiled JSON (.tmj/.tsj) parser, inflate (Base64/DEFLATE/zlib/gzip),
              orthogonal/isometric/staggered maps, tile animations, culled TileLayerView
  audio/      Sound/Voice handles, Pcm, WAV parser/encoder, procedural synth
  asset/      Assets, Scope, Load[T], AssetLoader trait, compound atlas/font/tilemap loaders
  ui/         Button, ProgressBar (linear & radial)
  web/        WebGL2 + WebAudio + Canvas font + DOM input + run_game (js + wasm-gc via host.js)
  native/     sokol (Metal) + CoreAudio + CoreText + ImageIO + run_game (native / macOS)
  app/        Target-gated facade: @app.open, @app.open_audio, @app.assets, @app.run_game
  examples/   common/ + 9 demos (star_catcher, tile_world, particle_lab, fireworks,
              web_demo, gem_swap, reef, scenes, widgets) + index.html + make_macos_app.mbtx
  docs/       porting-linux-windows.md, notes/, prototype/, design-gemini.md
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

## 11. Milestones

1. ✅ `math`, `action` + tests (no graphics) — 38 tests passing on wasm, wasm-gc, js, native.
2. ✅ `arena`, `render`, `scene` + golden-frame tests (ASCII rasterizer instead of a
   recorder backend — the `RenderPlan` itself is the recording) — 65 tests on all backends.
3. ✅ `web/` (WebGL2 + frame loop, js target) + `examples/web_demo`: textured sprites,
   PNG loading, clipping, additive blending on screen.
4. ✅ `director` (game loop, async scripts on the game clock), `input`, web input, and three
   demos — 99 tests, all passing on every backend.
5. ✅ BMFont + system-font labels, TexturePacker + runtime atlases, particles, Tiled maps,
   two more demos — 129 tests, all passing on every backend.
6. ✅ `native/` (sokol + Metal + CoreText + ImageIO, macOS) and `app/` (one API for web
   and desktop); all seven demos run natively — 129 tests on every backend.
7. ✅ **Audio** (`audio/`, WebAudio in `web/`, CoreAudio `AudioQueue` + `ExtAudioFile` in
   `native/`, `@app.open_audio`): pure WAV parser/encoder + procedural synth, lazy unlock
   and hardware startup, SFX + `M` mute toggle in *Star Catcher*, *Gem Swap*, and *Fireworks*.
8. ✅ **Runtime & Scenes** (`director/`, `scene/behavior.mbt`, `math/resolution.mbt`,
   `input/`): fixed-timestep loop + `fixed_alpha()`, scene stack (`replace`/`push`/`pop`)
   with script-lifetime isolation, pure `DrawCmd` transitions (`Fade`/`CrossFade`/`Slide`),
   `&Behavior` lifecycle hooks, pure `ResolutionPolicy` (`ShowAll`..`ExactFit`), sub-frame
   key taps, and `examples/scenes`.
9. ✅ **Visuals & UI** (`scene/`, `render/`, `action/`, `ui/`, `web/`, `native/`):
   `NineSlice`, nested/inverted/alpha-threshold stencil masks across WebGL2, Metal, and
   ASCII snapshots, `Action::Animate` sprite-frame animation, `Parallax`, `ui::Button` and
   `ui::ProgressBar`, and `examples/widgets`.
10. ✅ **Content: Assets & Tilemaps** (`asset/`, `tilemap/`, `scene/` culling, `app/`):
    scoped `Assets` manager with deduplication, compound loaders, and `Director` `wait`
    integration (`@app.assets`); `tilemap/` viewport culling, pure Base64/DEFLATE/zlib/gzip
    inflate, external `.tsj` tilesets, tile animations, isometric & staggered orientations;
    `examples/tile_world` migrated to `tiles.png` + scoped loading.
    **Current test suite**: 224 passing on `js`, 219 on `native`, 219 on `wasm-gc` (the 5
    extra `js` tests are `web/` white-box tests).
11. ✅ **`wasm-gc` web backend** (`web/host.js`, `web/*_wasmgc.mbt`, `app/`, `examples/*`):
    imported `cocos_host.memory` linear-memory binary transfer, `wasm:js-string` strings,
    opaque `externref` handles with `WeakRef`/`FinalizationRegistry` cleanup, and `FuncRef`
    trampolines; all 9 demos run on `--target wasm-gc` via `?wasm` alongside default `js`.
    **Final test suite**: 224 passing on `js`, 232 on `wasm-gc`, 219 on `native` (extra tests
    are `web/` white-box tests for `js` packing/audio and `wasm-gc` memory/callback tables).

## 12. Open questions

### Resolved
- **Async executor (§3)**: settled on wrapping the four `%async.*` intrinsics in
  `director/coroutine.mbt` (`ExternalEventLoop` is native-only wall-clock I/O). Works across
  `js`, `native`, and `wasm-gc`.
- **`Double` vs `Float`**: `Double` throughout engine APIs and transforms; packed to
  32-bit `Float` only at the GPU vertex buffer and PCM audio buffer boundaries.
- **Text**: BMFont + browser Canvas (web) and CoreText (macOS) system fonts cover all
  current targets; `stb_truetype` remains for Linux/Windows native.
- **`Store[K, V]`**: lives in `arena/` as a compact generational sparse set (no separate
  ECS package needed).
- **`wasm-gc` web backend**: completed in Milestone 11 (`web/host.js`, linear-memory binary
  packing, `wasm:js-string`, `externref` handles, `FuncRef` trampolines).

### Remaining
- **Linux & Windows native backends**: split `native/` stubs from Objective-C/Metal/CoreText/
  ImageIO/CoreAudio to portable C + `sokol-shdc` (GLCore / D3D11), `stb_image`/`stb_truetype`,
  and cross-platform audio — see [docs/porting-linux-windows.md](docs/porting-linux-windows.md).
- **Scoped audio assets**: wire an optional `AudioLoader` trait into `asset/` (sketched in
  `docs/notes/content.md`) so sound buffers share the same scope lifecycle as textures.
- **Explicit `ScriptCtx`**: consider passing a context parameter instead of ambient script
  tracking if scripts ever interleave with `core/async` I/O across multiple Directors.
