///|
let next_manager_id : Ref[Int32] = Ref(1)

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
  /// Scopes that explicitly requested this path via `load_text` (not only as
  /// an internal compound descriptor).
  direct_scopes : Map[Int32, Unit]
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
priv struct RetiredTexture {
  scopes : Map[Int32, Unit]
  handle : @arena.Handle[@render.Texture]
}

///|
priv struct CompoundEntry[T] {
  mut state : EntryState[T]
  scopes : Map[Int32, Unit]
  dep_texts : Array[String]
  dep_textures : Array[String]
  mut total_steps : Int32
  mut done_steps : Int32
  mut stale : Bool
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
  mut settled_count : Int32
  settled_errors : Array[AssetError]
  pending : Array[TrackedLoad]
}

///|
/// Move any settled tracked loads out of `pending` into `settled_count` /
/// `settled_errors` so long-lived scopes never accumulate dead closures.
fn ScopeRecord::prune(self : ScopeRecord) -> Unit {
  if self.pending.is_empty() {
    return
  }
  let still_pending : Array[TrackedLoad] = []
  for item in self.pending {
    if (item.is_done)() {
      self.settled_count += 1
      if (item.error)() is Some(err) {
        self.settled_errors.push(err)
      }
    } else {
      still_pending.push(item)
    }
  }
  self.pending.clear()
  for item in still_pending {
    self.pending.push(item)
  }
}

///|
/// Scoped, deduplicating asset manager. Backed by any `&AssetLoader`
/// (`WebGpu`, `NativeGpu`, or a fake loader in tests).
pub struct Assets {
  priv manager_id : Int32
  priv loader : &AssetLoader
  priv mut next_scope : Int32
  priv scopes_by_id : Map[Int32, ScopeRecord]
  priv scopes_by_name : Map[String, Int32]
  priv texts : Map[String, TextEntry]
  priv textures : Map[String, TextureEntry]
  /// Replaced texture handles kept alive until all scopes that originally
  /// retained them have unloaded.
  priv retired : Array[RetiredTexture]
  /// Handles owned by this manager (destroyed once no active or retired entry
  /// references them, preventing premature destruction or double-free when a
  /// retired handle is re-registered in another scope).
  priv owned_handles : Map[@arena.Handle[@render.Texture], Unit]
  priv atlases : Map[String, CompoundEntry[AtlasAsset]]
  priv fonts : Map[String, CompoundEntry[FontAsset]]
  priv tilemaps : Map[String, CompoundEntry[TileMapAsset]]
}

///|
pub fn Assets::new(loader : &AssetLoader) -> Assets {
  let manager_id = next_manager_id.val
  next_manager_id.val += 1
  {
    manager_id,
    loader,
    next_scope: 1,
    scopes_by_id: Map([]),
    scopes_by_name: Map([]),
    texts: Map([]),
    textures: Map([]),
    retired: [],
    owned_handles: Map([]),
    atlases: Map([]),
    fonts: Map([]),
    tilemaps: Map([]),
  }
}

///|
fn Assets::scope_record(self : Assets, scope : Scope) -> ScopeRecord? {
  if scope.manager_id != self.manager_id {
    return None
  }
  self.scopes_by_id.get(scope.id)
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
  let scope : Scope = { manager_id: self.manager_id, id, name, }
  self.scopes_by_id[id] = {
    scope,
    settled_count: 0,
    settled_errors: [],
    pending: [],
  }
  self.scopes_by_name[name] = id
  scope
}

///|
pub fn Assets::is_active(self : Assets, scope : Scope) -> Bool {
  scope.manager_id == self.manager_id && self.scopes_by_id.contains(scope.id)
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
/// reports `1.0`; an unloaded or foreign scope reports `0.0`.
pub fn Assets::progress(self : Assets, scope : Scope) -> Double {
  guard self.scope_record(scope) is Some(rec) else { return 0.0 }
  rec.prune()
  let total = rec.settled_count + rec.pending.length()
  if total == 0 {
    return 1.0
  }
  let mut sum = rec.settled_count.to_double()
  for item in rec.pending {
    sum += (item.progress)()
  }
  (sum / total.to_double()).clamp(min=0.0, max=1.0)
}

///|
/// Whether every load started in `scope` has finished (ready or failed).
/// Returns `false` if `scope` has been unloaded or belongs to another manager.
pub fn Assets::ready(self : Assets, scope : Scope) -> Bool {
  guard self.scope_record(scope) is Some(rec) else { return false }
  rec.prune()
  rec.pending.is_empty()
}

///|
/// All errors recorded by loads in `scope`.
pub fn Assets::errors(self : Assets, scope : Scope) -> Array[AssetError] {
  guard self.scope_record(scope) is Some(rec) else { return [] }
  rec.prune()
  rec.settled_errors.copy()
}

///|
/// The first error recorded by any load in `scope`, if any.
pub fn Assets::first_error(self : Assets, scope : Scope) -> AssetError? {
  guard self.scope_record(scope) is Some(rec) else { return None }
  rec.prune()
  rec.settled_errors.get(0)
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
  if self.scope_record(scope) is Some(rec) {
    if load.is_done() {
      rec.settled_count += 1
      if load.error() is Some(err) {
        rec.settled_errors.push(err)
      }
    } else {
      rec.pending.push({
        is_done: () => load.is_done(),
        progress: () => load.progress(),
        error: () => load.error(),
        fail_unloaded: () => load.reject(Unloaded(path=load.path)),
      })
    }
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
      if entry.state is Loading(waiters) {
        waiters.clear()
      }
      drop.push(path)
    }
  }
  for path in drop {
    cache.remove(path)
  }
}

///|
/// Evict cached `Loaded` compound entries that depend on `tex_path`, and mark
/// in-flight `Loading` compound entries as `stale` while propagating their
/// retaining scopes onto `new_scopes` so they finish with the new texture.
fn[T] sync_compounds_using_texture(
  cache : Map[String, CompoundEntry[T]],
  tex_path : String,
  new_scopes : Map[Int32, Unit],
) -> Unit {
  let drop : Array[String] = []
  for path, entry in cache {
    if entry.dep_textures.contains(tex_path) {
      match entry.state {
        Loaded(_) => drop.push(path)
        Loading(_) => {
          entry.stale = true
          for sid, _ in entry.scopes {
            new_scopes[sid] = ()
          }
        }
      }
    }
  }
  for path in drop {
    cache.remove(path)
  }
}

///|
fn Assets::is_handle_retained(
  self : Assets,
  handle : @arena.Handle[@render.Texture],
) -> Bool {
  for _, entry in self.textures {
    if entry.state is Loaded(tex) && tex.handle == handle {
      return true
    }
  }
  for item in self.retired {
    if item.handle == handle {
      return true
    }
  }
  false
}

///|
fn Assets::maybe_destroy_handles(
  self : Assets,
  candidates : Array[@arena.Handle[@render.Texture]],
) -> Unit {
  for h in candidates {
    if self.owned_handles.contains(h) && !self.is_handle_retained(h) {
      self.owned_handles.remove(h)
      self.loader.destroy_texture(h)
    }
  }
}

///|
/// Unload `scope`. Any resource still retained by another active scope stays
/// alive; resources that belonged only to `scope` are evicted and their GPU
/// textures destroyed (including in-flight textures when their callbacks arrive).
pub fn Assets::unload(self : Assets, scope : Scope) -> Unit {
  guard self.scope_record(scope) is Some(rec) else { return }
  self.scopes_by_id.remove(scope.id)
  if self.scopes_by_name.get(scope.name) == Some(scope.id) {
    self.scopes_by_name.remove(scope.name)
  }
  // Fail any still-pending Load handles belonging to this scope so scripts
  // waiting on them wake up with `Unloaded`, then drop closure references.
  for item in rec.pending {
    (item.fail_unloaded)()
  }
  rec.pending.clear()
  // Release compound caches.
  release_compound_map(self.atlases, scope.id)
  release_compound_map(self.fonts, scope.id)
  release_compound_map(self.tilemaps, scope.id)
  // Release text cache.
  let drop_texts : Array[String] = []
  for path, entry in self.texts {
    entry.scopes.remove(scope.id)
    entry.direct_scopes.remove(scope.id)
    if entry.scopes.is_empty() {
      entry.cancelled = true
      if entry.state is Loading(waiters) {
        waiters.clear()
      }
      drop_texts.push(path)
    }
  }
  for path in drop_texts {
    self.texts.remove(path)
  }
  // Release texture cache and collect candidate GPU handles for destruction.
  let maybe_destroy : Array[@arena.Handle[@render.Texture]] = []
  let drop_textures : Array[String] = []
  for path, entry in self.textures {
    entry.scopes.remove(scope.id)
    if entry.scopes.is_empty() {
      entry.cancelled = true
      match entry.state {
        Loaded(tex) => maybe_destroy.push(tex.handle)
        Loading(waiters) => waiters.clear()
      }
      drop_textures.push(path)
    }
  }
  for path in drop_textures {
    self.textures.remove(path)
  }
  // Release retired texture handles whose retaining scopes have all unloaded.
  if !self.retired.is_empty() {
    let keep : Array[RetiredTexture] = []
    for item in self.retired {
      item.scopes.remove(scope.id)
      if item.scopes.is_empty() {
        maybe_destroy.push(item.handle)
      } else {
        keep.push(item)
      }
    }
    self.retired.clear()
    for item in keep {
      self.retired.push(item)
    }
  }
  self.maybe_destroy_handles(maybe_destroy)
}

///|
/// Register a procedurally created texture under `path` in `scope`. Subsequent
/// `load_texture` / `load_atlas` / `load_tilemap` calls for `path` reuse it,
/// and unloading all scopes that retain it destroys the handle if `owned` is
/// `true`.
///
/// If `scope` is inactive (or belongs to another `Assets` instance), an
/// `owned` handle is destroyed immediately (unless still retained elsewhere in
/// this manager) so it cannot leak. If `path` was already loaded under another
/// handle, the previous handle stays alive until all scopes that retained it
/// unload, cached compound assets referencing `path` are evicted, and any
/// in-flight compound loads referencing `path` are synced to resolve with the
/// replacement texture.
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
    if owned && !self.is_handle_retained(handle) {
      self.loader.destroy_texture(handle)
    }
    return tex
  }
  if owned {
    self.owned_handles[handle] = ()
  }
  let scopes : Map[Int32, Unit] = Map([])
  scopes[scope.id] = ()
  // If `handle` was previously retired, promote its remaining retaining scopes
  // onto this registration and remove the redundant retired record.
  if !self.retired.is_empty() {
    let keep : Array[RetiredTexture] = []
    for item in self.retired {
      if item.handle == handle {
        for sid, _ in item.scopes {
          scopes[sid] = ()
        }
      } else {
        keep.push(item)
      }
    }
    self.retired.clear()
    for item in keep {
      self.retired.push(item)
    }
  }
  let mut pending_waiters : Array[Waiter[TextureAsset]] = []
  match self.textures.get(norm) {
    Some(existing) =>
      match existing.state {
        Loaded(old) =>
          if old.handle == handle {
            existing.scopes[scope.id] = ()
            for sid, _ in scopes {
              existing.scopes[sid] = ()
            }
            return old
          } else {
            // Keep the old handle alive for every scope that retained it until
            // those scopes unload, then destroy it if owned and unreferenced.
            if !existing.scopes.is_empty() &&
              (existing.owned || self.owned_handles.contains(old.handle)) {
              let old_scopes : Map[Int32, Unit] = Map([])
              for sid, _ in existing.scopes {
                old_scopes[sid] = ()
              }
              self.retired.push({ scopes: old_scopes, handle: old.handle, })
            }
            // Evict cached compound entries pointing at the previous texture
            // and sync in-flight compound loads so they pick up the replacement.
            sync_compounds_using_texture(self.atlases, norm, scopes)
            sync_compounds_using_texture(self.fonts, norm, scopes)
            sync_compounds_using_texture(self.tilemaps, norm, scopes)
          }
        Loading(ws) => {
          existing.cancelled = true
          pending_waiters = ws.copy()
          ws.clear()
          for sid, _ in existing.scopes {
            scopes[sid] = ()
          }
          sync_compounds_using_texture(self.atlases, norm, scopes)
          sync_compounds_using_texture(self.fonts, norm, scopes)
          sync_compounds_using_texture(self.tilemaps, norm, scopes)
        }
      }
    None => {
      sync_compounds_using_texture(self.atlases, norm, scopes)
      sync_compounds_using_texture(self.fonts, norm, scopes)
      sync_compounds_using_texture(self.tilemaps, norm, scopes)
    }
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
/// Evict a text entry created solely for a compound asset when parsing or
/// validating that compound fails, so a retry refetches fresh contents.
fn Assets::evict_compound_text(self : Assets, path : String) -> Unit {
  if self.texts.get(path) is Some(entry) && entry.direct_scopes.is_empty() {
    self.texts.remove(path)
  }
}

///|
/// Internal deduplicated text loader retaining `path` for all `scope_ids`.
fn Assets::acquire_text(
  self : Assets,
  raw_path : String,
  scope_ids : Array[Int32],
  owner_scope_id : Int32,
  direct~ : Bool,
  on_done : (String) -> Unit,
  on_err : (AssetError) -> Unit,
) -> Unit {
  let path = normalize_path(raw_path)
  match self.texts.get(path) {
    Some(entry) => {
      for sid in scope_ids {
        entry.scopes[sid] = ()
        if direct {
          entry.direct_scopes[sid] = ()
        }
      }
      match entry.state {
        Loaded(src) => on_done(src)
        Loading(waiters) =>
          waiters.push({ scope_id: owner_scope_id, on_done, on_err, })
      }
    }
    None => {
      let scopes : Map[Int32, Unit] = Map([])
      let direct_scopes : Map[Int32, Unit] = Map([])
      for sid in scope_ids {
        scopes[sid] = ()
        if direct {
          direct_scopes[sid] = ()
        }
      }
      let waiters : Array[Waiter[String]] = [
        { scope_id: owner_scope_id, on_done, on_err, },
      ]
      let entry : TextEntry = {
        state: Loading(waiters),
        scopes,
        direct_scopes,
        cancelled: false,
      }
      self.texts[path] = entry
      self.loader.load_text(
        path,
        src => {
          if entry.cancelled || entry.scopes.is_empty() {
            waiters.clear()
            return
          }
          let notify = waiters.copy()
          waiters.clear()
          entry.state = Loaded(src)
          for w in notify {
            if w.scope_id < 0 || self.scopes_by_id.contains(w.scope_id) {
              (w.on_done)(src)
            }
          }
        },
        err => {
          if entry.cancelled {
            waiters.clear()
            return
          }
          let notify = waiters.copy()
          waiters.clear()
          // Evict failed entries so a later attempt can retry.
          self.texts.remove(path)
          for w in notify {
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
            waiters.clear()
            // Every scope retaining this texture was unloaded while it was in
            // flight: free the GPU handle immediately so it never leaks.
            self.loader.destroy_texture(handle)
            return
          }
          let notify = waiters.copy()
          waiters.clear()
          let tex : TextureAsset = {
            handle,
            size: @math.Size(info.width.to_double(), info.height.to_double()),
          }
          self.owned_handles[handle] = ()
          entry.state = Loaded(tex)
          for w in notify {
            if w.scope_id < 0 || self.scopes_by_id.contains(w.scope_id) {
              (w.on_done)(tex)
            }
          }
        },
        err => {
          if entry.cancelled {
            waiters.clear()
            return
          }
          let notify = waiters.copy()
          waiters.clear()
          self.textures.remove(path)
          for w in notify {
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
fn[T] compound_progress(entry : CompoundEntry[T]) -> Double {
  if entry.total_steps <= 0 {
    return 0.0
  }
  (entry.done_steps.to_double() / entry.total_steps.to_double()).clamp(
    min=0.0,
    max=0.99,
  )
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
  self.acquire_text(
    norm,
    [scope.id],
    scope.id,
    direct=true,
    src => load.resolve(src),
    err => load.reject(err),
  )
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
          let load : Load[AtlasAsset] = Load::pending(norm, progress_fn=() => {
            compound_progress(entry)
          })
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
        stale: false,
        cancelled: false,
      }
      let load : Load[AtlasAsset] = Load::pending(norm, progress_fn=() => {
        compound_progress(entry)
      })
      waiters.push({
        scope_id: scope.id,
        on_done: a => load.resolve(a),
        on_err: e => load.reject(e),
      })
      self.atlases[norm] = entry
      self.track(scope, load)
      let fail_entry = (err : AssetError, evict_texts : Bool) => {
        if entry.cancelled {
          waiters.clear()
          return
        }
        let notify = waiters.copy()
        waiters.clear()
        self.atlases.remove(norm)
        if evict_texts {
          for p in entry.dep_texts {
            self.evict_compound_text(p)
          }
        }
        for w in notify {
          if self.scopes_by_id.contains(w.scope_id) {
            (w.on_err)(err)
          }
        }
      }
      self.acquire_text(
        norm,
        compound_scope_ids(entry),
        -1,
        direct=false,
        src => {
          if entry.cancelled || entry.scopes.is_empty() {
            return
          }
          entry.done_steps += 1
          let atlas = @atlas.parse_texturepacker(src) catch {
            err => {
              fail_entry(InvalidAtlas(path=norm, reason="\{err}"), true)
              return
            }
          }
          if atlas.image.is_empty() {
            fail_entry(
              InvalidAtlas(path=norm, reason="meta.image is missing"),
              true,
            )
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
              let latest_tex = if entry.stale {
                self.texture(img_path).unwrap_or(texture)
              } else {
                texture
              }
              entry.stale = false
              let notify = waiters.copy()
              waiters.clear()
              let asset : AtlasAsset = { atlas, texture: latest_tex, }
              entry.state = Loaded(asset)
              for w in notify {
                if self.scopes_by_id.contains(w.scope_id) {
                  (w.on_done)(asset)
                }
              }
            },
            err => fail_entry(err, false),
          )
        },
        err => fail_entry(err, false),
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
          let load : Load[FontAsset] = Load::pending(norm, progress_fn=() => {
            compound_progress(entry)
          })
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
        stale: false,
        cancelled: false,
      }
      let load : Load[FontAsset] = Load::pending(norm, progress_fn=() => {
        compound_progress(entry)
      })
      waiters.push({
        scope_id: scope.id,
        on_done: f => load.resolve(f),
        on_err: e => load.reject(e),
      })
      self.fonts[norm] = entry
      self.track(scope, load)
      let failed = Ref(false)
      let fail_entry = (err : AssetError, evict_texts : Bool) => {
        if entry.cancelled || failed.val {
          waiters.clear()
          return
        }
        failed.val = true
        let notify = waiters.copy()
        waiters.clear()
        self.fonts.remove(norm)
        if evict_texts {
          for p in entry.dep_texts {
            self.evict_compound_text(p)
          }
        }
        for w in notify {
          if self.scopes_by_id.contains(w.scope_id) {
            (w.on_err)(err)
          }
        }
      }
      self.acquire_text(
        norm,
        compound_scope_ids(entry),
        -1,
        direct=false,
        src => {
          if entry.cancelled || entry.scopes.is_empty() || failed.val {
            return
          }
          entry.done_steps += 1
          let font = @text.parse_bmfont(src) catch {
            err => {
              fail_entry(InvalidFont(path=norm, reason="\{err}"), true)
              return
            }
          }
          if font.pages.is_empty() {
            fail_entry(
              InvalidFont(path=norm, reason="font has no page entries"),
              true,
            )
            return
          }
          let page_paths : Array[String] = []
          let to_fetch : Array[(Int32, String)] = []
          for i, file in font.pages {
            if file.is_empty() {
              page_paths.push("")
            } else {
              let p = resolve_path(norm, file)
              page_paths.push(p)
              to_fetch.push((i, p))
              entry.dep_textures.push(p)
            }
          }
          if to_fetch.is_empty() {
            fail_entry(
              InvalidFont(path=norm, reason="font has no page entries"),
              true,
            )
            return
          }
          entry.total_steps = 1 + to_fetch.length()
          let inert_tex : TextureAsset = {
            handle: @arena.Handle::from_raw(-1),
            size: @math.Size(0.0, 0.0),
          }
          let slots : Array[TextureAsset?] = Array::makei(page_paths.length(), i => {
            if page_paths[i].is_empty() {
              Some(inert_tex)
            } else {
              None
            }
          })
          let remaining = Ref(to_fetch.length())
          let sids = compound_scope_ids(entry)
          for pair in to_fetch {
            let (idx, page_path) = pair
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
                  if entry.stale {
                    for i, p in page_paths {
                      if !p.is_empty() && self.texture(p) is Some(latest) {
                        slots[i] = Some(latest)
                      }
                    }
                    entry.stale = false
                  }
                  let notify = waiters.copy()
                  waiters.clear()
                  let pages = slots.map(s => s.unwrap())
                  let asset : FontAsset = { font, pages, }
                  entry.state = Loaded(asset)
                  for w in notify {
                    if self.scopes_by_id.contains(w.scope_id) {
                      (w.on_done)(asset)
                    }
                  }
                }
              },
              err => fail_entry(err, false),
            )
          }
        },
        err => fail_entry(err, false),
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
          let load : Load[TileMapAsset] = Load::pending(norm, progress_fn=() => {
            compound_progress(entry)
          })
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
        stale: false,
        cancelled: false,
      }
      let load : Load[TileMapAsset] = Load::pending(norm, progress_fn=() => {
        compound_progress(entry)
      })
      waiters.push({
        scope_id: scope.id,
        on_done: m => load.resolve(m),
        on_err: e => load.reject(e),
      })
      self.tilemaps[norm] = entry
      self.track(scope, load)
      let failed = Ref(false)
      let fail_entry = (err : AssetError, evict_texts : Bool) => {
        if entry.cancelled || failed.val {
          waiters.clear()
          return
        }
        failed.val = true
        let notify = waiters.copy()
        waiters.clear()
        self.tilemaps.remove(norm)
        if evict_texts {
          for p in entry.dep_texts {
            self.evict_compound_text(p)
          }
        }
        for w in notify {
          if self.scopes_by_id.contains(w.scope_id) {
            (w.on_err)(err)
          }
        }
      }
      let finish_map = (map : @tilemap.TileMap, textures : Array[TextureAsset]) => {
        if entry.cancelled || entry.scopes.is_empty() || failed.val {
          return
        }
        let notify = waiters.copy()
        waiters.clear()
        let asset : TileMapAsset = { map, textures, }
        entry.state = Loaded(asset)
        for w in notify {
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
            fail_entry(InvalidTilemap(path=norm, reason="\{err}"), true)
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
              true,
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
                if entry.stale {
                  for i, p in img_paths {
                    if self.texture(p) is Some(latest) {
                      slots[i] = Some(latest)
                    }
                  }
                  entry.stale = false
                }
                finish_map(map, slots.map(s => s.unwrap()))
              }
            },
            err => fail_entry(err, false),
          )
        }
      }
      self.acquire_text(
        norm,
        compound_scope_ids(entry),
        -1,
        direct=false,
        map_src => {
          if entry.cancelled || entry.scopes.is_empty() || failed.val {
            return
          }
          entry.done_steps += 1
          let externals = @tilemap.external_tilesets(map_src) catch {
            err => {
              fail_entry(InvalidTilemap(path=norm, reason="\{err}"), true)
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
                true,
              )
              return
            }
            let ext_path = resolve_path(norm, ext_rel)
            entry.dep_texts.push(ext_path)
            self.acquire_text(
              ext_path,
              sids,
              -1,
              direct=false,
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
              err => fail_entry(err, false),
            )
          }
        },
        err => fail_entry(err, false),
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
