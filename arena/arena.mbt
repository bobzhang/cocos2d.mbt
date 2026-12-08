///|
priv struct Slot[T] {
  mut gen : Int32
  mut value : T?
}

///|
/// A slot map: O(1) insert, lookup and removal through generational handles.
/// Freed slots are reused (most recently freed first).
pub struct Arena[T] {
  priv slots : Array[Slot[T]]
  priv free : Array[Int32]
  priv mut len : Int32
}

///|
pub fn[T] Arena::new() -> Arena[T] {
  { slots: [], free: [], len: 0, }
}

///|
pub fn[T] Arena::insert(self : Arena[T], value : T) -> Handle[T] {
  self.len += 1
  match self.free.pop() {
    Some(i) => {
      let slot = self.slots[i]
      slot.value = Some(value)
      { index: i, gen: slot.gen, }
    }
    None => {
      self.slots.push({ gen: 0, value: Some(value), })
      { index: self.slots.length() - 1, gen: 0, }
    }
  }
}

///|
pub fn[T] Arena::get(self : Arena[T], h : Handle[T]) -> T? {
  match self.slots.get(h.index) {
    Some({ gen, value, }) if gen == h.gen => value
    _ => None
  }
}

///|
pub fn[T] Arena::contains(self : Arena[T], h : Handle[T]) -> Bool {
  self.get(h) is Some(_)
}

///|
/// Overwrite the value behind a live handle, keeping the handle valid.
/// Returns `false` (and does nothing) if the handle is stale.
pub fn[T] Arena::replace(self : Arena[T], h : Handle[T], value : T) -> Bool {
  match self.slots.get(h.index) {
    Some(slot) if slot.gen == h.gen && slot.value is Some(_) => {
      slot.value = Some(value)
      true
    }
    _ => false
  }
}

///|
/// Remove and return the value; the handle (and copies of it) become stale.
pub fn[T] Arena::remove(self : Arena[T], h : Handle[T]) -> T? {
  guard self.slots.get(h.index) is Some(slot) && slot.gen == h.gen else {
    return None
  }
  guard slot.value is Some(v) else { return None }
  slot.value = None
  slot.gen += 1
  self.free.push(h.index)
  self.len -= 1
  Some(v)
}

///|
pub fn[T] Arena::length(self : Arena[T]) -> Int32 {
  self.len
}

///|
/// Live entries in slot order.
pub fn[T] Arena::iter(self : Arena[T]) -> Iter[(Handle[T], T)] {
  self.slots
  .iter()
  .mapi((i, s) => (i, s))
  .filter_map(p => {
    let (i, s) = p
    s.value.map(v => ({ index: i, gen: s.gen, }, v))
  })
}
