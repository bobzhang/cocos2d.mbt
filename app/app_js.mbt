///|
/// The renderer for this platform: the browser's WebGL2 `WebGpu`.
pub type Gpu = @web.WebGpu

///|
/// Open the game's surface: here, the page's `<canvas id="game">` (`title`
/// and the size are for desktop windows and ignored in the browser).
pub fn open(
  title~ : String = "cocos2d.mbt",
  width~ : Int32 = 960,
  height~ : Int32 = 640,
) -> Gpu raise {
  ignore((title, width, height))
  @web.WebGpu::new("game")
}

///|
/// Run the game loop (see `@web.run_game`).
pub fn[E] run_game(
  gpu : Gpu,
  director : @director.Director[E],
  design~ : @math.Size,
  policy~ : @math.ResolutionPolicy = ShowAll,
  clear~ : @math.Color = @math.black,
  on_frame? : (Array[(@scene.NodeId, E)]) -> Unit,
) -> Unit {
  @web.run_game(gpu, director, design~, policy~, clear~, on_frame?)
}

///|
/// Log a line (the browser console).
pub fn log(msg : String) -> Unit {
  @web.log(msg)
}

///|
/// Load a text file next to the page (`fetch`).
pub fn fetch_text(
  url : String,
  on_done : (String) -> Unit,
  on_error? : (String) -> Unit,
) -> Unit {
  @web.fetch_text(url, on_done, on_error?)
}

///|
/// Printable ASCII, the default character set for `system_font`.
pub let ascii : String = @web.ascii
