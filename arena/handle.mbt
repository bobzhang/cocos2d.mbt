///|
/// A generational reference to a value in an `Arena[T]`.
///
/// Handles are plain values (two integers), so they never form reference
/// cycles and are cheap to copy and compare. The type parameter is a phantom:
/// a `Handle[Texture]` can't be passed where a `Handle[Font]` is expected.
/// When the value is removed, its slot's generation is bumped, so old handles
/// are detected as stale instead of dangling.
#warnings("-unused_type_variable")
pub struct Handle[T] {
  priv index : Int32
  priv gen : Int32
}

///|
// Implemented by hand: deriving would require `T : Eq`, but `T` is a phantom.
pub impl[T] Eq for Handle[T] with fn equal(a, b) {
  a.index == b.index && a.gen == b.gen
}

///|
pub impl[T] Hash for Handle[T] with fn hash_combine(self, hasher) {
  hasher.combine_int(self.index)
  hasher.combine_int(self.gen)
}

///|
/// Orders by slot, then generation.
pub impl[T] Compare for Handle[T] with fn compare(a, b) {
  match a.index.compare(b.index) {
    0 => a.gen.compare(b.gen)
    c => c
  }
}

///|
/// Prints as `#index` (generation 0) or `#index.gen`.
pub impl[T] Show for Handle[T] with fn output(self, logger) {
  logger.write_string("#\{self.index}")
  if self.gen != 0 {
    logger.write_string(".\{self.gen}")
  }
}

///|
pub impl[T] @debug.Debug for Handle[T] with fn to_repr(self) {
  @debug.Repr::literal(Show::to_string(self))
}

///|
/// Slot index; stable for the handle's lifetime, useful for dense side tables.
pub fn[T] Handle::index(self : Handle[T]) -> Int32 {
  self.index
}

///|
pub fn[T] Handle::generation(self : Handle[T]) -> Int32 {
  self.gen
}

///|
/// Re-type a handle (e.g. between a public phantom type and an internal one).
/// Only meaningful when both types index the same arena.
pub fn[T, U] Handle::cast(self : Handle[T]) -> Handle[U] {
  { index: self.index, gen: self.gen, }
}

///|
/// Build a handle from raw parts, e.g. for backend-assigned ids in tests.
pub fn[T] Handle::from_raw(index : Int32, gen~ : Int32 = 0) -> Handle[T] {
  { index, gen, }
}
