///|
priv struct LogBehavior {
  tag : String
  log : Array[String]
  speed : Double
}

///|
impl @scene.Behavior for LogBehavior with fn on_enter(self, scene, id) {
  self.log.push("\{self.tag}:enter:\{scene.node(id).name()}")
}

///|
impl @scene.Behavior for LogBehavior with fn on_update(self, scene, id, dt) {
  let p = scene.node(id).pos()
  scene.node(id).set_pos(@math.Vec2(p.x + self.speed * dt, p.y))
  self.log.push("\{self.tag}:update")
}

///|
impl @scene.Behavior for LogBehavior with fn on_exit(self, scene, id) {
  let p = scene.node(id).pos()
  self.log.push("\{self.tag}:exit:\{scene.node(id).name()}@\{p.x}")
}

///|
test "behavior lifecycle: enter, update, destroy subtree exits children first" {
  let s = @scene.Scene::new()
  let log = []
  let parent = s.spawn(name="parent", pos=@math.Vec2(10, 0))
  let child = s.spawn(parent~, name="child", pos=@math.Vec2(5, 0))
  let _ = s.add_behavior(parent, LogBehavior::{ tag: "p", log, speed: 20.0, })
  let _ = s
    .node(child)
    .add_behavior(LogBehavior::{ tag: "c", log, speed: 10.0, })
  s.update(0.5)
  s.destroy(parent)
  s.update(0.5)
  debug_inspect(
    (log, s.behavior_count()),
    content=(
      #|(
      #|  [
      #|    "p:enter:parent",
      #|    "c:enter:child",
      #|    "p:update",
      #|    "c:update",
      #|    "c:exit:child@10",
      #|    "p:exit:parent@20",
      #|  ],
      #|  0,
      #|)
    ),
  )
}

///|
test "behavior remove_behavior and Scene::exit run on_exit once" {
  let s = @scene.Scene::new()
  let log = []
  let a = s.spawn(name="a")
  let b = s.spawn(name="b")
  let bid = s.add_behavior(a, LogBehavior::{ tag: "a", log, speed: 0.0, })
  let _ = s.add_behavior(b, LogBehavior::{ tag: "b", log, speed: 0.0, })
  s.remove_behavior(bid)
  s.remove_behavior(bid) // idempotent
  s.exit()
  s.exit() // idempotent
  debug_inspect(
    (log, s.behavior_count()),
    content=(
      #|(["a:enter:a", "b:enter:b", "a:exit:a@0", "b:exit:b@0"], 0)
    ),
  )
}

///|
priv struct SelfDestructBehavior {
  log : Array[String]
}

///|
impl @scene.Behavior for SelfDestructBehavior with fn on_update(
  self,
  scene,
  id,
  _dt,
) {
  self.log.push("updating")
  scene.destroy(id)
}

///|
impl @scene.Behavior for SelfDestructBehavior with fn on_exit(self, scene, id) {
  self.log.push("exiting")
  scene.destroy(id) // re-entrant destroy must not double-exit
}

///|
test "behavior destroying its own node and re-entrant destroy in on_exit" {
  let s = @scene.Scene::new()
  let log = []
  let n = s.spawn(name="n")
  let _ = s.add_behavior(n, SelfDestructBehavior::{ log, })
  s.update(0.1)
  debug_inspect(
    (log, s.is_alive(n), s.behavior_count()),
    content=(
      #|(["updating", "exiting"], false, 0)
    ),
  )
}
