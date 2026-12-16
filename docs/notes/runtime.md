# Runtime Workstream Design Notes (`ws/runtime`)

This document records the architecture and trade-offs for the `runtime` workstream: fixed-timestep simulation, scene stack & transitions, `&Behavior` lifecycle hooks, pure `ResolutionPolicy` (including `ExactFit`), sub-frame key tap handling, and the `examples/scenes` demo.

## 1. Fixed Timestep (`director/`)

- **Configuration**: `Director::set_fixed_step(step, max_steps?)` configures the fixed simulation interval (default `1.0 / 60.0`; pass `<= 0.0` or `NaN` to disable) and per-frame sub-step cap (`max_fixed_steps`, default `8`).
- **Accumulator & spiral-of-death guard**: During `Director::tick(dt)` (when not paused), `gdt` is added to `fixed_accum`. The loop runs up to `max_fixed_steps` fixed updates of `fixed_step` (with a `1e-9` float drift tolerance matching `action/`). If the cap is reached and excess time remains, `fixed_accum` is cleared so lag cannot spiral across frames and `fixed_alpha()` stays in `[0.0, 1.0]`.
- **Interpolation**: `Director::fixed_alpha()` returns `fixed_accum / fixed_step` clamped to `[0.0, 1.0]` (`0.0` when disabled), allowing render code to interpolate between previous and current fixed simulation poses.
- **Registered systems**: `Director::add_fixed_system(f, global~ = false) -> FixedSystemId` and `Director::remove_fixed_system(id)`.
  - By default (`global=false`), a fixed system belongs to the active scene slot: it pauses automatically when another scene is pushed on top and is discarded when its scene is replaced or popped.
  - Passing `global=true` registers a Director-wide fixed system that persists across scene switches.
  - Removal during iteration marks the entry removed and compacts after the step, avoiding mutation-during-iteration bugs.
- **Determinism**: Verified in `director/runtime_test.mbt` with seeded `@random.Rand::chacha8`, a scripted input log (including sub-frame taps), variable frame `dt`s, and `fixed_alpha()` interpolation — two runs with the same seed and input log produce structurally identical `RenderPlan`s (`assert_eq(run1, run2)`), while changing either the seed or the input log diverges.

## 2. Scene Stack & Script Ownership (`director/`)

- **Per-scene isolation**: `Director[E]` maintains a non-empty stack of `SceneSlot[E]` entries, each owning its own `@scene.Scene`, `@scene.Actions[E]`, `@input.Input`, per-scene fixed systems, and scene-local `time`/`frame` counters.
- **Public field compatibility**: `Director[E]` keeps `mut scene`, `mut actions`, and `mut input` fields synced to the top of the stack via `sync_active()` whenever the active scene changes, so existing `d.scene` / `d.actions` / `d.input` code continues working unchanged.
- **Deferred application**: `replace_scene(scene, transition?, on_enter?)`, `push_scene(scene, transition?, on_enter?)`, and `pop_scene(transition?)` enqueue `PendingSceneOp`s that execute in FIFO order at the end of `Director::tick`.
  - `replace_scene` replaces the top of the stack (leaving scenes beneath intact, matching cocos2d-x `Director::replaceScene`).
  - `pop_scene` is a safe no-op when `scene_depth() == 1`.
  - Leaving the top of the stack calls `focus_lost` on the outgoing/covered scene's `Input` so held keys and active pointer drags cannot stay stuck when returning via `pop_scene`.
  - `on_enter` runs right after the incoming scene becomes active (`d.scene`/`d.actions`/`d.input` already point to it), solving setup ergonomics when switching scenes from inside an input handler. For instant `replace_scene` (no transition), `outgoing.scene.exit()` runs *before* `on_enter` so shared-resource teardown precedes setup.
  - Note: `d.script(owner=...)`, `d.run(...)`, `d.add_fixed_system(...)`, and `d.input` always bind to the **currently active** scene; wire up an incoming scene inside `on_enter`.
- **Script lifetime contract**:
  - **Node-owned scripts (`owner=Some(node)`)** are bound to the active scene slot at `d.script(...)` time:
    - On `replace_scene` or `pop_scene`, scripts owned by nodes of the discarded scene are immediately cancelled and unwound (running `defer` cleanup blocks).
    - On `push_scene`, scripts of the covered scene are **suspended**: they do not wake while covered, and their `wait(seconds)` / `next_frame()` timers track the scene's local clock (`slot.time` / `slot.frame`) so remaining wait time is preserved until `pop_scene` uncovers the scene.
    - Tip: pass `owner=d.scene.root()` for a scene-wide script tied to the scene's lifecycle.
  - **Unowned scripts (`owner=None`)** are **Director-global**: they are not bound to any scene, keep running on the Director's global clock across `replace_scene`, `push_scene`, and `pop_scene`, and stop only when they return or are explicitly cancelled via `d.cancel(id)`. If an unowned script calls `d.play(node, action)` on a scene that is later replaced or popped, `play` observes the slot leaving the stack, stops the action, and returns cleanly instead of hanging. (Tested in `director/runtime_test.mbt`.)

## 3. Transitions & `Director::draw_commands()` (`director/`)

- **Types**: `SlideDir { Left; Right; Up; Down }` and `Transition { Fade(@math.Color, Double); CrossFade(Double); Slide(SlideDir, Double) }`.
- **Pure `DrawCmd` composition**: `Director::draw_commands()` composes outgoing and incoming scenes purely at the `Array[@render.DrawCmd]` level — no render targets required, works identically on WebGL2, Metal, wasm-gc, and headless `RenderPlan::to_ascii` tests:
  - `Fade(color, dur)`: draws outgoing + full-area overlay (`0 → 1` alpha) in the first half (`t < 0.5`), then incoming + overlay (`1 → 0` alpha) in the second half (`t >= 0.5`).
  - `CrossFade(dur)`: scales premultiplied RGBA8 vertex colors of outgoing by `1 - t` and incoming by `t` (converting `Blend::Opaque` materials to `Normal` while translucent).
  - `Slide(dir, dur)`: translates vertices and `PushClip` rects of outgoing and incoming scenes across the active view area, wrapping each in a shifted `PushClip`/`PopClip` so neither scene can bleed across the seam.
  - Forward-compatible matching: draw command transforms match `Quad`, `Triangles`, and `PushClip` and pass other commands through untouched, keeping merges with stencil mask commands (`ws/visuals`) conflict-free.
- **Transition lifecycle**:
  - Transitions advance on clamped real `dt` (independent of `paused` and `time_scale`), so pausing or setting `time_scale == 0` mid-transition never deadlocks navigation.
  - While unpaused during a transition, queued input is discarded (not deferred) so players cannot double-trigger buttons mid-fade/slide. While paused, `while_paused` listeners still receive input even during a transition so pause menus always remain responsive.
  - Outgoing scene behaviors run `on_exit` when the transition completes (or immediately before `on_enter` if there is no transition, or immediately if interrupted by a newer scene switch).
- **Platform integration**: `run_game` in `web/app.mbt` and `native/app.mbt` now renders via `director.draw_commands()` instead of `director.scene.draw_commands()`.

## 4. `&Behavior` Lifecycle Hooks (`scene/`)

- Added `scene/behavior.mbt` with `pub(open) trait Behavior { on_enter; on_update; on_exit }` (all with default no-op implementations), `BehaviorId`, `Scene::add_behavior`, `NodeRef::add_behavior`, `Scene::remove_behavior`, `Scene::remove_behaviors`, `Scene::behavior_count`, and `Scene::exit`.
- Kept `scene/node.mbt` edits minimal (a private `BehaviorStore` field on `Scene`, teardown call in `Scene::destroy`, and `behaviors.update` at the start of `Scene::update`) without touching `Node`, `scene/node_ref.mbt`, or `scene/draw.mbt`.
- `on_enter` fires immediately when attached to a live node.
- `on_exit` fires while the node's transform/name are still readable: on `remove_behavior`, on `Scene::destroy` (children before parent, guarded against re-entrant destroy), and on `Scene::exit` (invoked by `Director` when a scene is replaced or popped; idempotent).

## 5. Pure `ResolutionPolicy` & `ExactFit` (`math/`, `render/camera.mbt`, `web/`, `native/`, `app/`)

- Added `ResolutionPolicy { ShowAll; NoBorder; FixedWidth; FixedHeight; ExactFit }` and `ViewportFit { scale : Vec2; visible : Size; clip : Size?; viewport_rect : Rect }` with `ResolutionPolicy::fit(design, viewport)` in `math/resolution.mbt`.
- **ExactFit support**: Added `zoom_y : Double` (defaulting to `zoom`) and `Camera2D::with_zoom(Double)` to `@render.Camera2D` in `render/camera.mbt`. All existing `@render.Camera2D(viewport, center?, zoom?)` calls remain 100% source-compatible (note: because `Camera2D` is `pub(all)`, struct update syntax `{ ..cam, zoom }` changes only horizontal zoom — use `cam.with_zoom(z)` for uniform updates), while `ExactFit` passes `zoom=fit.scale.x, zoom_y=fit.scale.y` so `view()`, `screen_to_world()`, and `visible_rect()` all handle non-uniform aspect scaling accurately.
- Added optional `policy? : @math.ResolutionPolicy` to `run_game` in `web/app.mbt`, `native/app.mbt`, `app/app_js.mbt`, and `app/app_native.mbt` (only overrides `director.resolution_policy()` when explicitly passed, preserving any policy pre-configured via `Director::set_resolution_policy`, which itself defaults to `ShowAll`).

## 6. Sub-frame Key Taps (`input/`)

- Both web (`js_listen`) and native (`app_event`) already forward every `KeyDown` and `KeyUp` into `Director::post`.
- Previously, a `KeyDown` + `KeyUp` arriving in the same frame removed the key from `Input.down` before scripts/systems polled `is_down` or `axis`.
- `Input::is_down(k)` now returns `self.down.contains(k) || self.pressed_now.contains(k)`: a key pressed and released within one frame stays `is_down == true` (and contributes to `axis`) until `end_frame()` clears `pressed_now`, after which it is `false` on the next frame. Held keys released on a later frame still turn `false` immediately.

## 7. Files Touched Outside Core Runtime Packages

- `render/camera.mbt` + `render/camera_test.mbt`: added optional `zoom_y` to `Camera2D` to support `ResolutionPolicy::ExactFit` cleanly.
- `scene/behavior.mbt` + `scene/behavior_test.mbt` + minimal hooks in `scene/node.mbt`: added `&Behavior` trait and lifecycle hooks (`scene/draw.mbt` and `scene/node_ref.mbt` untouched).
- `web/app.mbt` (and removed unused `cmp` from `web/moon.pkg`), `native/app.mbt`, `app/app_js.mbt`, `app/app_native.mbt`: wired `Director::draw_commands()` and `ResolutionPolicy` into `run_game`.
