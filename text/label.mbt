///|
/// Text drawn with a bitmap `Font`, as a node's `Custom` visual. The node's
/// color tints it; its size is the text block's size (so anchors work).
///
/// ```mbt nocheck
/// let (id, label) = @text.spawn_label(scene, font, pages, "Hello", pos=..)
/// label.set_text(scene, id, "Score 10")
/// ```
pub struct Label {
  priv font : Font
  priv pages : Array[@arena.Handle[@render.Texture]]
  priv mut text : String
  priv mut layout : TextLayout
  priv align : Align
  priv max_width : Double?
  priv line_spacing : Double
  priv scale : Double
  priv filter : @render.Filter
}

///|
/// `pages` are the font's page textures, by page id. `scale` maps font
/// pixels to world units (e.g. `0.5` for a font rendered at 2×).
pub fn Label::new(
  font : Font,
  pages : Array[@arena.Handle[@render.Texture]],
  text : String,
  align~ : Align = Left,
  max_width? : Double,
  line_spacing~ : Double = 1.0,
  scale~ : Double = 1.0,
  filter~ : @render.Filter = Linear,
) -> Label {
  {
    font,
    pages,
    text,
    layout: font.layout(text, align~, max_width?, line_spacing~, scale~),
    align,
    max_width,
    line_spacing,
    scale,
    filter,
  }
}

///|
pub fn Label::text(self : Label) -> String {
  self.text
}

///|
pub fn Label::size(self : Label) -> @math.Size {
  self.layout.size
}

///|
pub fn Label::layout(self : Label) -> TextLayout {
  self.layout
}

///|
/// Change the text and resize the node showing it.
pub fn Label::set_text(
  self : Label,
  scene : @scene.Scene,
  id : @scene.NodeId,
  text : String,
) -> Unit {
  if text == self.text {
    return
  }
  self.text = text
  self.layout = self.font.layout(
    text,
    align=self.align,
    max_width?=self.max_width,
    line_spacing=self.line_spacing,
    scale=self.scale,
  )
  scene.node(id).set_size(self.layout.size)
}

///|
pub impl @scene.Draw for Label with fn draw(self, ctx) {
  let color = ctx.color.to_rgba8(premultiply=true)
  let ps = self.font.page_size
  if ps.width <= 0.0 || ps.height <= 0.0 {
    return
  }
  for g in self.layout.glyphs {
    guard self.pages.get(g.page) is Some(tex) else { continue }
    let uv = @math.Rect(
      g.rect.min_x() / ps.width,
      g.rect.min_y() / ps.height,
      g.rect.size.width / ps.width,
      g.rect.size.height / ps.height,
    )
    ctx.push(
      Quad(
        @render.Material(texture=tex, filter=self.filter),
        @render.quad(ctx.world, g.quad, uv~, color~),
      ),
    )
  }
}

///|
/// Spawn a node showing `label`. `anchor` defaults to centered.
pub fn spawn_label(
  scene : @scene.Scene,
  label : Label,
  pos~ : @math.Vec2,
  anchor~ : @math.Vec2 = { x: 0.5, y: 0.5, },
  color~ : @math.Color = @math.white,
  parent? : @scene.NodeId,
  z~ : Int32 = 0,
) -> @scene.NodeId {
  scene.spawn(
    parent?,
    visual=Custom(label),
    pos~,
    size=label.size(),
    anchor~,
    color~,
    z~,
  )
}

///|
/// A font ready to draw: metrics, page textures, and the scale from font
/// pixels to world units. Make labels from it with `label`.
pub struct FontFace {
  font : Font
  pages : Array[@arena.Handle[@render.Texture]]
  scale : Double
}

///|
pub fn FontFace::new(
  font : Font,
  pages : Array[@arena.Handle[@render.Texture]],
  scale~ : Double = 1.0,
) -> FontFace {
  { font, pages, scale, }
}

///|
pub fn FontFace::label(
  self : FontFace,
  text : String,
  align~ : Align = Left,
  max_width? : Double,
  line_spacing~ : Double = 1.0,
) -> Label {
  Label::new(
    self.font,
    self.pages,
    text,
    align~,
    max_width?,
    line_spacing~,
    scale=self.scale,
  )
}

///|
/// Spawn a text node in one call. Returns the node and its label (for
/// `set_text`).
pub fn FontFace::spawn(
  self : FontFace,
  scene : @scene.Scene,
  text : String,
  pos~ : @math.Vec2,
  anchor~ : @math.Vec2 = { x: 0.5, y: 0.5, },
  align~ : Align = Left,
  max_width? : Double,
  line_spacing~ : Double = 1.0,
  color~ : @math.Color = @math.white,
  parent? : @scene.NodeId,
  z~ : Int32 = 0,
) -> (@scene.NodeId, Label) {
  let label = self.label(text, align~, max_width?, line_spacing~)
  (spawn_label(scene, label, pos~, anchor~, color~, parent?, z~), label)
}
