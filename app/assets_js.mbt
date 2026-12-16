///|
/// Adapter implementing `@asset.AssetLoader` over `WebGpu`.
pub struct GpuLoader {
  priv gpu : Gpu
}

///|
/// Wrap `gpu` as an `@asset.AssetLoader`.
pub fn gpu_loader(gpu : Gpu) -> GpuLoader {
  { gpu, }
}

///|
/// Create an `@asset.Assets` manager backed by `gpu`.
pub fn assets(gpu : Gpu) -> @asset.Assets {
  @asset.Assets::new(gpu_loader(gpu))
}

///|
pub impl @asset.AssetLoader for GpuLoader with fn load_text(
  _self,
  path,
  on_done,
  on_err,
) {
  @web.fetch_text(path, on_done, on_error=msg => {
    on_err(@asset.classify_io_error(path, msg))
  })
}

///|
pub impl @asset.AssetLoader for GpuLoader with fn load_texture(
  self,
  path,
  on_done,
  on_err,
) {
  let handle_ref = Ref(None)
  let h = self.gpu.load_texture(path, on_ready=(h, info) => on_done(h, info), on_error=msg => {
    if handle_ref.val is Some(h) {
      self.gpu.destroy_texture(h)
    }
    on_err(@asset.classify_io_error(path, msg))
  })
  handle_ref.val = Some(h)
}

///|
pub impl @asset.AssetLoader for GpuLoader with fn destroy_texture(self, h) {
  self.gpu.destroy_texture(h)
}
