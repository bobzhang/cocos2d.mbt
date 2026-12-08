///|
/// Forward the canvas's pointer and wheel events and the window's keyboard
/// events. Positions are CSS pixels from the canvas's top-left corner.
/// Pointer kinds: 0 down, 1 move (pressed), 2 up, 3 cancel, 4 hover.
/// Only the primary button drives presses (right-click doesn't drag, and
/// the canvas has no context menu).
extern "js" fn js_listen(
  g : Gl,
  on_pointer : (Int32, Int32, Double, Double) -> Unit,
  on_wheel : (Double, Double, Double, Double) -> Unit,
  on_key : (Bool, Bool, String, String) -> Unit,
  on_blur : () -> Unit,
) -> Unit =
  #|(g, onPointer, onWheel, onKey, onBlur) => {
  #|  const c = g.canvas;
  #|  c.style.touchAction = "none"; // no browser panning/zooming on touch
  #|  const at = (e) => { const r = c.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  #|  const send = (kind, e) => { const [x, y] = at(e); onPointer(kind, e.pointerId, x, y); };
  #|  const pressed = new Set();
  #|  c.addEventListener("pointerdown", (e) => {
  #|    if (e.button !== 0) return;
  #|    try { c.setPointerCapture(e.pointerId); } catch (_) {}
  #|    e.preventDefault();
  #|    pressed.add(e.pointerId);
  #|    send(0, e);
  #|  });
  #|  c.addEventListener("pointermove", (e) => send(pressed.has(e.pointerId) ? 1 : 4, e));
  #|  c.addEventListener("pointerup", (e) => {
  #|    if (!pressed.delete(e.pointerId)) return;
  #|    send(2, e);
  #|  });
  #|  c.addEventListener("pointercancel", (e) => {
  #|    if (!pressed.delete(e.pointerId)) return;
  #|    send(3, e);
  #|  });
  #|  c.addEventListener("contextmenu", (e) => e.preventDefault());
  #|  c.addEventListener("wheel", (e) => {
  #|    e.preventDefault();
  #|    const [x, y] = at(e);
  #|    onWheel(e.deltaX, e.deltaY, x, y);
  #|  }, { passive: false });
  #|  const typing = (e) => {
  #|    const t = e.target;
  #|    return t && (t.isContentEditable || t.tagName === "INPUT" || t.tagName === "TEXTAREA");
  #|  };
  #|  const gameKeys = new Set(["ArrowLeft", "ArrowRight", "ArrowUp", "ArrowDown", "Space", "Tab"]);
  #|  window.addEventListener("keydown", (e) => {
  #|    if (typing(e)) return;
  #|    if (gameKeys.has(e.code)) e.preventDefault(); // don't scroll the page
  #|    onKey(true, e.repeat, e.code, e.key);
  #|  });
  #|  // Key-ups always go through, so a key can't stay "down" after focus
  #|  // moved into a text field.
  #|  window.addEventListener("keyup", (e) => onKey(false, false, e.code, e.key));
  #|  window.addEventListener("blur", () => { pressed.clear(); onBlur(); });
  #|}
