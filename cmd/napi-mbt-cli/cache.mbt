///|
type BuildLock

///|
#borrow(path, status)
extern "c" fn lock_file_raw(path : Bytes, status : Ref[Int32]) -> BuildLock = "napi_mbt_lock_file"

///|
#borrow(lock)
extern "c" fn BuildLock::close(lock : BuildLock) -> Unit = "napi_mbt_unlock_file"

///|
#borrow(path)
extern "c" fn lstat_kind_raw(path : Bytes) -> Int32 = "napi_mbt_lstat_kind"

///|
fn lstat_kind(path : String) -> @fs.FileKind? raise {
  match lstat_kind_raw(@utf8.encode(path)) {
    0 => None
    1 => Some(Regular)
    2 => Some(Directory)
    3 => Some(SymLink)
    _ => fail("Cannot inspect filesystem entry: \{path}")
  }
}

///|
async fn write_regular_atomic(
  path : String,
  content : String,
  label : String,
) -> Unit {
  if lstat_kind(path) is Some(kind) && kind != Regular {
    fail("\{label} must be a regular file")
  }
  if parent_dir(path) is Some(parent) {
    mkdirp(parent)
  }
  let tmp = path + ".tmp.\{@env.now()}"
  if lstat_kind(tmp) is Some(kind) {
    if kind != Regular {
      fail("\{label} temp file must be a regular file")
    }
    @fs.remove(tmp)
  }
  errdefer @async.protect_from_cancel(() => {
    if (lstat_kind(tmp) catch { _ => None }) is Some(Regular) {
      @fs.remove(tmp) catch {
        _ => ()
      }
    }
  })
  write_text_file(tmp, content)
  if lstat_kind(path) is Some(kind) && kind != Regular {
    fail("\{label} must be a regular file")
  }
  @fs.rename(tmp, path, replace=true)
}

///|
async fn project_lock(dir : String) -> BuildLock {
  let storage = dir + "/.napi-mbt"
  if lstat_kind(storage) is Some(kind) && kind != Directory {
    fail("Project .napi-mbt must be a real directory")
  }
  mkdirp(storage)
  if lstat_kind(storage + "/cache") is Some(kind) && kind != Directory {
    fail("Project cache must be a real directory")
  }
  let path = storage + "/cache.lock"
  if lstat_kind(path) is Some(kind) && kind != Regular {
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
#borrow(path, out)
extern "c" fn file_stat_raw(path : Bytes, out : FixedArray[Int64]) -> Int32 = "napi_mbt_file_stat"

///|
extern "c" fn wall_time_sec() -> Int64 = "napi_mbt_wall_time_sec"

///|
#derive(Eq)
priv struct FileStat {
  size : Int64
  mtime_sec : Int64
  mtime_nsec : Int32
  ctime_sec : Int64
  ctime_nsec : Int32
  dev : String
  ino : String
}

///|
fn file_stat(path : String) -> FileStat? {
  let out : FixedArray[Int64] = FixedArray::make(7, 0L)
  if file_stat_raw(@utf8.encode(path), out) == 0 {
    Some({
      size: out[0],
      mtime_sec: out[1],
      mtime_nsec: out[2].to_int(),
      ctime_sec: out[3],
      ctime_nsec: out[4].to_int(),
      dev: out[5].reinterpret_as_uint64().to_string(radix=16),
      ino: out[6].reinterpret_as_uint64().to_string(radix=16),
    })
  } else {
    None
  }
}

///|
priv struct StatEntry {
  stat : FileStat
  digest : String
}

///|
struct StatIndex {
  entries : Map[String, StatEntry]
  now_sec : Int64
  mut dirty : Bool
}

///|
async fn StatIndex::load(path : String) -> StatIndex {
  let entries : Map[String, StatEntry] = Map([])
  let now_sec = wall_time_sec()
  let mut dirty = false
  match lstat_kind(path) {
    None => ()
    Some(Regular) =>
      try {
        let obj = read_object(path, required=true)
        for key, value in obj {
          if value
            is {
              "s": Number(sz, ..),
              "m": Number(ms, ..),
              "n": Number(mn, ..),
              "cs": Number(cs, ..),
              "cn": Number(cn, ..),
              "dv": String(dev),
              "in": String(ino),
              "d": String(digest),
              ..
            } {
            entries[key] = {
              stat: {
                size: sz.to_int64(),
                mtime_sec: ms.to_int64(),
                mtime_nsec: mn.to_int(),
                ctime_sec: cs.to_int64(),
                ctime_nsec: cn.to_int(),
                dev,
                ino,
              },
              digest,
            }
          } else {
            dirty = true
          }
        }
      } catch {
        _ => {
          entries.clear()
          dirty = true
        }
      }
    Some(_) => fail("Build cache stat index must be a regular file")
  }
  { entries, now_sec, dirty, }
}

///|
fn StatIndex::prune(self : StatIndex, keep : Map[String, Json]) -> Unit {
  let stale : Array[String] = []
  for key, _ in self.entries {
    if !keep.contains(key) {
      stale.push(key)
    }
  }
  for key in stale {
    self.entries.remove(key)
    self.dirty = true
  }
}

///|
async fn StatIndex::save(self : StatIndex, path : String) -> Unit {
  if !self.dirty {
    return
  }
  let out : Map[String, Json] = Map([])
  for key, entry in self.entries {
    out[key] = {
      "s": entry.stat.size.to_double(),
      "m": entry.stat.mtime_sec.to_double(),
      "n": entry.stat.mtime_nsec.to_double(),
      "cs": entry.stat.ctime_sec.to_double(),
      "cn": entry.stat.ctime_nsec.to_double(),
      "dv": entry.stat.dev,
      "in": entry.stat.ino,
      "d": entry.digest,
    }
  }
  write_regular_atomic(
    path,
    Json(out).stringify(indent=2) + "\n",
    "Build cache stat index",
  )
  self.dirty = false
}

///|
async fn StatIndex::digest_file(
  self : StatIndex,
  key : String,
  full_path : String,
) -> String {
  match file_stat(full_path) {
    Some(st) => {
      let stable = st.mtime_sec < self.now_sec - 2L &&
        st.ctime_sec < self.now_sec - 2L
      if stable {
        if self.entries.get(key) is Some(cached) && cached.stat == st {
          return cached.digest
        }
      }
      let digest = content_digest(@fs.read_binary(full_path))
      // Re-stat after reading to avoid caching (old_stat, new_digest) on
      // concurrent modification, and check against current wall clock.
      let now_after = wall_time_sec()
      match file_stat(full_path) {
        Some(st_after) if st_after == st &&
          st.mtime_sec < now_after - 2L &&
          st.ctime_sec < now_after - 2L => {
          self.entries[key] = { stat: st, digest, }
          self.dirty = true
        }
        _ =>
          if self.entries.contains(key) {
            self.entries.remove(key)
            self.dirty = true
          }
      }
      digest
    }
    None => {
      if self.entries.contains(key) {
        self.entries.remove(key)
        self.dirty = true
      }
      content_digest(@fs.read_binary(full_path))
    }
  }
}

///|
fn digest_byte_size(digest : String) -> Int64? {
  match digest.find(":") {
    Some(colon) => {
      if colon <= 0 {
        return None
      }
      let mut acc = 0L
      for i in 0..<colon {
        let c = digest[i]
        if c < '0' || c > '9' {
          return None
        }
        acc = acc * 10L + (c.to_int() - '0'.to_int()).to_int64()
      }
      Some(acc)
    }
    None => None
  }
}

///|
async fn validate_cache_metadata(metadata : String) -> Map[String, Json]? {
  match lstat_kind(metadata) {
    None => return None
    Some(Regular) => ()
    Some(_) => fail("Build cache metadata must be a regular file")
  }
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
        return None
      }
    }
    Some(value)
  } catch {
    _ => None
  }
}

///|
async fn input_snapshot(
  dir : String,
  excluded : Array[String],
  conf? : Config,
  stat_index? : StatIndex,
  trust_user_files~ : Bool = true,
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
        let digest = match stat_index {
          Some(index) if trust_user_files || mooncakes_depth > 0 =>
            index.digest_file(key, full)
          _ => content_digest(@fs.read_binary(full))
        }
        files[key] = Json(digest)
      }
    }
  }
  walk(dir, "", [], 0, None, None)
  Json(files)
}

///|
async fn remove_regular_under(root : String, key : String) -> Unit {
  let parts = key.split("/").to_array()
  let mut cursor = root
  for i in 0..<(parts.length() - 1) {
    cursor = join_path(cursor, parts[i].to_owned())
    match lstat_kind(cursor) {
      None => return
      Some(Directory) => ()
      Some(_) => fail("Unexpected non-directory in build cache: " + key)
    }
  }
  let leaf = join_path(root, key)
  match lstat_kind(leaf) {
    None => ()
    Some(Regular) => @fs.remove(leaf)
    Some(_) => fail("Unexpected non-file in build cache: " + key)
  }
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
  let previous = match validate_cache_metadata(metadata) {
    Some(value) => value
    None => {
      match lstat_kind(destination) {
        None => ()
        Some(Directory) => @fs.remove(destination, recursive=true)
        Some(_) => fail("Build cache must contain real directories")
      }
      Map([])
    }
  }
  let current : Map[String, Json] = Map([])
  let invalidate_native = Ref(false)
  // Remove vanished inputs before copying, including a file replaced by a
  // directory. Only paths from validated cache metadata can be removed.
  for key, _ in previous {
    let src_key = join_path(source, key)
    if !@fs.exists(src_key) || @fs.kind(src_key) == Directory {
      remove_regular_under(destination, key)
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
    if lstat_kind(dst_dir) is Some(kind) && kind != Directory {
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
        let digest = content_digest(bytes)
        current[key] = Json(digest)
        match lstat_kind(dst) {
          Some(Directory) => @fs.remove(dst, recursive=true)
          Some(Regular) | None => ()
          Some(_) => fail("Unexpected non-file in build cache: " + key)
        }
        let prev_matches = previous.get(key) == Some(Json(digest))
        if !prev_matches && (key.has_suffix(".h") || key.has_suffix(".hpp")) {
          invalidate_native.val = true
        }
        let dst_unchanged = prev_matches &&
          (match (file_stat(dst), digest_byte_size(digest)) {
            (Some(st), Some(sz)) => st.size == sz
            _ => false
          })
        if !dst_unchanged && (!@fs.exists(dst) || @fs.read_binary(dst) != bytes) {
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
  if invalidate_native.val {
    match lstat_kind(build_dir) {
      None => ()
      Some(Directory) => @fs.remove(build_dir, recursive=true)
      Some(_) => fail("Build cache _build must be a real directory")
    }
  }
  for key, _ in previous {
    let src_key = join_path(source, key)
    if !current.contains(key) &&
      (!@fs.exists(src_key) || @fs.kind(src_key) != Directory) {
      remove_regular_under(destination, key)
    }
  }
  write_regular_atomic(
    metadata,
    Json(current).stringify(indent=2) + "\n",
    "Build cache metadata",
  )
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
  if lstat_kind(path) is Some(kind) {
    if kind != Directory {
      fail("Cache must be a real directory")
    }
    @fs.remove(path, recursive=true)
  }
  let stat_index = dir + "/.napi-mbt/stat-index.json"
  if lstat_kind(stat_index) is Some(kind) {
    if kind != Regular {
      fail("Build cache stat index must be a regular file")
    }
    @fs.remove(stat_index)
  }
  println("[napi-mbt] removed current project's build cache")
}
