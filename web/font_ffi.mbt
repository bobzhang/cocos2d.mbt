///|
/// Render `chars` in a CSS font into a white-on-transparent atlas, upload it
/// to texture `slot`, and return the metrics flattened:
/// `[line_height, base, page_w, page_h, then per glyph: code, x, y, w, h,
/// x_offset, y_offset, advance]` — all in pixels of the rendered size.
extern "js" fn js_system_font(
  g : Gl,
  slot : Int32,
  css_font : String,
  chars : String,
) -> FixedArray[Double] =
  #|(g, slot, cssFont, chars) => {
  #|  const canvas = document.createElement("canvas");
  #|  let ctx = canvas.getContext("2d");
  #|  const setup = () => {
  #|    ctx.font = cssFont;
  #|    // Explicit, so a right-to-left page doesn't shift glyphs in their cells.
  #|    ctx.direction = "ltr";
  #|    ctx.textAlign = "left";
  #|    ctx.textBaseline = "alphabetic";
  #|    ctx.fillStyle = "#fff";
  #|  };
  #|  setup();
  #|  const probe = ctx.measureText("Mg");
  #|  const ascent = Math.ceil(probe.fontBoundingBoxAscent ?? probe.actualBoundingBoxAscent * 1.2);
  #|  const descent = Math.ceil(probe.fontBoundingBoxDescent ?? probe.actualBoundingBoxDescent * 1.5);
  #|  const lineHeight = ascent + descent;
  #|  // Each glyph box gets a 1-px bleed margin (antialiased edges reach past
  #|  // the measured box), and boxes are 3 px apart.
  #|  const bleed = 1, pad = 3;
  #|  const maxTex = g.gl.getParameter(g.gl.MAX_TEXTURE_SIZE) || 2048;
  #|  const maxW = Math.min(2048, maxTex);
  #|  const glyphs = [];
  #|  let x = pad, y = pad, rowH = 0, pageW = 0;
  #|  for (const ch of chars) {
  #|    const m = ctx.measureText(ch);
  #|    const left = Math.ceil(m.actualBoundingBoxLeft) + bleed, right = Math.ceil(m.actualBoundingBoxRight) + bleed;
  #|    const asc = Math.ceil(m.actualBoundingBoxAscent) + bleed, desc = Math.ceil(m.actualBoundingBoxDescent) + bleed;
  #|    const w = Math.max(0, left + right), h = Math.max(0, asc + desc);
  #|    if (x + w + pad > maxW) { x = pad; y += rowH + pad; rowH = 0; }
  #|    glyphs.push({ code: ch.codePointAt(0), x, y, w, h, left, asc, adv: m.width });
  #|    x += w + pad; rowH = Math.max(rowH, h); pageW = Math.max(pageW, x);
  #|  }
  #|  const pageH = y + rowH + pad;
  #|  if (pageH > maxTex) return []; // too big: the caller retries smaller
  #|  canvas.width = Math.max(1, pageW); canvas.height = Math.max(1, pageH);
  #|  ctx = canvas.getContext("2d"); // resizing resets the context state
  #|  setup();
  #|  for (const q of glyphs) ctx.fillText(String.fromCodePoint(q.code), q.x + q.left, q.y + q.asc);
  #|  if (g.lost) g.sources[slot] = { img: canvas };
  #|  else {
  #|    const err = g.upload(slot, { img: canvas });
  #|    if (err) console.warn("cocos2d.mbt: font atlas upload failed: " + err);
  #|  }
  #|  const out = [lineHeight, ascent, canvas.width, canvas.height];
  #|  for (const q of glyphs) out.push(q.code, q.x, q.y, q.w, q.h, -q.left, ascent - q.asc, q.adv);
  #|  return out;
  #|}
