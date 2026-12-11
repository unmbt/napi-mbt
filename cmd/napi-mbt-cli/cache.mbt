///|
type BuildLock

///|
#borrow(path, status)
extern "c" fn lock_file_raw(path : Bytes, status : Ref[Int32]) -> BuildLock = "napi_mbt_lock_file"

///|
#borrow(lock)
extern "c" fn BuildLock::close(lock : BuildLock) -> Unit = "napi_mbt_unlock_file"

///|
async fn project_lock(dir : String) -> BuildLock {
  let storage = dir + "/.napi-mbt"
  if @fs.exists(storage) && @fs.kind(storage, follow_symlink=false) != Directory {
    fail("Project .napi-mbt must be a real directory")
  }
  mkdirp(storage)
  if @fs.exists(storage + "/cache") &&
    @fs.kind(storage + "/cache", follow_symlink=false) != Directory {
    fail("Project cache must be a real directory")
  }
  let path = storage + "/cache.lock"
  if @fs.exists(path) && @fs.kind(path, follow_symlink=false) != Regular {
    fail("Build lock must be a regular file")
  }
  let status = Ref(0)
  let lock = lock_file_raw(@utf8.encode(path), status)
  if status.val != 0 {
    fail("Cannot lock build cache: OS status \{status.val}")
  }
  lock
}

///|
fn content_digest(bytes : Bytes) -> String {
  let mut value = 14695981039346656037UL
  for byte in bytes {
    value = (value ^ byte.to_uint64()) * 1099511628211UL
  }
  "\{bytes.length()}:" + value.to_string(radix=16)
}

///|
fn stable_json(value : Json) -> String {
  match value {
    Object(fields) => {
      let keys = fields.keys().to_array()
      keys.sort_by(lexical_compare)
      "{" +
      keys
      .map(key => Json(key).stringify() + ":" + stable_json(fields[key]))
      .join(",") +
      "}"
    }
    Array(values) => "[" + values.map(stable_json).join(",") + "]"
    _ => value.stringify()
  }
}

///|
let internal_generated_files : Array[String] = [
  "napi_exports.mbt", "napi_glue.c", "napi_manifest.json", "napi-mbt.schema.json",
  "napi_native_exports.mbt", "napi_native_tasks.mbt", ".napi-mbt/manifest.json",
  ".napi-mbt/schema.json",
]

///|
let consumer_generated_files : Array[String] = [
  "index.cjs", "index.mjs", "index.d.ts", "index.d.cts", "index.d.mts", "napi_workers.cjs",
  "napi_worker_entry.cjs",
]

///|
fn is_generated_output_path(
  key : String,
  out_dir~ : String = ".",
  source_dir~ : String = ".",
) -> Bool {
  if internal_generated_files.contains(key) {
    return true
  }
  let src_pref = source_prefix(source_dir)
  if !src_pref.is_empty() && key.has_prefix(src_pref) {
    let rel = key[src_pref.length():].to_owned()
    if [
        "napi_exports.mbt", "napi_glue.c", "napi_native_exports.mbt", "napi_native_tasks.mbt",
      ].contains(rel) {
      return true
    }
  }
  let prefix = out_prefix(out_dir)
  if prefix.is_empty() {
    consumer_generated_files.contains(key)
  } else {
    key.has_prefix(prefix) &&
    consumer_generated_files.contains(key[prefix.length():].to_owned())
  }
}

///|
async fn input_snapshot(
  dir : String,
  excluded : Array[String],
  conf? : Config,
) -> Json {
  let (out_dir, source_dir) = match conf {
    Some(c) => (c.out_dir, c.source_dir)
    None =>
      try {
        let c = config(dir)
        (c.out_dir, c.source_dir)
      } catch {
        _ => (".", ".")
      }
  }
  let files : Map[String, Json] = Map([])
  async fn walk(
    path : String,
    relative : String,
    ancestors : Array[String],
    mooncakes_depth : Int32,
    mooncakes_owner : String?,
    mooncakes_module : String?,
  ) -> Unit {
    let path = normalize_path(path)
    let canonical = @fs.realpath(path)
    if excluded.contains(canonical) {
      return
    }
    if ancestors.contains(canonical) {
      fail("Cyclic build input: " + path)
    }
    let parents = ancestors.copy()
    parents.push(canonical)
    for name in @fs.readdir(path, sort=true) {
      if ignored_build_directories.contains(name) {
        continue
      }
      let key = relative + name
      if is_generated_output_path(key, out_dir~, source_dir~) ||
        name.has_suffix(".mbti") ||
        name.has_suffix(".node") {
        continue
      }
      let full = join_path(path, name)
      let is_dir = @fs.kind(full) == Directory
      if is_ignored_mooncakes_entry(
          mooncakes_depth, mooncakes_module, name, is_dir,
        ) {
        continue
      }
      if is_dir {
        let (next_depth, next_owner, next_module) = next_mooncakes_state(
          mooncakes_depth, mooncakes_owner, mooncakes_module, name,
        )
        walk(full, key + "/", parents, next_depth, next_owner, next_module)
      } else if key == "package.json" {
        let pkg = read_object(full)
        files[key] = Json(
          stable_json(
            Json([
              pkg.get("name").unwrap_or(Json::null()),
              pkg.get("version").unwrap_or(Json::null()),
            ]),
          ),
        )
      } else {
        files[key] = Json(content_digest(@fs.read_binary(full)))
      }
    }
  }
  walk(dir, "", [], 0, None, None)
  Json(files)
}

///|
// Always construct the final overlay in a fresh staging directory. Synchronize
// only final bytes, so generation and async patching never churn cache mtimes.
async fn sync_cache_tree(
  source : String,
  destination : String,
  metadata : String,
) -> Unit {
  let source = normalize_path(source)
  let destination = normalize_path(destination)
  let metadata = normalize_path(metadata)
  let previous = if @fs.exists(metadata) {
    try {
      let value = read_object(metadata, required=true)
      for key, digest in value {
        if key.is_empty() ||
          key.has_prefix("/") ||
          key.contains("\\") ||
          key.contains(":") ||
          key.has_prefix("_build/") ||
          key.split("/").any(p => p == ".." || p == ".") ||
          !(digest is String(_)) {
          fail("Invalid cache metadata")
        }
      }
      value
    } catch {
      _ => {
        if @fs.exists(destination) {
          @fs.remove(destination, recursive=true)
        }
        Map([])
      }
    }
  } else {
    if @fs.exists(destination) {
      @fs.remove(destination, recursive=true)
    }
    Map([])
  }
  let current : Map[String, Json] = Map([])
  let invalidate_native = Ref(false)
  // Remove vanished inputs before copying, including a file replaced by a
  // directory. Only paths from validated cache metadata can be removed.
  for key, _ in previous {
    let src_key = join_path(source, key)
    if !@fs.exists(src_key) || @fs.kind(src_key) == Directory {
      let obsolete = join_path(destination, key)
      if @fs.exists(obsolete) {
        @fs.remove(obsolete)
      }
      if key.has_suffix(".h") || key.has_suffix(".hpp") {
        invalidate_native.val = true
      }
    }
  }
  async fn sync(relative : String) -> Unit {
    let dst_dir = if relative.is_empty() {
      destination
    } else {
      join_path(destination, relative)
    }
    let src_dir = if relative.is_empty() {
      source
    } else {
      join_path(source, relative)
    }
    if @fs.exists(dst_dir) &&
      @fs.kind(dst_dir, follow_symlink=false) != Directory {
      fail("Unexpected directory link in build cache")
    }
    mkdirp(dst_dir)
    for name in @fs.readdir(src_dir, sort=true) {
      let key = if relative.is_empty() { name } else { relative + "/" + name }
      let src = join_path(src_dir, name)
      let dst = join_path(dst_dir, name)
      if @fs.kind(src) == Directory {
        sync(key)
      } else {
        let bytes = @fs.read_binary(src)
        current[key] = Json(content_digest(bytes))
        if @fs.exists(dst) && @fs.kind(dst, follow_symlink=false) == Directory {
          @fs.remove(dst, recursive=true)
        }
        if @fs.exists(dst) && @fs.kind(dst, follow_symlink=false) != Regular {
          fail("Unexpected non-file in build cache: " + key)
        }
        if previous.get(key) != Some(current[key]) &&
          (key.has_suffix(".h") || key.has_suffix(".hpp")) {
          invalidate_native.val = true
        }
        if !@fs.exists(dst) || @fs.read_binary(dst) != bytes {
          if parent_dir(dst) is Some(parent) {
            mkdirp(parent)
          }
          write_file(dst, bytes)
        }
        if !windows() && @fs.can_execute(src) {
          @fs.chmod(dst, 0o755)
        }
      }
    }
  }
  sync("")
  let build_dir = join_path(destination, "_build")
  if invalidate_native.val && @fs.exists(build_dir) {
    @fs.remove(build_dir, recursive=true)
  }
  for key, _ in previous {
    let obsolete = join_path(destination, key)
    if !current.contains(key) && @fs.exists(obsolete) {
      @fs.remove(obsolete)
    }
  }
  write_json(metadata, Json(current))
}

///|
async fn cache_identity(
  dir : String,
  toolchain : NativeToolchain,
  target : String,
  mode : String,
) -> Json {
  let conf = config(dir)
  let runtime_source = if conf.runtime != "package" {
    "vendored"
  } else if @fs.exists(
      join_path(dir, ".mooncakes/unmbt/napi-mbt/runtime/moon.pkg"),
    ) {
    "mooncakes"
  } else if find_workspace_module(dir, "unmbt/napi-mbt") is Some(_) {
    "workspace"
  } else {
    "embedded"
  }
  {
    "schema": 1,
    "target": Json(target),
    "mode": Json(mode),
    "toolchain": toolchain.report,
    "config": read_object(join_path(dir, "napi-mbt.json")),
    "runtime": Json(@assets.runtime_version()),
    "packageRuntimeSource": Json(runtime_source),
    "hostInputs": toolchain_signature(
      dir,
      conf.builder,
      toolchain.report,
      source_dir=conf.source_dir,
    ),
    "adapter": Json(
      content_digest(@utf8.encode(@assets.files()["async/manifest.json"])),
    ),
  }
}

///|
async fn cache_fallback(dir : String) -> String? {
  let dir = normalize_path(dir)
  let mut source_dir = "."
  if @fs.exists(join_path(dir, "napi-mbt.json")) {
    let conf = config(dir) catch { _ => return None }
    source_dir = conf.source_dir
    if conf.runtime == "package" &&
      !@fs.exists(join_path(dir, ".mooncakes/unmbt/napi-mbt/runtime/moon.pkg")) &&
      find_workspace_module(dir, "unmbt/napi-mbt") is Some(_) {
      return Some("external workspace runtime dependency")
    }
  }
  for name in ["dev_build.mbt", "dev-build.mbt"] {
    if @fs.exists(join_path(dir, name)) {
      return Some(
        "custom build hook " + name + " may read inputs outside the project",
      )
    }
  }
  let pkg_path = join_path(source_path(dir, source_dir), "moon.pkg")
  if @fs.exists(pkg_path) {
    let pkg = read_text(pkg_path)
    if pkg.contains("${") ||
      pkg.contains("../") ||
      pkg.contains("pre-build") ||
      pkg.contains("pre_build") {
      return Some(
        "custom build variables, hooks or parent-directory inputs cannot be tracked reliably",
      )
    }
    // Relative project includes and standard system libraries use the tracked
    // source tree/toolchain. Explicit external include/library paths are opaque.
    if pkg.contains("-I/") ||
      pkg.contains("-L/") ||
      pkg.contains(":/") ||
      pkg.contains(":\\") {
      return Some("external native include/library path")
    }
  }
  async fn dependencies(
    path : String,
    ancestors : Array[String],
    mooncakes_depth : Int32,
    mooncakes_owner : String?,
    mooncakes_module : String?,
  ) -> String? {
    let canonical = @fs.realpath(path)
    if ancestors.contains(canonical) {
      fail("Cyclic build input: " + path)
    }
    let parents = ancestors.copy()
    parents.push(canonical)
    for name in @fs.readdir(path) {
      if ignored_build_directories.contains(name) {
        continue
      }
      let child = join_path(path, name)
      let is_dir = @fs.kind(child) == Directory
      if is_ignored_mooncakes_entry(
          mooncakes_depth, mooncakes_module, name, is_dir,
        ) {
        continue
      }
      if is_dir {
        let (next_depth, next_owner, next_module) = next_mooncakes_state(
          mooncakes_depth, mooncakes_owner, mooncakes_module, name,
        )
        if dependencies(child, parents, next_depth, next_owner, next_module)
          is Some(reason) {
          return Some(reason)
        }
      } else if name == "dev_build.mbt" || name == "dev-build.mbt" {
        return Some("custom dependency build hook: " + child)
      } else if name == "moon.pkg" {
        let text = read_text(child)
        if text.contains("${") ||
          text.contains("../") ||
          text.contains("pre-build") ||
          text.contains("pre_build") ||
          text.contains("-I/") ||
          text.contains("-L/") ||
          text.contains(":/") ||
          text.contains(":\\") {
          return Some("untracked dependency build inputs: " + child)
        }
      }
    }
    None
  }
  if dependencies(dir, [], 0, None, None) is Some(reason) {
    return Some(reason)
  }
  None
}

///|
async fn clean_cache(directory : String) -> Unit {
  let dir = @fs.realpath(directory)
  let lock = project_lock(dir)
  defer lock.close()
  let path = dir + "/.napi-mbt/cache"
  if @fs.exists(path) {
    if @fs.kind(path, follow_symlink=false) != Directory {
      fail("Cache must be a real directory")
    }
    @fs.remove(path, recursive=true)
  }
  println("[napi-mbt] removed current project's build cache")
}
