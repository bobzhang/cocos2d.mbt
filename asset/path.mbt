///|
/// Normalize path separators (`\` → `/`) and collapse `.` / `..` segments so
/// equivalent paths deduplicate to the same cache key.
pub fn normalize_path(path : String) -> String {
  if path.has_prefix("http://") ||
    path.has_prefix("https://") ||
    path.has_prefix("data:") {
    return path
  }
  let norm = path.replace_all(old="\\", new="/")
  let rooted = norm.has_prefix("/")
  let parts : Array[String] = []
  for raw in norm.split("/") {
    let seg = raw.to_owned()
    if seg.is_empty() || seg == "." {
      continue
    }
    if seg == ".." {
      if !parts.is_empty() && parts[parts.length() - 1] != ".." {
        let _ = parts.pop()
      } else if !rooted {
        parts.push("..")
      }
    } else {
      parts.push(seg)
    }
  }
  let joined = parts.join("/")
  if rooted {
    "/" + joined
  } else {
    joined
  }
}

///|
/// Resolve a relative asset path `rel` against the directory of `base_file`.
pub fn resolve_path(base_file : String, rel : String) -> String {
  if rel.is_empty() ||
    rel.has_prefix("/") ||
    rel.has_prefix("http://") ||
    rel.has_prefix("https://") ||
    rel.has_prefix("data:") {
    return normalize_path(rel)
  }
  let norm_base = base_file.replace_all(old="\\", new="/")
  let base_parts = norm_base.split("/").collect()
  let dir_parts : Array[String] = []
  for i in 0..<(base_parts.length() - 1) {
    dir_parts.push(base_parts[i].to_owned())
  }
  if dir_parts.is_empty() {
    normalize_path(rel)
  } else {
    normalize_path(dir_parts.join("/") + "/" + rel)
  }
}
