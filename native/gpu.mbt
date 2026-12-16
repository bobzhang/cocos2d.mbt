///|
pub suberror NativeError {
  NoDisplay(String)
}

///|
pub impl Show for NativeError with fn output(self, logger) {
  let NoDisplay(msg) = self
  logger.write_string(msg)
}

///|
/// The desktop renderer (sokol_gfx on Metal). Same methods as the browser's
/// `WebGpu`, so game code runs unchanged on either.
///
/// The window (and GPU) only exists once `run_game` starts; textures made
/// before that are kept and uploaded then.
pub struct NativeGpu {
  priv textures : @arena.Arena[@render.Texture]
  priv pending : Array[(@arena.Handle[@render.Texture], Bytes)]
  priv title : String
  priv width : Int32
  priv height : Int32
}

///|
/// A renderer for a window of `width × height` points titled `title`.
pub fn NativeGpu::new(
  title~ : String = "cocos2d.mbt",
  width~ : Int32 = 960,
  height~ : Int32 = 640,
) -> NativeGpu raise NativeError {
  if width <= 0 || height <= 0 {
    raise NoDisplay("window size must be positive")
  }
  { textures: @arena.Arena::new(), pending: [], title, width, height, }
}

///|
/// The window's size in points (the camera viewport). Before the window
/// opens, the requested size.
pub fn NativeGpu::viewport(self : NativeGpu) -> @math.Size {
  if cc_ready() != 0 {
    {
      width: @cmp.maximum(cc_width(), 1.0),
      height: @cmp.maximum(cc_height(), 1.0),
    }
  } else {
    { width: self.width.to_double(), height: self.height.to_double(), }
  }
}

///|
fn NativeGpu::upload(
  self : NativeGpu,
  h : @arena.Handle[@render.Texture],
  pixels : Bytes,
) -> Unit {
  guard self.textures.get(h) is Some(t) else { return }
  if cc_ready() != 0 {
    if cc_texture(h.index(), t.width, t.height, pixels) == 0 {
      log(
        "cocos2d.mbt: could not create a \{t.width}x\{t.height} texture; it draws as white",
      )
    }
  } else {
    self.pending.push((h, pixels))
  }
}

///|
/// Upload textures created before the window opened.
fn NativeGpu::flush(self : NativeGpu) -> Unit {
  let queued = self.pending.copy()
  self.pending.clear()
  for p in queued {
    self.upload(p.0, p.1)
  }
}

///|
/// Create a texture from RGBA8 pixels (straight alpha, rows top to bottom).
pub fn NativeGpu::create_texture(
  self : NativeGpu,
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> @arena.Handle[@render.Texture] {
  let h = self.textures.insert({ width, height, })
  self.upload(h, pixels)
  h
}

///|
/// Load an image file (PNG, JPEG, … via ImageIO), path relative to the
/// working directory. Decoding is synchronous here, so `on_ready` runs
/// before this returns; on failure, `on_error` (or a log line) and the
/// handle draws as plain white.
pub fn NativeGpu::load_texture(
  self : NativeGpu,
  url : String,
  on_ready? : (@arena.Handle[@render.Texture], @render.Texture) -> Unit,
  on_error? : (String) -> Unit,
) -> @arena.Handle[@render.Texture] {
  let wh : FixedArray[Int32] = [0, 0]
  let pixels = cc_load_image(c_string(url), wh)
  if wh[0] <= 0 || wh[1] <= 0 {
    let h = self.textures.insert({ width: 0, height: 0, })
    let msg = "could not load \{url}"
    match on_error {
      Some(f) => f(msg)
      None => log(msg)
    }
    return h
  }
  let info : @render.Texture = { width: wh[0], height: wh[1], }
  let h = self.textures.insert(info)
  self.upload(h, pixels)
  if on_ready is Some(f) {
    f(h, info)
  }
  h
}

///|
pub fn NativeGpu::texture(
  self : NativeGpu,
  h : @arena.Handle[@render.Texture],
) -> @render.Texture? {
  self.textures.get(h)
}

///|
pub fn NativeGpu::destroy_texture(
  self : NativeGpu,
  h : @arena.Handle[@render.Texture],
) -> Unit {
  if self.textures.remove(h) is Some(_) {
    self.pending.retain(p => p.0 != h)
    if cc_ready() != 0 {
      cc_delete_texture(h.index())
    }
  }
}

///|
/// Printable ASCII, the default character set for `system_font`.
pub let ascii : String = String::from_array(
  (32).until(127).map(i => Int32::unsafe_to_char(i)).collect(),
)

///|
/// CSS-style family list → NUL-separated names for CoreText, e.g.
/// `ui-rounded, "SF Pro Rounded", sans-serif`.
fn family_names(family : String) -> Bytes {
  let names = family
    .split(",")
    .map(part => part.trim(chars=" \t\"'").to_owned())
    .filter(n => !n.is_empty())
    .collect()
  @utf8.encode(names.join("\u{0}"))
}

///|
/// A font made from a font installed on the system (CoreText) — the native
/// twin of the browser's `system_font`: same arguments, same result.
pub fn NativeGpu::system_font(
  self : NativeGpu,
  family~ : String = "system-ui, sans-serif",
  size~ : Double = 16.0,
  weight~ : String = "normal",
  resolution~ : Double = 3.0,
  chars~ : String = ascii,
) -> @text.FontFace {
  let codes = FixedArray::from_iter(chars.iter().map(c => c.to_int()))
  let metrics = FixedArray::make(4 + 8 * codes.length(), 0.0)
  let bold = match weight {
    "bold" | "bolder" => true
    w => (@string.parse_int(w) catch { _ => 400 }) >= 600
  }
  let families = family_names(family)
  let render = (res : Double) => {
    cc_system_font(
      families,
      size * res,
      if bold {
        1
      } else {
        0
      },
      codes,
      metrics,
    )
  }
  // Retry at lower resolutions if the atlas wouldn't fit in a texture.
  let mut res = if resolution.is_nan() || resolution < 1.0 {
    1.0
  } else {
    resolution
  }
  let mut pixels = render(res)
  while metrics[2] == 0.0 && res > 1.0 {
    res = if res / 2.0 < 1.0 { 1.0 } else { res / 2.0 }
    pixels = render(res)
  }
  if metrics[2] == 0.0 {
    log(
      "cocos2d.mbt: font atlas for \"\{family}\" is too large; text won't show",
    )
  }
  let page_w = metrics[2].to_int()
  let page_h = metrics[3].to_int()
  let tex = self.create_texture(page_w, page_h, pixels)
  let font = @text.Font::new(
    line_height=metrics[0],
    base=metrics[1],
    page_size=@math.Size(metrics[2], metrics[3]),
  )
  for i in 0..<codes.length() {
    let m = 4 + i * 8
    font.add_glyph(Int32::unsafe_to_char(metrics[m].to_int()), {
      rect: @math.Rect(
        metrics[m + 1],
        metrics[m + 2],
        metrics[m + 3],
        metrics[m + 4],
      ),
      offset: @math.Vec2(metrics[m + 5], metrics[m + 6]),
      advance: metrics[m + 7],
      page: 0,
    })
  }
  @text.FontFace::new(font, [tex], scale=1.0 / res)
}

///|
/// Draw a frame. Only valid inside `run_game`'s frame loop.
pub fn NativeGpu::submit(self : NativeGpu, plan : @render.RenderPlan) -> Unit {
  let vs = plan.vertices
  let xyuv = FixedArray::make(vs.length() * 4, Float::from_double(0.0))
  let colors = FixedArray::make(vs.length(), 0U)
  for i, v in vs {
    xyuv[i * 4] = Float::from_double(v.x)
    xyuv[i * 4 + 1] = Float::from_double(v.y)
    xyuv[i * 4 + 2] = Float::from_double(v.u)
    xyuv[i * 4 + 3] = Float::from_double(v.v)
    colors[i] = v.color
  }
  let m = plan.view
  cc_begin(
    plan.clear.r,
    plan.clear.g,
    plan.clear.b,
    [m.a, m.b, 0, m.c, m.d, 0, m.tx, m.ty, 1],
    xyuv,
    colors,
    FixedArray::from_array(plan.indices),
  )
  let buffer = @math.Size(
    cc_framebuffer_width().to_double(),
    cc_framebuffer_height().to_double(),
  )
  for op in plan.ops {
    match op {
      SetClip(None) => cc_scissor(0, 0, 0, 0, 0)
      SetClip(Some(r)) => {
        let (x, y, w, h) = @render.scissor_pixels(plan.view, r, buffer)
        cc_scissor(1, x, y, w, h)
      }
      SetStencil(Off) => cc_stencil(0, 0, 0.0)
      SetStencil(Write(level~, alpha_threshold~)) =>
        cc_stencil(1, level, alpha_threshold)
      SetStencil(Erase(level~, alpha_threshold~)) =>
        cc_stencil(2, level, alpha_threshold)
      SetStencil(Test(level~)) => cc_stencil(3, level, 0.0)
      Draw(material~, first~, count~) => {
        let slot = match material.texture {
          Some(h) if self.textures.contains(h) => h.index()
          _ => -1
        }
        let blend = match material.blend {
          Normal => 0
          Additive => 1
          Multiply => 2
          Opaque => 3
        }
        let filter = match material.filter {
          Linear => 0
          Nearest => 1
        }
        cc_draw(slot, blend, filter, first, count)
      }
    }
  }
  cc_end()
}

///|
/// Print a line to standard output.
pub fn log(msg : String) -> Unit {
  println(msg)
}

///|
/// Read a text file (path relative to the working directory) and pass its
/// contents to `on_done` — the native twin of the browser's `fetch_text`.
pub fn fetch_text(
  url : String,
  on_done : (String) -> Unit,
  on_error? : (String) -> Unit,
) -> Unit {
  let ok : FixedArray[Int32] = [0]
  let data = cc_read_file(c_string(url), ok)
  if ok[0] == 1 {
    on_done(@utf8.decode_lossy(data))
  } else {
    let msg = "could not read \{url}"
    match on_error {
      Some(f) => f(msg)
      None => log(msg)
    }
  }
}

///|
/// Close the window (ends `run_game`).
pub fn quit() -> Unit {
  cc_quit()
}
