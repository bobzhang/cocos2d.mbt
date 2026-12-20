///|
/// One named image inside an atlas texture.
#derive(Debug, Eq)
pub(all) struct SpriteFrame {
  /// Where it is in the texture (pixels, origin top-left); the size is the
  /// image's own, unrotated size.
  rect : @math.Rect
  /// Stored rotated 90° clockwise (occupies `rect.height × rect.width`).
  rotated : Bool
  /// Position of the trimmed image inside its original box (from top-left).
  offset : @math.Vec2
  /// The original, untrimmed image size.
  source_size : @math.Size
}

///|
/// A texture atlas: many named images packed into one texture, so sprites
/// using them batch into a single draw call.
pub struct Atlas {
  /// The texture's image file (TexturePacker `meta.image`).
  image : String
  /// Texture size in pixels.
  size : @math.Size
  priv frames : Map[String, SpriteFrame]
}

///|
pub fn Atlas::Atlas(image~ : String = "", size~ : @math.Size) -> Atlas {
  { image, size, frames: Map([]), }
}

///|
pub fn Atlas::add(self : Atlas, name : String, frame : SpriteFrame) -> Unit {
  self.frames[name] = frame
}

///|
pub fn Atlas::frame(self : Atlas, name : String) -> SpriteFrame? {
  self.frames.get(name)
}

///|
/// Frame names, in the order they were added.
pub fn Atlas::names(self : Atlas) -> Array[String] {
  self.frames.keys().collect()
}

///|
/// A sprite image for frame `name`, drawn from `texture` (the atlas
/// texture). `None` if there's no such frame.
pub fn Atlas::image(
  self : Atlas,
  texture : @arena.Handle[@render.Texture],
  name : String,
  blend~ : @render.Blend = Normal,
  filter~ : @render.Filter = Linear,
) -> @scene.Image? {
  self.frames
  .get(name)
  .map(f => {
    @scene.Image(
      texture,
      self.size,
      frame=f.rect,
      rotated=f.rotated,
      offset=f.offset,
      source_size=f.source_size,
      blend~,
      filter~,
    )
  })
}

///|
/// Images for several frames, e.g. an animation's frames in order.
/// Missing names are skipped.
pub fn Atlas::images(
  self : Atlas,
  texture : @arena.Handle[@render.Texture],
  names : Array[String],
  blend~ : @render.Blend = Normal,
  filter~ : @render.Filter = Linear,
) -> Array[@scene.Image] {
  names.filter_map(n => self.image(texture, n, blend~, filter~))
}
