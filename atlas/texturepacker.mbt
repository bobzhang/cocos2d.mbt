///|
pub suberror AtlasError {
  BadJson(String)
  BadFrame(name~ : String, String)
}

///|
pub impl Show for AtlasError with fn output(self, logger) {
  match self {
    BadJson(msg) => logger.write_string("atlas: \{msg}")
    BadFrame(name~, msg) =>
      logger.write_string("atlas frame \"\{name}\": \{msg}")
  }
}

///|
fn num(j : Json?, what : String, name : String) -> Double raise AtlasError {
  match j {
    Some(Number(n, ..)) => n
    _ => raise BadFrame(name~, "`\{what}` is missing or not a number")
  }
}

///|
fn rect_of(
  j : Json?,
  what : String,
  name : String,
) -> @math.Rect raise AtlasError {
  guard j is Some(Object(o)) else {
    raise BadFrame(name~, "`\{what}` is missing")
  }
  @math.Rect(
    num(o.get("x"), what + ".x", name),
    num(o.get("y"), what + ".y", name),
    num(o.get("w"), what + ".w", name),
    num(o.get("h"), what + ".h", name),
  )
}

///|
fn frame_of(
  name : String,
  f : Map[String, Json],
) -> SpriteFrame raise AtlasError {
  let rect = rect_of(f.get("frame"), "frame", name)
  let rotated = f.get("rotated") is Some(True)
  let (offset, source_size) = match
    (f.get("spriteSourceSize"), f.get("sourceSize")) {
    (Some(_) as sss, Some(Object(src))) => {
      let r = rect_of(sss, "spriteSourceSize", name)
      (
        r.origin,
        @math.Size(
          num(src.get("w"), "sourceSize.w", name),
          num(src.get("h"), "sourceSize.h", name),
        ),
      )
    }
    _ => (@math.zero, rect.size)
  }
  { rect, rotated, offset, source_size, }
}

///|
/// Parse a TexturePacker JSON atlas — both the "Hash" (`frames` is an
/// object keyed by name) and "Array" (`frames` is a list with `filename`)
/// variants, with rotation and trimming.
pub fn parse_texturepacker(src : String) -> Atlas raise AtlasError {
  let json = @json.parse(src) catch {
    err => raise BadJson("not valid JSON (\{err})")
  }
  guard json is Object(root) else { raise BadJson("expected an object") }
  let (image, size) = match root.get("meta") {
    Some(Object(meta)) => {
      let image = match meta.get("image") {
        Some(String(s)) => s
        _ => ""
      }
      let size = match meta.get("size") {
        Some(Object(sz)) =>
          @math.Size(
            num(sz.get("w"), "meta.size.w", ""),
            num(sz.get("h"), "meta.size.h", ""),
          )
        _ => raise BadJson("meta.size is missing")
      }
      (image, size)
    }
    _ => raise BadJson("meta is missing")
  }
  let atlas = Atlas::new(image~, size~)
  match root.get("frames") {
    Some(Object(frames)) =>
      for name, f in frames {
        guard f is Object(fo) else { raise BadFrame(name~, "not an object") }
        atlas.add(name, frame_of(name, fo))
      }
    Some(Array(frames)) =>
      for f in frames {
        guard f is Object(fo) && fo.get("filename") is Some(String(name)) else {
          raise BadJson("array frame without a filename")
        }
        atlas.add(name, frame_of(name, fo))
      }
    _ => raise BadJson("frames is missing")
  }
  atlas
}
