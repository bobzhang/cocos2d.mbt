# Content Workstream Notes (`asset/`, `tilemap/`, `scene/` culling, `examples/tile_world/`)

## 1. `asset/` Package

### Design

- **Backend-generic loader (`AssetLoader` trait):**
  `Assets` holds a `&AssetLoader` trait object (no generic `[L]` parameter on `Assets`), exposing three primitives:
  - `load_text(path, on_done, on_err)`
  - `load_texture(path, on_done, on_err)`
  - `destroy_texture(handle)`
  Implementations may invoke callbacks synchronously (`NativeGpu`) or asynchronously (`WebGpu`). `app/assets_js.mbt` and `app/assets_native.mbt` wrap `WebGpu` / `NativeGpu` in `GpuLoader` (respecting MoonBit's orphan rule) and expose `@app.assets(gpu) -> @asset.Assets`. On load failure, both wrappers free the placeholder texture handle immediately so failed loads never leak GPU slots.
- **Named scopes with monotonic IDs:**
  `assets.scope("level_1")` returns the currently active scope with that name, or allocates a fresh `Scope` with a new monotonic `id`. Re-creating `"level_1"` after unloading it produces a distinct `Scope` handle, so duplicate/stale `unload(old_scope)` calls are safe no-ops.
- **Deduplication and shared-scope lifetimes:**
  - Paths are normalized (`normalize_path`: `\` → `/`, collapses `.` and `..`), so `"./hero.png"` and `"hero.png"` share one cache entry.
  - Concurrent loads of the same path join the existing in-flight entry; the backend loader is called once.
  - Each cached entry tracks the set of active scope IDs retaining it. Compound entries (`load_atlas`, `load_font`, `load_tilemap`) also track their sub-resource keys (`dep_texts`, `dep_textures`) and propagate scope retention both when a new scope attaches to an existing/in-flight compound load and when sub-resources are discovered after parsing.
  - `unload(scope)` removes `scope.id` from every entry. A resource is evicted (and GPU textures destroyed via `destroy_texture`) only when **all** retaining scopes have been unloaded.
  - If all scopes retaining an in-flight texture are unloaded before the backend callback arrives, the entry is marked cancelled and the callback immediately calls `destroy_texture(handle)` on arrival — zero GPU leaks.
  - Failed loads are evicted from the cache so subsequent requests can retry.
- **Progress, errors, and Director scripts:**
  - `Assets::progress(scope)` returns `0.0..=1.0` (compound loads contribute step-level progress as their descriptor and sub-assets finish). `Assets::ready(scope)` is `true` once every load in `scope` has settled.
  - `AssetError` is `pub(all) suberror` with `NotFound`, `Decode`, `InvalidAtlas`, `InvalidFont`, `InvalidTilemap`, `Unloaded`.
  - `Load::wait(director)` and `Assets::wait_scope(director, scope)` suspend a `@director.Director` script via `director.wait_until(...)` (returning immediately without waiting a frame if already settled, e.g. on synchronous native loads). Unloading a scope fails pending `Load`s in that scope with `Unloaded`, waking waiting scripts cleanly.
- **Procedural textures in scopes:**
  `Assets::register_texture(path, handle, size, scope~, owned~)` lets games place procedurally generated textures under scope management and optionally satisfy `load_texture` / `load_tilemap` lookups without hitting disk/HTTP.

### Adding Sound Loading After `audio/` Lands

Once the `audio/` package (`Sound` handle type, WebAudio / CoreAudio backends, and `@app.Audio`) merges into `main`, sound loading plugs into `asset/` with the same pattern used for textures:

1. **Extend or pair the loader trait** (prefer a separate optional `AudioLoader` trait or optional field on `Assets` so headless / graphics-only callers don't need an audio device):
   ```moonbit
   pub(open) trait AudioLoader {
     fn load_sound(
       Self,
       String,
       (@arena.Handle[@audio.Sound]) -> Unit,
       (AssetError) -> Unit,
     ) -> Unit
     fn destroy_sound(Self, @arena.Handle[@audio.Sound]) -> Unit
   }
   ```
   Pass `audio? : &AudioLoader` to `Assets::new(loader, audio?)` (or `Assets::set_audio_loader`).
2. **Add `SoundAsset` and error variant (if desired):**
   - `pub(all) struct SoundAsset { handle : @arena.Handle[@audio.Sound] }` (plus duration/sample metadata if `@audio.Sound` exposes it).
   - Reuse `AssetError::NotFound(path~)` / `AssetError::Decode(path~, reason~)` (or add `InvalidAudio(path~ : String, reason~ : String)`).
3. **Add a `sounds : Map[String, SoundEntry]` cache in `Assets`:**
   - Mirror `TextureEntry` / `acquire_texture` verbatim:
     - Normalize path, deduplicate concurrent loads, retain across multiple scopes.
     - In `Assets::unload(scope)`, drop `scope.id` from each `SoundEntry`; when `scopes.is_empty()`, mark cancelled and call `audio_loader.destroy_sound(handle)` (or free on callback arrival if still in flight).
   - Expose `Assets::load_sound(path, scope~) -> Load[SoundAsset]`, `Assets::sound(path) -> SoundAsset?`, and `Assets::register_sound(path, handle, scope~, owned~)` (for synthesized `@common` SFX presets).
4. **Wire up in `app/assets_js.mbt` and `app/assets_native.mbt`:**
   - Implement `@asset.AudioLoader` for an `AudioBridge` wrapping `@app.Audio` (`audio.load_sound(path, on_ready=..., on_error=...)` and `audio.destroy_sound(h)` — adding `destroy_sound` on `@web.WebAudio` / `@native.NativeAudio` if not already present).
   - Update `@app.assets(gpu, audio?)` so games pass `audio` when they want managed sound loading.

---

## 2. `scene/` Viewport Culling Plumbing

- Added `priv visible : @math.Rect?` to `DrawContext` (`scene/visual.mbt`) with:
  - `DrawContext::visible() -> @math.Rect?` (world-space visible rectangle, intersected with any enclosing `clip`).
  - `DrawContext::visible_local() -> @math.Rect?` (inverse-transformed bounding box in node-local space).
- `Scene::draw_commands(self, visible? : @math.Rect)` takes an optional visible rect (backwards-compatible) and `Scene::render(self, camera, clear~)` passes `visible=camera.visible_rect()`.
- **Note for `runtime` integration:** `web/app.mbt` and `native/app.mbt` (owned by the `runtime` workstream) currently build commands via `director.scene.draw_commands()` inside `run_game`. Passing `visible=area` (or switching to `Director::draw_commands` passing the camera/design visible rect) enables viewport culling in `run_game` as well as in `Scene::render` / `Director::render`.

---

## 3. `tilemap/` Upgrades

- **Viewport culling (`tilemap/view.mbt`):**
  `TileLayerView::draw` reads `ctx.visible_local()` and computes tight `(c0..=c1, r0..=r1)` cell index bounds for orthogonal, isometric, and staggered maps, expanded by the maximum tileset overhang (`ts.tile_size - map.tile_size`) so tall or wide tiles anchored outside the viewport still draw when their top/right edge enters the screen.
- **Base64 + DEFLATE / zlib / gzip (`tilemap/inflate.mbt`):**
  Pure MoonBit, target-independent implementation of RFC 4648 Base64 (whitespace-tolerant), RFC 1951 DEFLATE (stored, fixed Huffman, dynamic Huffman, overlapping LZ77 back-references), RFC 1950 zlib (header + Adler-32 check), and RFC 1952 gzip (header flags `FEXTRA`/`FNAME`/`FCOMMENT`/`FHCRC` + CRC-32 + ISIZE check), with a max output byte cap matching `width * height * 4` for tile layers. Verified against standard test vectors in `tilemap/inflate_wbtest.mbt`.
- **External `.tsj` tilesets (`tilemap/tiled.mbt`):**
  - `parse_tileset(src, first_gid~)` parses standalone `.tsj` files.
  - `external_tilesets(map_src)` extracts referenced `"source"` paths so `Assets::load_tilemap` can fetch them concurrently.
  - `parse_tiled(src, tilesets?)` resolves external `.tsj` entries and normalizes each external tileset's `"image"` path relative to its `.tsj` directory (matching Tiled's convention). `.tsx` (XML) references are rejected with a clear message suggesting JSON `.tsj`.
- **Tiled tile animations (`tilemap/map.mbt`, `tilemap/view.mbt`):**
  - Parsed `"animation": [{"tileid": ..., "duration": ...}]` into `Tileset.animations : Map[Int32, Array[TileFrame]]` (`duration` in seconds).
  - `Tileset::animated_tile(tile_id, time)` resolves the active frame modulo total cycle duration.
  - `TileLayerView` implements `@scene.Draw::animated()` (returning `true` only when at least one tileset defines animations, so static maps have zero per-frame update overhead) and `@scene.Draw::update(ctx)` advancing its animation clock.
- **Isometric and Staggered maps (`tilemap/map.mbt`, `tilemap/view.mbt`):**
  - Added `Orientation` (`Orthogonal`, `Isometric`, `Staggered(axis~, index~)`), `StaggerAxis` (`X`, `Y`), and `StaggerIndex` (`Odd`, `Even`).
  - Full rectangular (`width != height`) isometric `pixel_size`, `cell_rect`, exact diamond `cell_at`, isometric `object_pos`, back-to-front draw order, and viewport culling.
  - Full staggered (`staggeraxis` `"x"` / `"y"`, `staggerindex` `"odd"` / `"even"`) `pixel_size`, `cell_rect`, exact diamond `cell_at`, painter's order (for `X`-stagger, non-staggered columns draw before staggered columns per row), and viewport culling.

---

## 4. `examples/tile_world/` Migration

- Replaced inline procedural `tiles.mbt` with a deterministic 162×18 `examples/tile_world/tiles.png` (9 extruded 16×16 tiles, including a second water-ripple frame at tile 8) and updated `gen_map.mbtx` + `world.tmj` with the animated water tile.
- `examples/tile_world/main.mbt` now creates `@app.assets(gpu)`, registers the procedural sprite textures in a `"sprites"` scope, loads `"world.tmj"` (and `"tiles.png"`) into an `"island"` scope via `assets.load_tilemap("world.tmj", scope=island)`, and awaits it inside a `@director.Director` script using `map_load.wait(d)`.
