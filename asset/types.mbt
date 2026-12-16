///|
/// Checked errors returned when loading or decoding assets.
#derive(Debug, Eq)
pub(all) suberror AssetError {
  /// The requested path could not be found or fetched.
  NotFound(path~ : String)
  /// The file was read, but decoding or uploading failed.
  Decode(path~ : String, reason~ : String)
  /// A TexturePacker JSON atlas was malformed or missing its image.
  InvalidAtlas(path~ : String, reason~ : String)
  /// A BMFont descriptor was malformed or missing its page images.
  InvalidFont(path~ : String, reason~ : String)
  /// A Tiled map or external tileset was malformed.
  InvalidTilemap(path~ : String, reason~ : String)
  /// The scope owning this load was unloaded before it completed.
  Unloaded(path~ : String)
  /// `Load::result()` was called while the load is still in progress.
  Pending(path~ : String)
}

///|
pub impl Show for AssetError with fn output(self, logger) {
  match self {
    NotFound(path~) => logger.write_string("asset not found: \{path}")
    Decode(path~, reason~) =>
      logger.write_string("asset decode failed (\{path}): \{reason}")
    InvalidAtlas(path~, reason~) =>
      logger.write_string("invalid atlas (\{path}): \{reason}")
    InvalidFont(path~, reason~) =>
      logger.write_string("invalid font (\{path}): \{reason}")
    InvalidTilemap(path~, reason~) =>
      logger.write_string("invalid tilemap (\{path}): \{reason}")
    Unloaded(path~) =>
      logger.write_string("asset scope unloaded while loading: \{path}")
    Pending(path~) => logger.write_string("asset still loading: \{path}")
  }
}

///|
/// Map a backend I/O error message into a checked `AssetError`.
pub fn classify_io_error(path : String, msg : String) -> AssetError {
  if msg.contains("404") ||
    msg.contains("not found") ||
    msg.contains("Not Found") ||
    msg.contains("could not read") ||
    msg.contains("could not load") {
    NotFound(path~)
  } else {
    Decode(path~, reason=msg)
  }
}

///|
/// Platform-independent backend bridge for `Assets`. Implementations may
/// invoke callbacks synchronously (native) or asynchronously (browser).
pub(open) trait AssetLoader {
  fn load_text(Self, String, (String) -> Unit, (AssetError) -> Unit) -> Unit
  fn load_texture(
    Self,
    String,
    (@arena.Handle[@render.Texture], @render.Texture) -> Unit,
    (AssetError) -> Unit,
  ) -> Unit
  fn destroy_texture(Self, @arena.Handle[@render.Texture]) -> Unit
}

///|
/// A named lifetime scope (e.g. `"boot"`, `"ui"`, `"level_1"`). Unloading a
/// scope frees resources that are no longer retained by any other active scope.
#derive(Debug, Eq, Hash)
pub struct Scope {
  priv manager_id : Int32
  priv id : Int32
  name : String
}

///|
/// A loaded GPU texture handle together with its pixel dimensions.
#derive(Debug, Eq)
pub(all) struct TextureAsset {
  handle : @arena.Handle[@render.Texture]
  size : @math.Size
}

///|
/// Build a `@scene.Image` referencing this texture.
pub fn TextureAsset::image(
  self : TextureAsset,
  frame? : @math.Rect,
  rotated~ : Bool = false,
  offset~ : @math.Vec2 = @math.zero,
  source_size? : @math.Size,
  flip_x~ : Bool = false,
  flip_y~ : Bool = false,
  blend~ : @render.Blend = Normal,
  filter~ : @render.Filter = Linear,
) -> @scene.Image {
  @scene.Image(
    self.handle,
    self.size,
    frame?,
    rotated~,
    offset~,
    source_size?,
    flip_x~,
    flip_y~,
    blend~,
    filter~,
  )
}

///|
/// A loaded TexturePacker atlas and its backing texture.
pub struct AtlasAsset {
  atlas : @atlas.Atlas
  texture : TextureAsset
}

///|
pub fn AtlasAsset::frame(
  self : AtlasAsset,
  name : String,
) -> @atlas.SpriteFrame? {
  self.atlas.frame(name)
}

///|
pub fn AtlasAsset::image(
  self : AtlasAsset,
  name : String,
  blend~ : @render.Blend = Normal,
  filter~ : @render.Filter = Linear,
) -> @scene.Image? {
  self.atlas.image(self.texture.handle, name, blend~, filter~)
}

///|
pub fn AtlasAsset::images(
  self : AtlasAsset,
  names : Array[String],
  blend~ : @render.Blend = Normal,
  filter~ : @render.Filter = Linear,
) -> Array[@scene.Image] {
  self.atlas.images(self.texture.handle, names, blend~, filter~)
}

///|
/// A loaded BMFont descriptor and its page textures (in page-id order).
pub struct FontAsset {
  font : @text.Font
  pages : Array[TextureAsset]
}

///|
/// Build a `@text.FontFace` ready to spawn labels.
pub fn FontAsset::face(
  self : FontAsset,
  scale~ : Double = 1.0,
) -> @text.FontFace {
  @text.FontFace::new(self.font, self.pages.map(p => p.handle), scale~)
}

///|
/// A loaded Tiled map and its tileset textures (in `map.tilesets` order).
pub struct TileMapAsset {
  map : @tilemap.TileMap
  textures : Array[TextureAsset]
}

///|
pub fn TileMapAsset::texture_handles(
  self : TileMapAsset,
) -> Array[@arena.Handle[@render.Texture]] {
  self.textures.map(t => t.handle)
}

///|
/// Spawn one node per tile layer under `parent`.
pub fn TileMapAsset::spawn_layers(
  self : TileMapAsset,
  scene : @scene.Scene,
  parent? : @scene.NodeId,
  filter~ : @render.Filter = Nearest,
) -> Map[String, @scene.NodeId] {
  @tilemap.spawn_layers(
    scene,
    self.map,
    self.texture_handles(),
    parent?,
    filter~,
  )
}

///|
/// State of a single asset load handle.
pub(all) enum LoadState[T] {
  Pending
  Ready(T)
  Failed(AssetError)
}

///|
/// Handle representing an in-flight or settled asset load.
pub struct Load[T] {
  path : String
  priv state : Ref[LoadState[T]]
  priv callbacks : Array[(Result[T, AssetError]) -> Unit]
  priv progress_fn : () -> Double
}

///|
fn[T] Load::pending(path : String, progress_fn? : () -> Double) -> Load[T] {
  let state : Ref[LoadState[T]] = Ref(Pending)
  // Does not capture `Load` itself, avoiding reference cycles on RC backends.
  let pfn = progress_fn.unwrap_or(() => 0.0)
  { path, state, callbacks: [], progress_fn: pfn, }
}

///|
fn[T] Load::progress(self : Load[T]) -> Double {
  if self.is_done() {
    1.0
  } else {
    (self.progress_fn)().clamp(min=0.0, max=0.99)
  }
}

///|
fn[T] Load::ready_now(path : String, val : T) -> Load[T] {
  { path, state: Ref(Ready(val)), callbacks: [], progress_fn: () => 1.0, }
}

///|
fn[T] Load::failed_now(path : String, err : AssetError) -> Load[T] {
  { path, state: Ref(Failed(err)), callbacks: [], progress_fn: () => 1.0, }
}

///|
fn[T] Load::resolve(self : Load[T], val : T) -> Unit {
  guard self.state.val is Pending else { return }
  self.state.val = Ready(val)
  let cbs = self.callbacks.copy()
  self.callbacks.clear()
  for cb in cbs {
    cb(Ok(val))
  }
}

///|
fn[T] Load::reject(self : Load[T], err : AssetError) -> Unit {
  guard self.state.val is Pending else { return }
  self.state.val = Failed(err)
  let cbs = self.callbacks.copy()
  self.callbacks.clear()
  for cb in cbs {
    cb(Err(err))
  }
}

///|
pub fn[T] Load::state(self : Load[T]) -> LoadState[T] {
  self.state.val
}

///|
pub fn[T] Load::is_pending(self : Load[T]) -> Bool {
  self.state.val is Pending
}

///|
pub fn[T] Load::is_ready(self : Load[T]) -> Bool {
  self.state.val is Ready(_)
}

///|
pub fn[T] Load::is_done(self : Load[T]) -> Bool {
  !(self.state.val is Pending)
}

///|
pub fn[T] Load::get(self : Load[T]) -> T? {
  match self.state.val {
    Ready(v) => Some(v)
    _ => None
  }
}

///|
pub fn[T] Load::error(self : Load[T]) -> AssetError? {
  match self.state.val {
    Failed(e) => Some(e)
    _ => None
  }
}

///|
/// Register a callback invoked once this load finishes (immediately if it has
/// already settled).
pub fn[T] Load::on_complete(
  self : Load[T],
  cb : (Result[T, AssetError]) -> Unit,
) -> Unit {
  match self.state.val {
    Ready(v) => cb(Ok(v))
    Failed(e) => cb(Err(e))
    Pending => self.callbacks.push(cb)
  }
}

///|
/// Return the loaded asset synchronously or raise `AssetError` if failed or
/// still pending (`Pending`).
pub fn[T] Load::result(self : Load[T]) -> T raise AssetError {
  match self.state.val {
    Ready(v) => v
    Failed(err) => raise err
    Pending => raise Pending(path=self.path)
  }
}

///|
/// Suspend the calling `@director.Director` script until this load finishes,
/// returning the asset or raising `AssetError`. Returns immediately if the
/// asset is already settled.
pub async fn[T, E] Load::wait(
  self : Load[T],
  director : @director.Director[E],
) -> T {
  if self.is_pending() {
    director.wait_until(() => self.is_done())
  }
  self.result()
}
