# cocos2d.mbt

An idiomatic 2D game engine written in [MoonBit](https://www.moonbitlang.com/), inspired by cocos2d-x's vocabulary (`Director`, `Scene`, `Node`, `Sprite`, `Action`) and rebuilt around value semantics, generational handles, and deterministic headless testing.

One codebase compiles to **Web (JS & WasmGC via WebGL2 + WebAudio)** and **macOS desktop (sokol + Metal + CoreAudio)**.

## Core Principles

- **Data over objects** — Scene state, immutable `Action[E]` recipes, input events, and `RenderPlan` draw calls are plain structs/enums that can be inspected and snapshot-tested.
- **No pointers between entities** — Cross-references use generational handles (`NodeId`, `Handle[T]`, `Sound`, `Voice`) backed by arenas: cycle-free on native RC, never dangling.
- **The GPU is the last step** — Scenes extract pure `Array[DrawCmd]` batched into a `RenderPlan` (including an ASCII rasterizer for headless golden-frame tests); backends submit in one crossing per frame.
- **Deterministic by default** — Fixed-timestep accumulator with interpolation (`fixed_alpha()`), seeded RNG, game-clock async coroutines, and event-log input.
- **Closed core, open edges** — Engine variants are closed enums; games extend via typed `Store[K, V]` sparse sets, `&Behavior` hooks, `Custom(&Draw)` visuals, and async scripts.

## Packages

All core packages are target-independent and tested on `js`, `native`, and `wasm-gc`:

| Package | Targets | Description |
|---|---|---|
| `math` | all | `Vec2`, `Affine`, `Rect`, `Size`, `Color`, `Transform2D`, pure `ResolutionPolicy` (`ShowAll`, `NoBorder`, `FixedWidth`, `FixedHeight`, `ExactFit`) |
| `arena` | all | Generational `Handle[T]`, `Arena[T]` slot map, `Store[K, V]` sparse set |
| `action` | all | Immutable `Action[E]` recipes (tweens, `Animate`, `Seq`/`Par`/`Repeat`/`Forever`/`Eased`/`Speed`), `Ease`/`Curve` with `invert()`, monotonic + seekable `Runner` |
| `render` | all | `DrawCmd`, `Material`, `Blend`, `Filter`, `StencilState`, `Camera2D`, pure `batch` → `RenderPlan`, `scissor_pixels`, ASCII rasterizer |
| `scene` | all | `Scene` arena, `NodeId`/`NodeRef`, `Visual` (`Empty`, `Sprite`, `NineSlice`, `Solid`, `Custom(&Draw)`), `Mask`, `Parallax`, `&Behavior`, `Actions[E]`, culling & hit-testing |
| `input` | all | `InputEvent`, `Key`, `Priority` (`Early`/`Node`/`Late`), `Outcome` (`Pass`/`Consume`), pointer claim table, polling (`is_down`/`pressed`/`released`/`axis`) |
| `director` | all | `Director[E]` game loop, fixed timestep + `fixed_alpha()`, game-clock async scripts, scene stack (`replace`/`push`/`pop`), pure `DrawCmd` transitions (`Fade`/`CrossFade`/`Slide`) |
| `text` | all | `Font`, BMFont `.fnt` parser, alignment & word-wrap layout, `Label`, `FontFace` |
| `atlas` | all | TexturePacker JSON parser (rotated & trimmed frames), runtime shelf packer (`compose`) with 1-px extrusion |
| `particles` | all | Plain-data `Emitter` with 6 presets (`fire`, `smoke`, `fountain`, `galaxy`, `snow`, `sparkle`), `ParticleSystem` in `World`/`Local`/`Relative` space |
| `tilemap` | all | Tiled JSON (`.tmj` / external `.tsj`), pure Base64/DEFLATE/zlib/gzip inflate, orthogonal/isometric/staggered maps, tile animations, viewport-culled `TileLayerView` |
| `audio` | all | Generational `Sound`/`Voice` handles, `Pcm`, RIFF/WAVE parser & encoder (PCM 8/16/24/32 + IEEE float 32/64 + extensible), deterministic procedural synthesizer |
| `asset` | all | Scoped `Assets` manager (`Scope`, `Load[T]`, `AssetLoader` trait), deduplication, compound atlas/font/tilemap loaders, `Director` `wait` integration |
| `ui` | all | `Button` (normal/pressed/disabled states, clip/mask-aware hit-testing) and `ProgressBar` (4 linear + 2 radial fill modes) |
| `web` | `js`, `wasm-gc` | WebGL2 renderer (with stencil masks & context-loss recovery), WebAudio backend, Canvas system-font atlas, DOM input, `run_game` (`wasm-gc` via `web/host.js` + linear memory) |
| `native` | `native` (macOS) | sokol (`sokol_app` + `sokol_gfx` on Metal), CoreAudio `AudioQueue` + `ExtAudioFile`, CoreText system fonts, ImageIO, `run_game` |
| `app` | `js`, `wasm-gc`, `native` | Target-gated facade: `@app.open`, `@app.open_audio`, `@app.assets`, `@app.run_game`, `@app.fetch_text`, `@app.log` |

## Build, Test, and Run

Requires [MoonBit](https://www.moonbitlang.com/) (`moon` toolchain).

### Run Tests & Type Check

```sh
moon check --target js
moon check --target wasm-gc
moon check --target native

moon test --target js
moon test --target wasm-gc
moon test --target native
```

### Run on Web (Browser)

Build the default JS target and serve the repository root with any static HTTP server:

```sh
moon build --target js
python3 -m http.server 8000
```

Open `http://localhost:8000/examples/index.html` to launch any of the 9 demos.

For the **WasmGC** web backend (requires Chrome 130+, Firefox 134+, or Safari 18.2+ with `wasm:js-string`), build with `moon build --target wasm-gc`, serve the repository root, and append `?wasm` to any demo URL (e.g., `/examples/star_catcher/index.html?wasm`) or click the **WasmGC** pill on its card in `examples/index.html`.

### Run on Desktop (macOS)

Build release executables for all 9 demos:

```sh
moon build --target native --release
```

Run a demo directly from its folder (so relative data files resolve):

```sh
(cd examples/tile_world && ../../_build/native/release/build/examples/tile_world/tile_world.exe)
```

Or package all 9 demos into double-clickable macOS `.app` bundles under `_build/macos/` (with data files copied into `Contents/Resources`):

```sh
moonx examples/make_macos_app.mbtx
# Or package specific demos:
moonx examples/make_macos_app.mbtx star_catcher tile_world widgets
```

## Demos

All 9 demos live in `examples/` and build unchanged for Web and macOS desktop:

| Demo | Path | Showcases |
|---|---|---|
| **Gem Swap** | `examples/gem_swap` | Atlas sprites, one async script per move, cascades & combos, particles, procedural SFX (`M` mute) |
| **Reef** | `examples/reef` | 240-fish boids simulation in a single atlas draw call (live HUD), pointer scare/food, particles |
| **Star Catcher** | `examples/star_catcher` | Game phases as enums, a coroutine per star, input polling, screen shake, procedural SFX (`M` mute) |
| **Tile World** | `examples/tile_world` | Scoped `@app.assets` loading, Tiled JSON map (`world.tmj` + `tiles.png`), animated water, tile collision, viewport culling, fireflies |
| **Particle Lab** | `examples/particle_lab` | 6 emitter presets (`1`–`6`), draggable emitter, `World` vs `Local` space, system-font labels |
| **Fireworks** | `examples/fireworks` | Async scripts on the game clock, additive glow, stacked relative moves, procedural SFX (`M` mute) |
| **Playground** | `examples/web_demo` | Actions & easing, pointer claims, scissor clipping, PNG loading, pause (`P`) & time scale (`1`–`3`) |
| **Scenes & Runtime** | `examples/scenes` | Scene stack (`replace`/`push`/`pop`), `Fade`/`CrossFade`/`Slide` transitions, `&Behavior` lifecycle stats, 60 Hz fixed-step interpolation, live `ResolutionPolicy` cycling |
| **Widgets** | `examples/widgets` | `NineSlice` panels, `ui::Button`, linear & radial `ui::ProgressBar`, stencil masks (`alpha_threshold` & `inverted`), `Action::Animate`, `Parallax` |

## Documentation

- [DESIGN.md](DESIGN.md) — Architecture, design rationale, package internals, and milestone history.
- [docs/porting-linux-windows.md](docs/porting-linux-windows.md) — Inventory of macOS-specific native code and step-by-step Linux (`SOKOL_GLCORE`) / Windows (`SOKOL_D3D11`) porting blueprint.

## License

MIT (see `moon.mod`). Vendored sokol headers in `native/sokol/` are under the zlib/libpng license (see `native/sokol/LICENSE.md`).
