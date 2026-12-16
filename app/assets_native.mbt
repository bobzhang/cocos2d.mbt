///|
/// Adapter implementing `@asset.AssetLoader` over `NativeGpu`.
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
  @native.fetch_text(path, on_done, on_error=msg => {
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
  let failed = Ref(false)
  let h = self.gpu.load_texture(path, on_ready=(h, info) => on_done(h, info), on_error=msg => {
    failed.val = true
    on_err(@asset.classify_io_error(path, msg))
  })
  if failed.val {
    self.gpu.destroy_texture(h)
  }
}

///|
pub impl @asset.AssetLoader for GpuLoader with fn destroy_texture(self, h) {
  self.gpu.destroy_texture(h)
}
