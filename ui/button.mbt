///|
priv struct ButtonState {
  scene : @scene.Scene
  node : @scene.NodeId
  normal : @scene.Visual
  pressed_visual : @scene.Visual?
  disabled_visual : @scene.Visual?
  normal_color : @math.Color
  pressed_color : @math.Color?
  disabled_color : @math.Color
  press_scale : Double
  on_click : () -> Unit
  mut enabled : Bool
  mut pressed : Bool
  mut active_pointer : Int32?
  mut rest_scale : @math.Vec2
}

///|
fn ButtonState::apply_appearance(self : ButtonState) -> Unit {
  let n = self.scene.node(self.node)
  if !self.enabled {
    match self.disabled_visual {
      Some(v) => {
        n.set_visual(v)
        n.set_color(self.normal_color)
      }
      None => {
        n.set_visual(self.normal)
        n.set_color(self.disabled_color)
      }
    }
    n.set_scale(self.rest_scale)
  } else if self.pressed {
    match self.pressed_visual {
      Some(v) => n.set_visual(v)
      None => n.set_visual(self.normal)
    }
    n.set_color(self.pressed_color.unwrap_or(self.normal_color))
    n.set_scale(self.rest_scale.scale(self.press_scale))
  } else {
    n.set_visual(self.normal)
    n.set_color(self.normal_color)
    n.set_scale(self.rest_scale)
  }
}

///|
/// Check whether world point `pos` hits the button's un-pressed bounds,
/// honoring visibility as well as all ancestor clips and stencil masks.
fn ButtonState::contains_world(self : ButtonState, pos : @math.Vec2) -> Bool {
  let n = self.scene.node(self.node)
  let cur_scale = n.scale()
  if self.pressed {
    n.set_scale(self.rest_scale)
  }
  let hit = self.scene.nodes_at(pos).contains(self.node)
  if self.pressed {
    n.set_scale(cur_scale)
  }
  hit
}

///|
fn ButtonState::handle(
  self : ButtonState,
  ev : @input.InputEvent,
) -> @input.Outcome {
  match ev {
    PointerDown(id~, ..) => {
      if !self.enabled {
        return Pass
      }
      if self.active_pointer == Some(id) {
        self.active_pointer = None
        self.pressed = false
        self.apply_appearance()
      } else if self.active_pointer is Some(_) {
        return Consume
      }
      self.active_pointer = Some(id)
      self.rest_scale = self.scene.node(self.node).scale()
      self.pressed = true
      self.apply_appearance()
      Consume
    }
    PointerMove(id~, pos~) => {
      guard self.active_pointer == Some(id) else { return Pass }
      if !self.enabled {
        self.active_pointer = None
        self.pressed = false
        self.apply_appearance()
        return Consume
      }
      let inside = self.contains_world(pos)
      if inside != self.pressed {
        self.pressed = inside
        self.apply_appearance()
      }
      Consume
    }
    PointerUp(id~, pos~) => {
      guard self.active_pointer == Some(id) else { return Pass }
      let clicked = self.enabled && self.contains_world(pos)
      self.active_pointer = None
      self.pressed = false
      self.apply_appearance()
      if clicked {
        (self.on_click)()
      }
      Consume
    }
    PointerCancel(id~) => {
      guard self.active_pointer == Some(id) else { return Pass }
      self.active_pointer = None
      self.pressed = false
      self.apply_appearance()
      Consume
    }
    _ => Pass
  }
}

///|
/// An interactive button widget (cocos `ui::Button`) built from a scene node
/// (image, `NineSlice`, or solid), an optional centered label, press scaling,
/// disabled state, and pointer-claiming input via `@input.Input::on_node`.
pub struct Button {
  node : @scene.NodeId
  priv input : @input.Input
  priv listener : @input.ListenerId
  priv state : ButtonState
  priv label_node : @scene.NodeId?
  priv label : @text.Label?
}

///|
/// Spawn a button in `scene` and attach its pointer listener to `input`.
pub fn Button::Button(
  scene : @scene.Scene,
  input : @input.Input,
  visual~ : @scene.Visual,
  pressed? : @scene.Visual,
  disabled? : @scene.Visual,
  pos~ : @math.Vec2 = @math.zero,
  size? : @math.Size,
  anchor~ : @math.Vec2 = { x: 0.5, y: 0.5, },
  parent? : @scene.NodeId,
  z~ : Int32 = 0,
  name~ : String = "",
  color~ : @math.Color = @math.white,
  pressed_color? : @math.Color,
  disabled_color~ : @math.Color = @math.Color(0.55, 0.55, 0.55),
  press_scale~ : Double = 0.94,
  font? : @text.FontFace,
  text~ : String = "",
  label_color~ : @math.Color = @math.white,
  enabled~ : Bool = true,
  while_paused~ : Bool = false,
  on_click~ : () -> Unit = () => (),
) -> Button {
  let node = scene.spawn(
    parent?,
    visual~,
    pos~,
    size?,
    anchor~,
    z~,
    name~,
    color~,
  )
  let actual_size = scene.node(node).size()
  let (label_node, label) : (@scene.NodeId?, @text.Label?) = match font {
    Some(face) => {
      let (ln, lbl) = face.spawn(
        scene,
        text,
        pos={ x: actual_size.width / 2.0, y: actual_size.height / 2.0, },
        anchor={ x: 0.5, y: 0.5, },
        align=Center,
        color=label_color,
        parent=node,
      )
      (Some(ln), Some(lbl))
    }
    None => (None, None)
  }
  let state : ButtonState = {
    scene,
    node,
    normal: visual,
    pressed_visual: pressed,
    disabled_visual: disabled,
    normal_color: color,
    pressed_color,
    disabled_color,
    press_scale,
    on_click,
    enabled,
    pressed: false,
    active_pointer: None,
    rest_scale: scene.node(node).scale(),
  }
  state.apply_appearance()
  let listener = input.on_node(node, ev => state.handle(ev), while_paused~)
  { node, input, listener, state, label_node, label, }
}

///|
pub fn Button::node(self : Button) -> @scene.NodeId {
  self.node
}

///|
pub fn Button::label_node(self : Button) -> @scene.NodeId? {
  self.label_node
}

///|
pub fn Button::is_enabled(self : Button) -> Bool {
  self.state.enabled
}

///|
pub fn Button::set_enabled(self : Button, enabled : Bool) -> Unit {
  if self.state.enabled == enabled {
    return
  }
  if !self.state.pressed {
    self.state.rest_scale = self.state.scene.node(self.node).scale()
  }
  self.state.enabled = enabled
  if !enabled {
    self.state.active_pointer = None
    self.state.pressed = false
  }
  self.state.apply_appearance()
}

///|
pub fn Button::is_pressed(self : Button) -> Bool {
  self.state.pressed
}

///|
/// Cancel any active press gesture and restore the button's un-pressed state.
pub fn Button::cancel(self : Button) -> Unit {
  if self.state.active_pointer is Some(_) || self.state.pressed {
    self.state.active_pointer = None
    self.state.pressed = false
    self.state.apply_appearance()
  }
}

///|
/// Update the button's label text (no-op if created without a `font`).
pub fn Button::set_text(self : Button, text : String) -> Unit {
  if self.label is Some(lbl) && self.label_node is Some(ln) {
    lbl.set_text(self.state.scene, ln, text)
  }
}

///|
/// Remove the button's input listener and destroy its scene subtree.
pub fn Button::destroy(self : Button) -> Unit {
  self.input.remove(self.listener)
  self.state.scene.destroy(self.node)
}
