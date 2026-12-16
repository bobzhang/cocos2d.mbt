///|
/// The renderer for this platform: the desktop's sokol/Metal `NativeGpu`.
pub type Gpu = @native.NativeGpu

///|
/// Open the game's window, `width × height` points, titled `title`.
/// The window appears when `run_game` starts.
pub fn open(
  title~ : String = "cocos2d.mbt",
  width~ : Int32 = 960,
  height~ : Int32 = 640,
) -> Gpu raise {
  @native.NativeGpu::new(title~, width~, height~)
}

///|
/// Run the game loop in the window (see `@native.run_game`).
pub fn[E] run_game(
  gpu : Gpu,
  director : @director.Director[E],
  design~ : @math.Size,
  policy~ : @math.ResolutionPolicy = ShowAll,
  clear~ : @math.Color = @math.black,
  on_frame? : (Array[(@scene.NodeId, E)]) -> Unit,
) -> Unit {
  @native.run_game(gpu, director, design~, policy~, clear~, on_frame?)
}

///|
/// Log a line (standard output).
pub fn log(msg : String) -> Unit {
  @native.log(msg)
}

///|
/// Read a text file, relative to the working directory.
pub fn fetch_text(
  url : String,
  on_done : (String) -> Unit,
  on_error? : (String) -> Unit,
) -> Unit {
  @native.fetch_text(url, on_done, on_error?)
}

///|
/// Printable ASCII, the default character set for `system_font`.
pub let ascii : String = @native.ascii
