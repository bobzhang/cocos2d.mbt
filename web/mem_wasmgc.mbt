// Linear-memory staging buffer and binary packing for the `wasm-gc` backend.
//
// In MoonBit's `wasm-gc` backend, GC objects (`FixedArray`, `Bytes`, structs)
// are opaque to JavaScript, while linear memory (`WebAssembly.Memory`) is
// shared directly as a zero-copy `ArrayBuffer` (re-wrapped into `TypedArray`
// views whenever `memory.grow` detaches the previous buffer).
//
// Layout:
//   [0..16)     Fixed 16-byte scratch for 2×f64 out-parameters (viewport/buffer size).
//   [256..)     8-byte-aligned dynamic staging area for vertices, indices,
//               RGBA8 textures, Float32 PCM samples, and font metrics.

///|
const OUT_SCRATCH_PTR : Int32 = 0

///|
const STAGING_BASE : Int32 = 256

///|
const WASM_PAGE_BYTES : Int32 = 65536

///|
extern "wasm" fn mem_size_pages() -> Int32 =
  #|(func (result i32) (memory.size))

///|
extern "wasm" fn mem_grow_pages(delta : Int32) -> Int32 =
  #|(func (param i32) (result i32) (memory.grow (local.get 0)))

///|
extern "wasm" fn mem_store_u8(addr : Int32, val : Int32) -> Unit =
  #|(func (param i32) (param i32) (i32.store8 (local.get 0) (local.get 1)))

///|
extern "wasm" fn mem_store_i32(addr : Int32, val : Int32) -> Unit =
  #|(func (param i32) (param i32) (i32.store (local.get 0) (local.get 1)))

///|
extern "wasm" fn mem_store_f32(addr : Int32, val : Float) -> Unit =
  #|(func (param i32) (param f32) (f32.store (local.get 0) (local.get 1)))

///|
extern "wasm" fn mem_load_f64(addr : Int32) -> Double =
  #|(func (param i32) (result f64) (f64.load (local.get 0)))

///|
/// Ensure linear memory has at least `needed_bytes` bytes, growing by the
/// minimum number of 64 KiB pages required. Returns `true` on success,
/// `false` if negative or if `memory.grow` fails (OOM).
fn mem_ensure(needed_bytes : Int32) -> Bool {
  if needed_bytes < 0 {
    return false
  }
  let cur_pages = mem_size_pages()
  let cur_bytes = cur_pages * WASM_PAGE_BYTES
  if needed_bytes <= cur_bytes {
    return true
  }
  let extra_bytes = needed_bytes - cur_bytes
  let extra_pages = (extra_bytes - 1) / WASM_PAGE_BYTES + 1
  mem_grow_pages(extra_pages) != -1
}

///|
/// Ensure linear memory can hold `byte_len` bytes at `STAGING_BASE` and return
/// `STAGING_BASE`. Aborts if memory cannot grow.
fn mem_staging(byte_len : Int32) -> Int32 {
  let len = if byte_len < 0 { 0 } else { byte_len }
  if !mem_ensure(STAGING_BASE + len) {
    abort("web/wasmgc: linear memory grow failed for \{len} bytes")
  }
  STAGING_BASE
}

///|
/// Pack frame data into linear memory starting at `STAGING_BASE`:
/// - `mat_ptr` (48 bytes): 9×f32 column-major view matrix + 3×f32 clear RGB
/// - `v_ptr` (`v_count * 20` bytes): interleaved 20-byte vertices (4×f32 + i32 RGBA8)
/// - `i_ptr` (`i_count * 4` bytes): packed u32 indices
/// Returns `(mat_ptr, v_ptr, v_count, i_ptr, i_count)`.
fn pack_frame_to_mem(
  floats : FixedArray[Double],
  colors : FixedArray[Int32],
  indices : FixedArray[Int32],
  view : FixedArray[Double],
  clear : FixedArray[Double],
) -> (Int32, Int32, Int32, Int32, Int32) {
  let v_count = colors.length()
  let i_count = indices.length()
  let mat_bytes = 48 // (9 view + 3 clear) * 4
  let v_bytes = v_count * 20
  let i_bytes = i_count * 4
  let mat_ptr = mem_staging(mat_bytes + v_bytes + i_bytes)
  let v_ptr = mat_ptr + mat_bytes
  let i_ptr = v_ptr + v_bytes
  // 9 floats view matrix (column-major)
  let view_len = if view.length() < 9 { view.length() } else { 9 }
  for k = 0; k < view_len; k = k + 1 {
    mem_store_f32(mat_ptr + k * 4, Float::from_double(view[k]))
  }
  for k = view_len; k < 9; k = k + 1 {
    mem_store_f32(mat_ptr + k * 4, Float::from_double(0.0))
  }
  // 3 floats clear color RGB
  let clear_len = if clear.length() < 3 { clear.length() } else { 3 }
  for k = 0; k < clear_len; k = k + 1 {
    mem_store_f32(mat_ptr + (9 + k) * 4, Float::from_double(clear[k]))
  }
  for k = clear_len; k < 3; k = k + 1 {
    mem_store_f32(mat_ptr + (9 + k) * 4, Float::from_double(0.0))
  }
  // Interleaved vertices: x, y, u, v (f32) + color (packed RGBA8 i32) = 20 bytes
  for i = 0; i < v_count; i = i + 1 {
    let dst = v_ptr + i * 20
    let src = i * 4
    mem_store_f32(dst, Float::from_double(floats[src]))
    mem_store_f32(dst + 4, Float::from_double(floats[src + 1]))
    mem_store_f32(dst + 8, Float::from_double(floats[src + 2]))
    mem_store_f32(dst + 12, Float::from_double(floats[src + 3]))
    mem_store_i32(dst + 16, colors[i])
  }
  // u32 indices
  for i = 0; i < i_count; i = i + 1 {
    mem_store_i32(i_ptr + i * 4, indices[i])
  }
  (mat_ptr, v_ptr, v_count, i_ptr, i_count)
}

///|
/// Copy `Bytes` (e.g. RGBA8 pixels) into linear memory staging area.
/// Returns `(ptr, byte_len)`.
fn pack_bytes_to_mem(bytes : Bytes) -> (Int32, Int32) {
  let len = bytes.length()
  let ptr = mem_staging(len)
  let mut i = 0
  while i + 4 <= len {
    let w = bytes[i].to_int() |
      (bytes[i + 1].to_int() << 8) |
      (bytes[i + 2].to_int() << 16) |
      (bytes[i + 3].to_int() << 24)
    mem_store_i32(ptr + i, w)
    i += 4
  }
  while i < len {
    mem_store_u8(ptr + i, bytes[i].to_int())
    i += 1
  }
  (ptr, len)
}

///|
/// Copy `FixedArray[Float]` (e.g. PCM samples) into linear memory staging area.
/// Returns `(ptr, count)`.
fn pack_f32s_to_mem(samples : FixedArray[Float]) -> (Int32, Int32) {
  let count = samples.length()
  let ptr = mem_staging(count * 4)
  for i = 0; i < count; i = i + 1 {
    mem_store_f32(ptr + i * 4, samples[i])
  }
  (ptr, count)
}

///|
/// Read `count` `Double` values from linear memory starting at 8-byte-aligned `ptr`.
fn read_f64s_from_mem(ptr : Int32, count : Int32) -> FixedArray[Double] {
  if count <= 0 {
    return []
  }
  let out = FixedArray::make(count, 0.0)
  for i = 0; i < count; i = i + 1 {
    out[i] = mem_load_f64(ptr + i * 8)
  }
  out
}
