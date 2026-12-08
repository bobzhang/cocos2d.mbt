///|
struct Tex {
  w : Int32
}

///|
test "arena: insert, get, remove, stale handles" {
  let a : @arena.Arena[Tex] = @arena.Arena::new()
  let h1 = a.insert({ w: 1, })
  let h2 = a.insert({ w: 2, })
  debug_inspect(
    (h1, h2, a.length()),
    content=(
      #|(#0, #1, 2)
    ),
  )
  debug_inspect(
    a.get(h2).map(t => t.w),
    content=(
      #|Some(2)
    ),
  )
  debug_inspect(
    a.remove(h1).map(t => t.w),
    content=(
      #|Some(1)
    ),
  )
  debug_inspect(
    (a.contains(h1), a.remove(h1).map(t => t.w)),
    content=(
      #|(false, None)
    ),
  )
  let h3 = a.insert({ w: 3, }) // reuses slot 0 with a new generation
  debug_inspect(
    (h3, a.get(h1).map(t => t.w), a.get(h3).map(t => t.w)),
    content=(
      #|(#0.1, None, Some(3))
    ),
  )
  debug_inspect(
    a.iter().map(p => "\{p.0}=\{p.1.w}").collect(),
    content=(
      #|["#0.1=3", "#1=2"]
    ),
  )
}

///|
test "store: sparse set keyed by handles" {
  let a : @arena.Arena[Tex] = @arena.Arena::new()
  let s : @arena.Store[Tex, String] = @arena.Store::new()
  let h1 = a.insert({ w: 1, })
  let h2 = a.insert({ w: 2, })
  let h3 = a.insert({ w: 3, })
  s.set(h1, "one")
  s.set(h3, "three")
  s.set(h1, "uno")
  debug_inspect(
    (s.get(h1), s.get(h2), s.length()),
    content=(
      #|(Some("uno"), None, 2)
    ),
  )
  let _ = a.remove(h1)
  let h4 = a.insert({ w: 4, }) // same slot as h1, new generation
  debug_inspect(
    s.get(h4),
    content=(
      #|None
    ),
  ) // h1's entry doesn't leak to h4
  s.retain_alive(h => a.contains(h))
  debug_inspect(
    s.iter().map(p => "\{p.0}=\{p.1}").collect(),
    content=(
      #|["#2=three"]
    ),
  )
  s.set(h4, "four")
  debug_inspect(
    s.iter().map(p => "\{p.0}=\{p.1}").collect(),
    content=(
      #|["#2=three", "#0.1=four"]
    ),
  )
}

///|
test "arena: replace keeps the handle valid" {
  let a : @arena.Arena[Tex] = @arena.Arena::new()
  let h = a.insert({ w: 1, })
  debug_inspect(
    (a.replace(h, { w: 9, }), a.get(h).map(t => t.w)),
    content=(
      #|(true, Some(9))
    ),
  )
  let _ = a.remove(h)
  debug_inspect(
    a.replace(h, { w: 5, }),
    content=(
      #|false
    ),
  ) // stale
}
