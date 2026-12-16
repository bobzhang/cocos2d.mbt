///|
pub suberror WebError {
  /// The page has no `<canvas>` with this id, or WebGL2 is unavailable.
  NoWebGL2(canvas_id~ : String)
}

///|
pub impl Show for WebError with fn output(self, logger) {
  match self {
    NoWebGL2(canvas_id~) =>
      logger.write_string(
        "no <canvas id=\"\{canvas_id}\"> with WebGL2 support on this page",
      )
  }
}

///|
/// A WebGL2 renderer drawing `RenderPlan`s into a `<canvas>`.
pub struct WebGpu {
  priv gl : Gl
  priv textures : @arena.Arena[@render.Texture]
}

///|
/// Attach to the `<canvas id=canvas_id>` element.
pub fn WebGpu::new(canvas_id : String) -> WebGpu raise WebError {
  let gl = gl_create(canvas_id)
  if gl_is_null(gl) {
    raise NoWebGL2(canvas_id~)
  }
  { gl, textures: @arena.Arena::new(), }
}

///|
/// The canvas size in CSS pixels — use it as the camera viewport. Also keeps
/// the drawing buffer at device resolution (handles resizes and HiDPI).
pub fn WebGpu::viewport(self : WebGpu) -> @math.Size {
  let s = gl_sync_size(self.gl)
  { width: s[0], height: s[1], }
}

///|
/// Create a texture from RGBA8 pixels (straight alpha, rows top to bottom).
pub fn WebGpu::create_texture(
  self : WebGpu,
  width : Int32,
  height : Int32,
  pixels : Bytes,
) -> @arena.Handle[@render.Texture] {
  let h = self.textures.insert({ width, height, })
  gl_texture_from_pixels(self.gl, h.index(), width, height, pixels)
  h
}

///|
/// Load an image (PNG, JPEG, …) from a URL. `on_ready` runs once it's on the
/// GPU; until then the handle draws as plain white.
pub fn WebGpu::load_texture(
  self : WebGpu,
  url : String,
  on_ready? : (@arena.Handle[@render.Texture], @render.Texture) -> Unit,
  on_error? : (String) -> Unit,
) -> @arena.Handle[@render.Texture] {
  let h = self.textures.insert({ width: 0, height: 0, })
  js_load_image(
    url,
    (img, w, ht) => {
      // The handle may have been destroyed (and its slot reused) while the
      // image was loading: only upload if it's still ours.
      if self.textures.replace(h, { width: w, height: ht, }) {
        match gl_texture_from_image(self.gl, h.index(), img) {
          "" => if on_ready is Some(f) { f(h, { width: w, height: ht, }) }
          err =>
            match on_error {
              Some(f) => f(err)
              None => js_log(err)
            }
        }
      }
    },
    msg => {
      match on_error {
        Some(f) => f(msg)
        None => js_log(msg)
      }
    },
  )
  h
}

///|
pub fn WebGpu::texture(
  self : WebGpu,
  h : @arena.Handle[@render.Texture],
) -> @render.Texture? {
  self.textures.get(h)
}

///|
pub fn WebGpu::destroy_texture(
  self : WebGpu,
  h : @arena.Handle[@render.Texture],
) -> Unit {
  if self.textures.remove(h) is Some(_) {
    gl_delete_texture(self.gl, h.index())
  }
}

///|
/// Draw a frame.
pub fn WebGpu::submit(self : WebGpu, plan : @render.RenderPlan) -> Unit {
  let packed = pack(plan)
  gl_begin(self.gl, packed.floats, packed.colors, packed.indices, packed.view, [
    plan.clear.r,
    plan.clear.g,
    plan.clear.b,
  ])
  let buf = gl_drawing_buffer_size(self.gl)
  let buffer_size : @math.Size = { width: buf[0], height: buf[1], }
  for op in plan.ops {
    match op {
      SetClip(None) => gl_scissor(self.gl, false, 0, 0, 0, 0)
      SetClip(Some(r)) => {
        let s = @render.scissor_pixels(plan.view, r, buffer_size)
        gl_scissor(self.gl, true, s.0, s.1, s.2, s.3)
      }
      SetStencil(Off) => gl_stencil(self.gl, 0, 0, 0.0)
      SetStencil(Write(level~, alpha_threshold~)) =>
        gl_stencil(self.gl, 1, level, alpha_threshold)
      SetStencil(Erase(level~, alpha_threshold~)) =>
        gl_stencil(self.gl, 2, level, alpha_threshold)
      SetStencil(Test(level~)) => gl_stencil(self.gl, 3, level, 0.0)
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
        gl_draw(self.gl, slot, blend, filter, first, count)
      }
    }
  }
}
