///|
/// A keyboard key. Printable keys are `Char` (letters lower-cased).
#derive(Debug, Eq, Hash, Compare)
pub(all) enum Key {
  Left
  Right
  Up
  Down
  Space
  Enter
  Escape
  Tab
  Backspace
  Shift
  Control
  Alt
  Char(Char)
  /// Anything else, by its platform name (e.g. `"F1"`).
  Other(String)
}

///|
/// Input from the platform. Positions are in **world** coordinates by the
/// time listeners see them (the `Director` converts from screen pixels).
/// `id` tells simultaneous pointers (fingers, mouse) apart.
#derive(Debug, Eq)
pub(all) enum InputEvent {
  PointerDown(id~ : Int32, pos~ : @math.Vec2)
  /// A pressed pointer moved. Only its claimer (see `Outcome::Consume`)
  /// receives it.
  PointerMove(id~ : Int32, pos~ : @math.Vec2)
  PointerUp(id~ : Int32, pos~ : @math.Vec2)
  /// The gesture was interrupted (a system gesture, the window lost focus,
  /// the claiming node was hidden).
  PointerCancel(id~ : Int32)
  /// A pointer moved with no button pressed (mouse hover). Hit-tested like a
  /// press, never claimed.
  PointerHover(id~ : Int32, pos~ : @math.Vec2)
  KeyDown(Key, repeat~ : Bool)
  KeyUp(Key)
  Wheel(delta~ : @math.Vec2, pos~ : @math.Vec2)
}

///|
/// The event's position, if it has one.
pub fn InputEvent::pos(self : InputEvent) -> @math.Vec2? {
  match self {
    PointerDown(pos~, ..)
    | PointerMove(pos~, ..)
    | PointerUp(pos~, ..)
    | PointerHover(pos~, ..)
    | Wheel(pos~, ..) => Some(pos)
    PointerCancel(_) | KeyDown(_) | KeyUp(_) => None
  }
}

///|
/// The same event with its position transformed by `f` (e.g. screen → world).
pub fn InputEvent::map_pos(
  self : InputEvent,
  f : (@math.Vec2) -> @math.Vec2,
) -> InputEvent {
  match self {
    PointerDown(id~, pos~) => PointerDown(id~, pos=f(pos))
    PointerMove(id~, pos~) => PointerMove(id~, pos=f(pos))
    PointerUp(id~, pos~) => PointerUp(id~, pos=f(pos))
    PointerHover(id~, pos~) => PointerHover(id~, pos=f(pos))
    Wheel(delta~, pos~) => Wheel(delta~, pos=f(pos))
    PointerCancel(_) | KeyDown(_) | KeyUp(_) => self
  }
}

///|
/// What a listener did with an event.
#derive(Debug, Eq)
pub(all) enum Outcome {
  /// Not interested: lower-priority listeners get it too.
  Pass
  /// Handled: nobody else gets it. On `PointerDown` this also **claims** the
  /// pointer: its moves and its final up or cancel go only to this listener,
  /// wherever the pointer goes (dragging off a button still releases it).
  /// Moves and ups of unclaimed pointers go to nobody, as in cocos2d-x.
  Consume
}

///|
/// Who hears an event first.
#derive(Debug, Eq)
pub(all) enum Priority {
  /// Before any node, lowest number first (global shortcuts, debug keys).
  Early(Int32)
  /// Attached to a node: front-most node first. Pointer events only reach it
  /// when the pointer is over the node's rectangle.
  Node(@scene.NodeId)
  /// After every node, lowest number first (e.g. "tap anywhere else").
  Late(Int32)
}
