///|
/// Split off any `?query` or `#fragment` suffix so path normalization and
/// directory resolution never corrupt query/fragment parameters.
fn split_query_frag(path : String) -> (String, String) {
  let mut cut = -1
  for i in 0..<path.length() {
    let c = path.code_unit_at(i)
    if c == '?' || c == '#' {
      cut = i
      break
    }
  }
  if cut < 0 {
    (path, "")
  } else {
    (path[:cut].to_owned(), path[cut:].to_owned())
  }
}

///|
/// Split a URL into `(scheme_and_authority, path)` when it starts with
/// `http://` or `https://`, e.g. `("https://cdn.example.com", "/a/b.png")`.
fn split_url_prefix(path : String) -> (String, String)? {
  let scheme_len = if path.has_prefix("http://") {
    7
  } else if path.has_prefix("https://") {
    8
  } else {
    return None
  }
  let mut slash = -1
  for i in scheme_len..<path.length() {
    if path.code_unit_at(i) == '/' {
      slash = i
      break
    }
  }
  if slash < 0 {
    Some((path, ""))
  } else {
    Some((path[:slash].to_owned(), path[slash:].to_owned()))
  }
}

///|
fn normalize_segments(path : String) -> String {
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
/// Normalize path separators (`\` → `/`) and collapse `.` / `..` segments so
/// equivalent paths deduplicate to the same cache key. Preserves leading `/`,
/// `http(s)://host` prefixes, and `?query`/`#fragment` suffixes.
pub fn normalize_path(path : String) -> String {
  if path.has_prefix("data:") {
    return path
  }
  let (core, suffix) = split_query_frag(path)
  match split_url_prefix(core) {
    Some((prefix, rest)) =>
      if rest.is_empty() {
        prefix + suffix
      } else {
        prefix + normalize_segments(rest) + suffix
      }
    None => normalize_segments(core) + suffix
  }
}

///|
/// Resolve a relative or root-relative asset path `rel` against `base_file`
/// (RFC 3986 style: strips `base_file`'s query/fragment, preserves URL origin
/// for root-relative `/...` paths, and keeps `rel`'s query/fragment).
pub fn resolve_path(base_file : String, rel : String) -> String {
  if rel.is_empty() ||
    rel.has_prefix("http://") ||
    rel.has_prefix("https://") ||
    rel.has_prefix("data:") {
    return normalize_path(rel)
  }
  let (base_core, _) = split_query_frag(base_file)
  let (rel_core, rel_suffix) = split_query_frag(rel)
  match split_url_prefix(base_core) {
    Some((prefix, rest)) => {
      if rel_core.has_prefix("/") {
        return prefix + normalize_segments(rel_core) + rel_suffix
      }
      let base_dir = if rest.is_empty() {
        "/"
      } else {
        let parts = rest.replace_all(old="\\", new="/").split("/").collect()
        let dir_parts : Array[String] = []
        for i in 0..<(parts.length() - 1) {
          let seg = parts[i].to_owned()
          if !seg.is_empty() {
            dir_parts.push(seg)
          }
        }
        if dir_parts.is_empty() {
          "/"
        } else {
          "/" + dir_parts.join("/") + "/"
        }
      }
      prefix + normalize_segments(base_dir + rel_core) + rel_suffix
    }
    None => {
      if rel_core.has_prefix("/") {
        return normalize_segments(rel_core) + rel_suffix
      }
      let norm_base = base_core.replace_all(old="\\", new="/")
      let rooted = norm_base.has_prefix("/")
      let base_parts = norm_base.split("/").collect()
      let dir_parts : Array[String] = []
      for i in 0..<(base_parts.length() - 1) {
        let seg = base_parts[i].to_owned()
        if !seg.is_empty() {
          dir_parts.push(seg)
        }
      }
      let joined = if dir_parts.is_empty() {
        if rooted {
          "/" + rel_core
        } else {
          rel_core
        }
      } else if rooted {
        "/" + dir_parts.join("/") + "/" + rel_core
      } else {
        dir_parts.join("/") + "/" + rel_core
      }
      normalize_segments(joined) + rel_suffix
    }
  }
}
