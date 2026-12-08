///|
/// A sparse set mapping `Handle[K]` to `V`: O(1) insert/get/remove and
/// cache-friendly iteration over a dense array. Games use one store per kind
/// of per-node data (`Store[Node, Enemy]`, `Store[Node, Health]`), the
/// MoonBit replacement for subclassing nodes.
pub struct Store[K, V] {
  priv sparse : Array[Int32] // handle index -> dense index, or -1
  priv keys : Array[Handle[K]]
  priv values : Array[V]
}

///|
pub fn[K, V] Store::new() -> Store[K, V] {
  { sparse: [], keys: [], values: [], }
}

///|
fn[K, V] Store::slot(self : Store[K, V], h : Handle[K]) -> Int32? {
  guard self.sparse.get(h.index) is Some(d) && d >= 0 else { return None }
  if self.keys[d] == h {
    Some(d)
  } else {
    None
  }
}

///|
/// Insert or replace the value for `h`.
pub fn[K, V] Store::set(self : Store[K, V], h : Handle[K], value : V) -> Unit {
  match self.slot(h) {
    Some(d) => self.values[d] = value
    None => {
      while self.sparse.length() <= h.index {
        self.sparse.push(-1)
      }
      let d = self.sparse[h.index]
      if d >= 0 {
        // A stale handle from an earlier generation still owns this slot.
        ignore(self.remove_at(d))
      }
      self.sparse[h.index] = self.keys.length()
      self.keys.push(h)
      self.values.push(value)
    }
  }
}

///|
pub fn[K, V] Store::get(self : Store[K, V], h : Handle[K]) -> V? {
  self.slot(h).map(d => self.values[d])
}

///|
pub fn[K, V] Store::contains(self : Store[K, V], h : Handle[K]) -> Bool {
  self.slot(h) is Some(_)
}

///|
fn[K, V] Store::remove_at(self : Store[K, V], d : Int32) -> V {
  let last = self.keys.length() - 1
  let removed_key = self.keys[d]
  let v = self.values[d]
  if d != last {
    // Swap the last entry into the hole.
    self.keys[d] = self.keys[last]
    self.values[d] = self.values[last]
    self.sparse[self.keys[d].index] = d
  }
  let _ = self.keys.pop()
  let _ = self.values.pop()
  self.sparse[removed_key.index] = -1
  v
}

///|
pub fn[K, V] Store::remove(self : Store[K, V], h : Handle[K]) -> V? {
  self.slot(h).map(d => self.remove_at(d))
}

///|
pub fn[K, V] Store::length(self : Store[K, V]) -> Int32 {
  self.keys.length()
}

///|
/// Entries in dense order. Removing entries while iterating is not supported;
/// collect the keys first.
pub fn[K, V] Store::iter(self : Store[K, V]) -> Iter[(Handle[K], V)] {
  self.keys.iter().mapi((i, k) => (k, self.values[i]))
}

///|
/// Drop entries whose key is no longer alive (e.g. after nodes were destroyed).
pub fn[K, V] Store::retain_alive(
  self : Store[K, V],
  alive : (Handle[K]) -> Bool,
) -> Unit {
  let dead = self.keys.filter(k => !alive(k))
  for k in dead {
    let _ = self.remove(k)
  }
}
