///|
fn match_segment_target(segment : String) -> String? {
  for target in supported_targets {
    if segment == target ||
      segment == "napi_mbt." + target + ".node" ||
      segment.has_suffix("." + target + ".node") ||
      segment == "artifacts-" + target ||
      segment.has_prefix("artifacts-" + target + "-") ||
      segment.has_prefix("artifacts-" + target + "_") {
      return Some(target)
    }
  }
  None
}

///|
fn detect_artifact_target(path : String) -> String? raise {
  let normalized = path.replace_all(old="\\", new="/")
  let segments = normalized.split("/").map(s => s.to_owned()).to_array()
  if segments.is_empty() {
    return None
  }
  // Prefer the leaf filename if it explicitly encodes the target.
  let leaf = segments[segments.length() - 1]
  if match_segment_target(leaf) is Some(target) {
    return Some(target)
  }
  // Otherwise inspect ancestor directory segments from innermost to outermost,
  // rejecting ambiguous paths that match multiple distinct targets.
  let mut matched : String? = None
  for i = segments.length() - 2; i >= 0; i = i - 1 {
    if match_segment_target(segments[i]) is Some(target) {
      match matched {
        None => matched = Some(target)
        Some(prev) if prev == target => ()
        Some(prev) =>
          fail(
            "Ambiguous native artifact path \{path}: matches both \{prev} and \{target}",
          )
      }
    }
  }
  matched
}

///|
async fn collect_artifacts(
  dir : String,
  from_dir : String?,
  output_dir : String?,
) -> Unit {
  let root = normalize_path(@fs.realpath(dir))
  let source = match from_dir {
    Some(path) =>
      if path.has_prefix("/") || (path.length() >= 2 && path[1] == ':') {
        normalize_path(path)
      } else {
        join_path(root, path)
      }
    None => join_path(root, "artifacts")
  }
  if !@fs.exists(source) || @fs.kind(source, follow_symlink=false) != Directory {
    fail("Artifacts source directory must be a real directory: \{source}")
  }
  let dest_root = output_path(root, output_dir)
  if @fs.exists(dest_root) &&
    @fs.kind(dest_root, follow_symlink=false) != Directory {
    fail("Artifacts output directory must be a real directory: \{dest_root}")
  }
  let found : Map[String, String] = Map([])
  async fn scan(
    path : String,
    relative : String,
    ancestors : Array[String],
  ) -> Unit {
    let canonical = @fs.realpath(path)
    if ancestors.contains(canonical) {
      fail("Cyclic artifacts directory: " + path)
    }
    let next_ancestors = ancestors.copy()
    next_ancestors.push(canonical)
    for name in @fs.readdir(path, sort=true) {
      let full = join_path(path, name)
      let rel = if relative.is_empty() { name } else { relative + "/" + name }
      let kind = @fs.kind(full, follow_symlink=false)
      if kind == Directory {
        scan(full, rel, next_ancestors)
      } else if kind == Regular {
        if name.has_suffix(".node") {
          guard detect_artifact_target(rel) is Some(target) else { continue }
          if found.contains(target) && found[target] != full {
            fail(
              "Duplicate native artifact for \{target}: \{found[target]} and \{full}",
            )
          }
          found[target] = full
        }
      } else {
        fail(
          "Symlinks and special files are not allowed in artifacts source: \{full}",
        )
      }
    }
  }
  scan(source, "", [])
  if found.is_empty() {
    fail("No recognized .node artifacts found in \{source}")
  }
  let targets = found.keys().to_array()
  targets.sort_by(lexical_compare)
  for target in targets {
    let src = found[target]
    let bytes = @fs.read_binary(src)
    validate_artifact(bytes, target)
    if target.has_prefix("linux-") {
      ignore(validate_linux_libc(bytes, target))
    }
    let out_dir = join_path(dest_root, target)
    if @fs.exists(out_dir) &&
      @fs.kind(out_dir, follow_symlink=false) != Directory {
      fail("Artifacts target output must be a real directory: \{out_dir}")
    }
    mkdirp(out_dir, recursive=true)
    let dst = join_path(out_dir, "napi_mbt.node")
    if @fs.exists(dst) && @fs.kind(dst, follow_symlink=false) != Regular {
      fail("Refusing to overwrite non-regular artifact target: \{dst}")
    }
    if normalize_path(@fs.realpath(src)) !=
      (if @fs.exists(dst) { normalize_path(@fs.realpath(dst)) } else { "" }) {
      write_file(dst, bytes)
    }
    println("[napi-mbt] collected \{target} -> \{dst}")
  }
  println("[napi-mbt] collected \{targets.length()} validated artifact(s)")
}
