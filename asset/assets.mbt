///|
priv struct Waiter[T] {
  scope_id : Int32
  on_done : (T) -> Unit
  on_err : (AssetError) -> Unit
}

///|
priv enum EntryState[T] {
  Loading(Array[Waiter[T]])
  Loaded(T)
}

///|
priv struct TextEntry {
  mut state : EntryState[String]
  scopes : Map[Int32, Unit]
  mut cancelled : Bool
}

///|
priv struct TextureEntry {
  mut state : EntryState[TextureAsset]
  scopes : Map[Int32, Unit]
  owned : Bool
  mut cancelled : Bool
}

///|
priv struct CompoundEntry[T] {
  mut state : EntryState[T]
  scopes : Map[Int32, Unit]
  dep_texts : Array[String]
  dep_textures : Array[String]
  mut total_steps : Int32
  mut done_steps : Int32
  mut cancelled : Bool
}

///|
priv struct TrackedLoad {
  is_done : () -> Bool
  progress : () -> Double
  error : () -> AssetError?
  fail_unloaded : () -> Unit
}

///|
priv struct ScopeRecord {
  scope : Scope
  loads : Array[TrackedLoad]
}

///|
/// Scoped, deduplicating asset manager. Backed by any `&AssetLoader`
/// (`WebGpu`, `NativeGpu`, or a fake loader in tests).
pub struct Assets {
  priv loader : &AssetLoader
  priv mut next_scope : Int32
  priv scopes_by_id : Map[Int32, ScopeRecord]
  priv scopes_by_name : Map[String, Int32]
  priv texts : Map[String, TextEntry]
  priv textures : Map[String, TextureEntry]
  priv atlases : Map[String, CompoundEntry[AtlasAsset]]
  priv fonts : Map[String, CompoundEntry[FontAsset]]
  priv tilemaps : Map[String, CompoundEntry[TileMapAsset]]
}

///|
pub fn Assets::new(loader : &AssetLoader) -> Assets {
  {
    loader,
    next_scope: 1,
    scopes_by_id: Map([]),
    scopes_by_name: Map([]),
    texts: Map([]),
    textures: Map([]),
    atlases: Map([]),
    fonts: Map([]),
    tilemaps: Map([]),
  }
}

///|
/// Return the active scope named `name`, creating a new one if none is active.
/// Calling `scope("level_1")` again after unloading `"level_1"` creates a fresh
/// scope with a new id so stale handles cannot unload it.
pub fn Assets::scope(self : Assets, name : String) -> Scope {
  if self.scopes_by_name.get(name) is Some(id) &&
    self.scopes_by_id.get(id) is Some(rec) {
    return rec.scope
  }
  let id = self.next_scope
  self.next_scope += 1
  let scope : Scope = { id, name, }
  self.scopes_by_id[id] = { scope, loads: [], }
  self.scopes_by_name[name] = id
  scope
}

///|
pub fn Assets::is_active(self : Assets, scope : Scope) -> Bool {
  self.scopes_by_id.contains(scope.id)
}

///|
pub fn Assets::active_scopes(self : Assets) -> Array[String] {
  let out = []
  for _, rec in self.scopes_by_id {
    out.push(rec.scope.name)
  }
  out
}

///|
/// Loading progress for `scope` in `0.0..=1.0`. An active scope with no loads
/// reports `1.0`; an unloaded scope reports `0.0`.
pub fn Assets::progress(self : Assets, scope : Scope) -> Double {
  guard self.scopes_by_id.get(scope.id) is Some(rec) else { return 0.0 }
  if rec.loads.is_empty() {
    return 1.0
  }
  let mut sum = 0.0
  for item in rec.loads {
    sum += (item.progress)()
  }
  (sum / rec.loads.length().to_double()).clamp(min=0.0, max=1.0)
}

///|
/// Whether every load started in `scope` has finished (ready or failed).
/// Returns `false` if `scope` has been unloaded.
pub fn Assets::ready(self : Assets, scope : Scope) -> Bool {
  guard self.scopes_by_id.get(scope.id) is Some(rec) else { return false }
  rec.loads.iter().all(item => (item.is_done)())
}

///|
/// All errors recorded by loads in `scope`.
pub fn Assets::errors(self : Assets, scope : Scope) -> Array[AssetError] {
  guard self.scopes_by_id.get(scope.id) is Some(rec) else { return [] }
  let out = []
  for item in rec.loads {
    if (item.error)() is Some(e) {
      out.push(e)
    }
  }
  out
}

///|
/// The first error recorded by any load in `scope`, if any.
pub fn Assets::first_error(self : Assets, scope : Scope) -> AssetError? {
  guard self.scopes_by_id.get(scope.id) is Some(rec) else { return None }
  for item in rec.loads {
    if (item.error)() is Some(e) {
      return Some(e)
    }
  }
  None
}

///|
/// Suspend the calling `@director.Director` script until every load in `scope`
/// settles. Raises the first `AssetError` if any load in `scope` failed.
pub async fn[E] Assets::wait_scope(
  self : Assets,
  director : @director.Director[E],
  scope : Scope,
) -> Unit {
  if !self.ready(scope) {
    director.wait_until(() => self.ready(scope) || !self.is_active(scope))
  }
  if !self.is_active(scope) {
    raise Unloaded(path=scope.name)
  }
  if self.first_error(scope) is Some(err) {
    raise err
  }
}

///|
fn[T] Assets::track(self : Assets, scope : Scope, load : Load[T]) -> Unit {
  if self.scopes_by_id.get(scope.id) is Some(rec) {
    rec.loads.push({
      is_done: () => load.is_done(),
      progress: () => (load.progress_fn)(),
      error: () => load.error(),
      fail_unloaded: () => load.reject(Unloaded(path=load.path)),
    })
  }
}

///|
fn[T] release_compound_map(
  cache : Map[String, CompoundEntry[T]],
  scope_id : Int32,
) -> Unit {
  let drop : Array[String] = []
  for path, entry in cache {
    entry.scopes.remove(scope_id)
    if entry.scopes.is_empty() {
      entry.cancelled = true
      drop.push(path)
    }
  }
  for path in drop {
    cache.remove(path)
  }
}

///|
/// Unload `scope`. Any resource still retained by another active scope stays
/// alive; resources that belonged only to `scope` are evicted and their GPU
/// textures destroyed (including in-flight textures when their callbacks arrive).
pub fn Assets::unload(self : Assets, scope : Scope) -> Unit {
  guard self.scopes_by_id.get(scope.id) is Some(rec) else { return }
  self.scopes_by_id.remove(scope.id)
  if self.scopes_by_name.get(scope.name) == Some(scope.id) {
    self.scopes_by_name.remove(scope.name)
  }
  // Fail any still-pending Load handles belonging to this scope so scripts
  // waiting on them wake up with `Unloaded`.
  for item in rec.loads {
    (item.fail_unloaded)()
  }
  // Release compound caches.
  release_compound_map(self.atlases, scope.id)
  release_compound_map(self.fonts, scope.id)
  release_compound_map(self.tilemaps, scope.id)
  // Release text cache.
  let drop_texts : Array[String] = []
  for path, entry in self.texts {
    entry.scopes.remove(scope.id)
    if entry.scopes.is_empty() {
      entry.cancelled = true
      drop_texts.push(path)
    }
  }
  for path in drop_texts {
    self.texts.remove(path)
  }
  // Release texture cache and destroy GPU textures no longer referenced.
  let drop_textures : Array[String] = []
  for path, entry in self.textures {
    entry.scopes.remove(scope.id)
    if entry.scopes.is_empty() {
      entry.cancelled = true
      if entry.state is Loaded(tex) && entry.owned {
        self.loader.destroy_texture(tex.handle)
      }
      drop_textures.push(path)
    }
  }
  for path in drop_textures {
    self.textures.remove(path)
  }
}

///|
/// Register a procedurally created texture under `path` in `scope`. Subsequent
/// `load_texture` / `load_atlas` / `load_tilemap` calls for `path` reuse it,
/// and unloading all scopes that retain it destroys the handle if `owned` is
/// `true`.
pub fn Assets::register_texture(
  self : Assets,
  path : String,
  handle : @arena.Handle[@render.Texture],
  size : @math.Size,
  scope~ : Scope,
  owned~ : Bool = true,
) -> TextureAsset {
  let norm = normalize_path(path)
  let tex : TextureAsset = { handle, size, }
  if !self.is_active(scope) {
    return tex
  }
  let scopes : Map[Int32, Unit] = Map([])
  scopes[scope.id] = ()
  let mut pending_waiters : Array[Waiter[TextureAsset]] = []
  match self.textures.get(norm) {
    Some(existing) => {
      // If a previous entry was already loaded and owned, don't leak it.
      match existing.state {
        Loaded(old) =>
          if existing.owned && old.handle != handle {
            self.loader.destroy_texture(old.handle)
          }
        Loading(ws) => {
          existing.cancelled = true
          pending_waiters = ws
        }
      }
      for sid, _ in existing.scopes {
        scopes[sid] = ()
      }
    }
    None => ()
  }
  self.textures[norm] = { state: Loaded(tex), scopes, owned, cancelled: false, }
  for w in pending_waiters {
    if w.scope_id < 0 || self.scopes_by_id.contains(w.scope_id) {
      (w.on_done)(tex)
    }
  }
  tex
}

///|
/// Internal deduplicated text loader retaining `path` for all `scope_ids`.
fn Assets::acquire_text(
  self : Assets,
  raw_path : String,
  scope_ids : Array[Int32],
  owner_scope_id : Int32,
  on_done : (String) -> Unit,
  on_err : (AssetError) -> Unit,
) -> Unit {
  let path = normalize_path(raw_path)
  match self.texts.get(path) {
    Some(entry) => {
      for sid in scope_ids {
        entry.scopes[sid] = ()
      }
      match entry.state {
        Loaded(src) => on_done(src)
        Loading(waiters) =>
          waiters.push({ scope_id: owner_scope_id, on_done, on_err, })
      }
    }
    None => {
      let scopes : Map[Int32, Unit] = Map([])
      for sid in scope_ids {
        scopes[sid] = ()
      }
      let waiters : Array[Waiter[String]] = [
        { scope_id: owner_scope_id, on_done, on_err, },
      ]
      let entry : TextEntry = {
        state: Loading(waiters),
        scopes,
        cancelled: false,
      }
      self.texts[path] = entry
      self.loader.load_text(
        path,
        src => {
          if entry.cancelled || entry.scopes.is_empty() {
            return
          }
          entry.state = Loaded(src)
          for w in waiters {
            if w.scope_id < 0 || self.scopes_by_id.contains(w.scope_id) {
              (w.on_done)(src)
            }
          }
        },
        err => {
          if entry.cancelled {
            return
          }
          // Evict failed entries so a later attempt can retry.
          self.texts.remove(path)
          for w in waiters {
            if w.scope_id < 0 || self.scopes_by_id.contains(w.scope_id) {
              (w.on_err)(err)
            }
          }
        },
      )
    }
  }
}

///|
/// Internal deduplicated texture loader retaining `path` for all `scope_ids`.
fn Assets::acquire_texture(
  self : Assets,
  raw_path : String,
  scope_ids : Array[Int32],
  owner_scope_id : Int32,
  on_done : (TextureAsset) -> Unit,
  on_err : (AssetError) -> Unit,
) -> Unit {
  let path = normalize_path(raw_path)
  match self.textures.get(path) {
    Some(entry) => {
      for sid in scope_ids {
        entry.scopes[sid] = ()
      }
      match entry.state {
        Loaded(tex) => on_done(tex)
        Loading(waiters) =>
          waiters.push({ scope_id: owner_scope_id, on_done, on_err, })
      }
    }
    None => {
      let scopes : Map[Int32, Unit] = Map([])
      for sid in scope_ids {
        scopes[sid] = ()
      }
      let waiters : Array[Waiter[TextureAsset]] = [
        { scope_id: owner_scope_id, on_done, on_err, },
      ]
      let entry : TextureEntry = {
        state: Loading(waiters),
        scopes,
        owned: true,
        cancelled: false,
      }
      self.textures[path] = entry
      self.loader.load_texture(
        path,
        (handle, info) => {
          if entry.cancelled || entry.scopes.is_empty() {
            // Every scope retaining this texture was unloaded while it was in
            // flight: free the GPU handle immediately so it never leaks.
            self.loader.destroy_texture(handle)
            return
          }
          let tex : TextureAsset = {
            handle,
            size: @math.Size(info.width.to_double(), info.height.to_double()),
          }
          entry.state = Loaded(tex)
          for w in waiters {
            if w.scope_id < 0 || self.scopes_by_id.contains(w.scope_id) {
              (w.on_done)(tex)
            }
          }
        },
        err => {
          if entry.cancelled {
            return
          }
          self.textures.remove(path)
          for w in waiters {
            if w.scope_id < 0 || self.scopes_by_id.contains(w.scope_id) {
              (w.on_err)(err)
            }
          }
        },
      )
    }
  }
}

///|
fn[T] Assets::retain_compound_deps(
  self : Assets,
  entry : CompoundEntry[T],
  scope_id : Int32,
) -> Unit {
  for p in entry.dep_texts {
    if self.texts.get(p) is Some(te) {
      te.scopes[scope_id] = ()
    }
  }
  for p in entry.dep_textures {
    if self.textures.get(p) is Some(te) {
      te.scopes[scope_id] = ()
    }
  }
}

///|
fn[T] compound_scope_ids(entry : CompoundEntry[T]) -> Array[Int32] {
  let out = []
  for sid, _ in entry.scopes {
    out.push(sid)
  }
  out
}

///|
fn[T] compound_progress(entry : CompoundEntry[T], load : Load[T]) -> Double {
  if load.is_done() {
    return 1.0
  }
  if entry.total_steps <= 0 {
    return 0.0
  }
  let p = entry.done_steps.to_double() / entry.total_steps.to_double()
  p.clamp(min=0.0, max=0.99)
}

///|
/// Load a UTF-8 text file into `scope` (deduplicated across concurrent calls
/// and retained until every scope referencing it is unloaded).
pub fn Assets::load_text(
  self : Assets,
  path : String,
  scope~ : Scope,
) -> Load[String] {
  let norm = normalize_path(path)
  if !self.is_active(scope) {
    return Load::failed_now(norm, Unloaded(path=norm))
  }
  let load : Load[String] = Load::pending(norm)
  self.track(scope, load)
  self.acquire_text(norm, [scope.id], scope.id, src => load.resolve(src), err => {
    load.reject(err)
  })
  load
}

///|
/// Load a texture image (PNG, JPEG, …) into `scope`.
pub fn Assets::load_texture(
  self : Assets,
  path : String,
  scope~ : Scope,
) -> Load[TextureAsset] {
  let norm = normalize_path(path)
  if !self.is_active(scope) {
    return Load::failed_now(norm, Unloaded(path=norm))
  }
  let load : Load[TextureAsset] = Load::pending(norm)
  self.track(scope, load)
  self.acquire_texture(norm, [scope.id], scope.id, tex => load.resolve(tex), err => {
    load.reject(err)
  })
  load
}

///|
/// Load a TexturePacker JSON atlas together with its backing texture image.
pub fn Assets::load_atlas(
  self : Assets,
  path : String,
  scope~ : Scope,
) -> Load[AtlasAsset] {
  let norm = normalize_path(path)
  if !self.is_active(scope) {
    return Load::failed_now(norm, Unloaded(path=norm))
  }
  match self.atlases.get(norm) {
    Some(entry) => {
      entry.scopes[scope.id] = ()
      self.retain_compound_deps(entry, scope.id)
      match entry.state {
        Loaded(a) => {
          let load = Load::ready_now(norm, a)
          self.track(scope, load)
          load
        }
        Loading(waiters) => {
          let load_ref : Ref[Load[AtlasAsset]?] = Ref(None)
          let load : Load[AtlasAsset] = Load::pending(norm, progress_fn=() => {
            match load_ref.val {
              Some(l) => compound_progress(entry, l)
              None => 0.0
            }
          })
          load_ref.val = Some(load)
          self.track(scope, load)
          waiters.push({
            scope_id: scope.id,
            on_done: a => load.resolve(a),
            on_err: e => load.reject(e),
          })
          load
        }
      }
    }
    None => {
      let scopes : Map[Int32, Unit] = Map([])
      scopes[scope.id] = ()
      let waiters : Array[Waiter[AtlasAsset]] = []
      let entry : CompoundEntry[AtlasAsset] = {
        state: Loading(waiters),
        scopes,
        dep_texts: [norm],
        dep_textures: [],
        total_steps: 2,
        done_steps: 0,
        cancelled: false,
      }
      let load_ref : Ref[Load[AtlasAsset]?] = Ref(None)
      let load : Load[AtlasAsset] = Load::pending(norm, progress_fn=() => {
        match load_ref.val {
          Some(l) => compound_progress(entry, l)
          None => 0.0
        }
      })
      load_ref.val = Some(load)
      waiters.push({
        scope_id: scope.id,
        on_done: a => load.resolve(a),
        on_err: e => load.reject(e),
      })
      self.atlases[norm] = entry
      self.track(scope, load)
      let fail_entry = (err : AssetError) => {
        if entry.cancelled {
          return
        }
        self.atlases.remove(norm)
        for w in waiters {
          if self.scopes_by_id.contains(w.scope_id) {
            (w.on_err)(err)
          }
        }
      }
      self.acquire_text(
        norm,
        compound_scope_ids(entry),
        -1,
        src => {
          if entry.cancelled || entry.scopes.is_empty() {
            return
          }
          entry.done_steps += 1
          let atlas = @atlas.parse_texturepacker(src) catch {
            err => {
              fail_entry(InvalidAtlas(path=norm, reason="\{err}"))
              return
            }
          }
          if atlas.image.is_empty() {
            fail_entry(InvalidAtlas(path=norm, reason="meta.image is missing"))
            return
          }
          let img_path = resolve_path(norm, atlas.image)
          entry.dep_textures.push(img_path)
          self.acquire_texture(
            img_path,
            compound_scope_ids(entry),
            -1,
            texture => {
              if entry.cancelled || entry.scopes.is_empty() {
                return
              }
              entry.done_steps += 1
              let asset : AtlasAsset = { atlas, texture, }
              entry.state = Loaded(asset)
              for w in waiters {
                if self.scopes_by_id.contains(w.scope_id) {
                  (w.on_done)(asset)
                }
              }
            },
            err => fail_entry(err),
          )
        },
        err => fail_entry(err),
      )
      load
    }
  }
}

///|
/// Load a BMFont `.fnt` descriptor and all of its page textures.
pub fn Assets::load_font(
  self : Assets,
  path : String,
  scope~ : Scope,
) -> Load[FontAsset] {
  let norm = normalize_path(path)
  if !self.is_active(scope) {
    return Load::failed_now(norm, Unloaded(path=norm))
  }
  match self.fonts.get(norm) {
    Some(entry) => {
      entry.scopes[scope.id] = ()
      self.retain_compound_deps(entry, scope.id)
      match entry.state {
        Loaded(f) => {
          let load = Load::ready_now(norm, f)
          self.track(scope, load)
          load
        }
        Loading(waiters) => {
          let load_ref : Ref[Load[FontAsset]?] = Ref(None)
          let load : Load[FontAsset] = Load::pending(norm, progress_fn=() => {
            match load_ref.val {
              Some(l) => compound_progress(entry, l)
              None => 0.0
            }
          })
          load_ref.val = Some(load)
          self.track(scope, load)
          waiters.push({
            scope_id: scope.id,
            on_done: f => load.resolve(f),
            on_err: e => load.reject(e),
          })
          load
        }
      }
    }
    None => {
      let scopes : Map[Int32, Unit] = Map([])
      scopes[scope.id] = ()
      let waiters : Array[Waiter[FontAsset]] = []
      let entry : CompoundEntry[FontAsset] = {
        state: Loading(waiters),
        scopes,
        dep_texts: [norm],
        dep_textures: [],
        total_steps: 2,
        done_steps: 0,
        cancelled: false,
      }
      let load_ref : Ref[Load[FontAsset]?] = Ref(None)
      let load : Load[FontAsset] = Load::pending(norm, progress_fn=() => {
        match load_ref.val {
          Some(l) => compound_progress(entry, l)
          None => 0.0
        }
      })
      load_ref.val = Some(load)
      waiters.push({
        scope_id: scope.id,
        on_done: f => load.resolve(f),
        on_err: e => load.reject(e),
      })
      self.fonts[norm] = entry
      self.track(scope, load)
      let failed = Ref(false)
      let fail_entry = (err : AssetError) => {
        if entry.cancelled || failed.val {
          return
        }
        failed.val = true
        self.fonts.remove(norm)
        for w in waiters {
          if self.scopes_by_id.contains(w.scope_id) {
            (w.on_err)(err)
          }
        }
      }
      self.acquire_text(
        norm,
        compound_scope_ids(entry),
        -1,
        src => {
          if entry.cancelled || entry.scopes.is_empty() || failed.val {
            return
          }
          entry.done_steps += 1
          let font = @text.parse_bmfont(src) catch {
            err => {
              fail_entry(InvalidFont(path=norm, reason="\{err}"))
              return
            }
          }
          if font.pages.is_empty() {
            fail_entry(
              InvalidFont(path=norm, reason="font has no page entries"),
            )
            return
          }
          let page_paths : Array[String] = []
          for i, file in font.pages {
            if file.is_empty() {
              fail_entry(
                InvalidFont(path=norm, reason="page \{i} has no image file"),
              )
              return
            }
            let p = resolve_path(norm, file)
            page_paths.push(p)
            entry.dep_textures.push(p)
          }
          entry.total_steps = 1 + page_paths.length()
          let slots : Array[TextureAsset?] = Array::make(
            page_paths.length(),
            None,
          )
          let remaining = Ref(page_paths.length())
          let sids = compound_scope_ids(entry)
          for idx, page_path in page_paths {
            self.acquire_texture(
              page_path,
              sids,
              -1,
              tex => {
                if entry.cancelled || entry.scopes.is_empty() || failed.val {
                  return
                }
                slots[idx] = Some(tex)
                entry.done_steps += 1
                remaining.val -= 1
                if remaining.val == 0 {
                  let pages = slots.map(s => s.unwrap())
                  let asset : FontAsset = { font, pages, }
                  entry.state = Loaded(asset)
                  for w in waiters {
                    if self.scopes_by_id.contains(w.scope_id) {
                      (w.on_done)(asset)
                    }
                  }
                }
              },
              err => fail_entry(err),
            )
          }
        },
        err => fail_entry(err),
      )
      load
    }
  }
}

///|
/// Load a Tiled JSON map (`.tmj`), any referenced external `.tsj` tilesets,
/// and all tileset images into `scope`.
pub fn Assets::load_tilemap(
  self : Assets,
  path : String,
  scope~ : Scope,
) -> Load[TileMapAsset] {
  let norm = normalize_path(path)
  if !self.is_active(scope) {
    return Load::failed_now(norm, Unloaded(path=norm))
  }
  match self.tilemaps.get(norm) {
    Some(entry) => {
      entry.scopes[scope.id] = ()
      self.retain_compound_deps(entry, scope.id)
      match entry.state {
        Loaded(m) => {
          let load = Load::ready_now(norm, m)
          self.track(scope, load)
          load
        }
        Loading(waiters) => {
          let load_ref : Ref[Load[TileMapAsset]?] = Ref(None)
          let load : Load[TileMapAsset] = Load::pending(norm, progress_fn=() => {
            match load_ref.val {
              Some(l) => compound_progress(entry, l)
              None => 0.0
            }
          })
          load_ref.val = Some(load)
          self.track(scope, load)
          waiters.push({
            scope_id: scope.id,
            on_done: m => load.resolve(m),
            on_err: e => load.reject(e),
          })
          load
        }
      }
    }
    None => {
      let scopes : Map[Int32, Unit] = Map([])
      scopes[scope.id] = ()
      let waiters : Array[Waiter[TileMapAsset]] = []
      let entry : CompoundEntry[TileMapAsset] = {
        state: Loading(waiters),
        scopes,
        dep_texts: [norm],
        dep_textures: [],
        total_steps: 2,
        done_steps: 0,
        cancelled: false,
      }
      let load_ref : Ref[Load[TileMapAsset]?] = Ref(None)
      let load : Load[TileMapAsset] = Load::pending(norm, progress_fn=() => {
        match load_ref.val {
          Some(l) => compound_progress(entry, l)
          None => 0.0
        }
      })
      load_ref.val = Some(load)
      waiters.push({
        scope_id: scope.id,
        on_done: m => load.resolve(m),
        on_err: e => load.reject(e),
      })
      self.tilemaps[norm] = entry
      self.track(scope, load)
      let failed = Ref(false)
      let fail_entry = (err : AssetError) => {
        if entry.cancelled || failed.val {
          return
        }
        failed.val = true
        self.tilemaps.remove(norm)
        for w in waiters {
          if self.scopes_by_id.contains(w.scope_id) {
            (w.on_err)(err)
          }
        }
      }
      let finish_map = (map : @tilemap.TileMap, textures : Array[TextureAsset]) => {
        if entry.cancelled || entry.scopes.is_empty() || failed.val {
          return
        }
        let asset : TileMapAsset = { map, textures, }
        entry.state = Loaded(asset)
        for w in waiters {
          if self.scopes_by_id.contains(w.scope_id) {
            (w.on_done)(asset)
          }
        }
      }
      let load_tileset_images = (
        map_src : String,
        tsj_map : Map[String, String],
      ) => {
        if entry.cancelled || entry.scopes.is_empty() || failed.val {
          return
        }
        let map = @tilemap.parse_tiled(map_src, tilesets=tsj_map) catch {
          err => {
            fail_entry(InvalidTilemap(path=norm, reason="\{err}"))
            return
          }
        }
        if map.tilesets.is_empty() {
          finish_map(map, [])
          return
        }
        let img_paths : Array[String] = []
        for ts in map.tilesets {
          if ts.image.is_empty() {
            fail_entry(
              InvalidTilemap(
                path=norm,
                reason="tileset \"\{ts.name}\" has no image",
              ),
            )
            return
          }
          let p = resolve_path(norm, ts.image)
          img_paths.push(p)
          entry.dep_textures.push(p)
        }
        entry.total_steps = entry.done_steps + img_paths.length()
        let slots : Array[TextureAsset?] = Array::make(img_paths.length(), None)
        let remaining = Ref(img_paths.length())
        let sids = compound_scope_ids(entry)
        for idx, img_path in img_paths {
          self.acquire_texture(
            img_path,
            sids,
            -1,
            tex => {
              if entry.cancelled || entry.scopes.is_empty() || failed.val {
                return
              }
              slots[idx] = Some(tex)
              entry.done_steps += 1
              remaining.val -= 1
              if remaining.val == 0 {
                finish_map(map, slots.map(s => s.unwrap()))
              }
            },
            err => fail_entry(err),
          )
        }
      }
      self.acquire_text(
        norm,
        compound_scope_ids(entry),
        -1,
        map_src => {
          if entry.cancelled || entry.scopes.is_empty() || failed.val {
            return
          }
          entry.done_steps += 1
          let externals = @tilemap.external_tilesets(map_src) catch {
            err => {
              fail_entry(InvalidTilemap(path=norm, reason="\{err}"))
              return
            }
          }
          if externals.is_empty() {
            load_tileset_images(map_src, Map([]))
            return
          }
          // Fetch all external `.tsj` tilesets concurrently.
          entry.total_steps = 1 + externals.length() + 1
          let tsj_map : Map[String, String] = Map([])
          let remaining = Ref(externals.length())
          let sids = compound_scope_ids(entry)
          for ext_rel in externals {
            if ext_rel.has_suffix(".tsx") {
              fail_entry(
                InvalidTilemap(
                  path=norm,
                  reason="external XML tileset \"\{ext_rel}\" isn't supported; export as JSON (.tsj)",
                ),
              )
              return
            }
            let ext_path = resolve_path(norm, ext_rel)
            entry.dep_texts.push(ext_path)
            self.acquire_text(
              ext_path,
              sids,
              -1,
              tsj_src => {
                if entry.cancelled || entry.scopes.is_empty() || failed.val {
                  return
                }
                tsj_map[ext_rel] = tsj_src
                entry.done_steps += 1
                remaining.val -= 1
                if remaining.val == 0 {
                  load_tileset_images(map_src, tsj_map)
                }
              },
              err => fail_entry(err),
            )
          }
        },
        err => fail_entry(err),
      )
      load
    }
  }
}

///|
/// Synchronous cache lookup for an already-loaded text asset.
pub fn Assets::text(self : Assets, path : String) -> String? {
  match self.texts.get(normalize_path(path)) {
    Some({ state: Loaded(s), .. }) => Some(s)
    _ => None
  }
}

///|
/// Synchronous cache lookup for an already-loaded texture asset.
pub fn Assets::texture(self : Assets, path : String) -> TextureAsset? {
  match self.textures.get(normalize_path(path)) {
    Some({ state: Loaded(t), .. }) => Some(t)
    _ => None
  }
}

///|
/// Synchronous cache lookup for an already-loaded atlas asset.
pub fn Assets::atlas(self : Assets, path : String) -> AtlasAsset? {
  match self.atlases.get(normalize_path(path)) {
    Some({ state: Loaded(a), .. }) => Some(a)
    _ => None
  }
}

///|
/// Synchronous cache lookup for an already-loaded font asset.
pub fn Assets::font(self : Assets, path : String) -> FontAsset? {
  match self.fonts.get(normalize_path(path)) {
    Some({ state: Loaded(f), .. }) => Some(f)
    _ => None
  }
}

///|
/// Synchronous cache lookup for an already-loaded tilemap asset.
pub fn Assets::tilemap(self : Assets, path : String) -> TileMapAsset? {
  match self.tilemaps.get(normalize_path(path)) {
    Some({ state: Loaded(m), .. }) => Some(m)
    _ => None
  }
}
