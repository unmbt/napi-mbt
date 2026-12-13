///|
let supported_targets : Array[String] = [
  "win32-x64-msvc", "win32-arm64-msvc", "darwin-x64", "darwin-arm64", "darwin-universal",
  "linux-x64-gnu", "linux-arm64-gnu", "linux-x64-musl", "linux-arm64-musl",
]

///|
extern "c" fn host_raw() -> Bytes = "napi_mbt_host"

///|
fn host_target() -> String {
  let host = @utf8.decode_lossy(host_raw())
  if host.has_prefix("win32") {
    host + "-msvc"
  } else {
    host
  }
}

///|
fn windows() -> Bool {
  host_target().has_prefix("win32")
}

///|
fn object(value : Json) -> Map[String, Json] raise {
  guard value is Object(items) else { fail("Expected a JSON object") }
  items
}

///|
fn str(
  items : Map[String, Json],
  key : String,
  default_value : String,
) -> String raise {
  match items.get(key) {
    None => default_value
    Some(String(value)) => value
    _ => fail("\{key} must be a string")
  }
}

///|
fn strings(items : Map[String, Json], key : String) -> Array[String] raise {
  match items.get(key) {
    None => []
    Some(Array(values)) =>
      values.map(value => {
        guard value is String(text) else { fail("\{key} must contain strings") }
        text
      })
    _ => fail("\{key} must be an array")
  }
}

///|
fn unique_strings(
  items : Map[String, Json],
  key : String,
) -> Array[String] raise {
  let values = strings(items, key)
  let seen : Map[String, Bool] = Map([])
  for value in values {
    if seen.contains(value) {
      fail("Duplicate \{key} value: \{value}")
    }
    seen[value] = true
  }
  values
}

///|
async fn read_object(
  path : String,
  required~ : Bool = false,
) -> Map[String, Json] {
  if !@fs.exists(path) {
    if required {
      fail("Missing \{path}")
    }
    return Map([])
  }
  object(@json.parse(read_text(path)))
}

///|
async fn write_json(path : String, value : Json) -> Unit {
  write_text_file(path, value.stringify(indent=2) + "\n")
}

///|
struct Config {
  napi_version : Int32
  builder : String
  runtime : String
  out_dir : String
  source_dir : String
  targets : Array[String]
  features : Array[String]
  cjs : Bool
  esm : Bool
  classes : Array[@generator.ClassConfig]
  module_exports : String?
  native_tasks : Array[(String, String)]
  worker_tasks : Array[String]
  worker_pool : Json
}

///|
fn parse_relative_dir(
  raw : String,
  field : String,
  allow_dist~ : Bool,
) -> String raise {
  let mut normalized = raw.replace_all(old="\\", new="/").trim().to_owned()
  if normalized.is_empty() {
    fail("\{field} must be a non-empty relative path")
  }
  if normalized.contains("\u0000") ||
    normalized.contains("\n") ||
    normalized.contains("\r") ||
    normalized.contains(":") ||
    normalized.has_prefix("/") {
    fail("\{field} must be a relative path inside the project: \{raw}")
  }
  while normalized.has_prefix("./") {
    normalized = normalized[2:].to_owned()
  }
  while normalized.length() > 1 && normalized.has_suffix("/") {
    normalized = normalized[:normalized.length() - 1].to_owned()
  }
  if normalized.is_empty() || normalized == "." {
    return "."
  }
  let segments = normalized.split("/").map(s => s.to_owned()).to_array()
  let reserved = [
    ".git", ".napi-mbt", "_build", ".mooncakes", "artifacts", "node_modules", "npm",
  ]
  for segment in segments {
    if segment.is_empty() || segment == "." || segment == ".." {
      fail("\{field} contains an invalid path segment: \{raw}")
    }
    if reserved.contains(segment) ||
      (
        ignored_build_directories.contains(segment) &&
        !(allow_dist && segment == "dist")
      ) {
      fail("\{field} cannot use reserved directory: \{segment}")
    }
  }
  segments.join("/")
}

///|
fn out_prefix(out_dir : String) -> String {
  if out_dir == "." {
    ""
  } else {
    out_dir + "/"
  }
}

///|
fn out_dir_depth(out_dir : String) -> Int32 {
  if out_dir == "." {
    0
  } else {
    out_dir.split("/").to_array().length()
  }
}

///|
fn source_prefix(source_dir : String) -> String {
  if source_dir == "." {
    ""
  } else {
    source_dir + "/"
  }
}

///|
fn source_path(dir : String, source_dir : String) -> String {
  if source_dir == "." {
    normalize_path(dir)
  } else {
    join_path(dir, source_dir)
  }
}

///|
fn feature_version(name : String) -> Int32 raise {
  match name {
    "date" | "set" | "iterator" | "symbol" => 1
    "promise" => 1
    "threadsafe_function" => 4
    "bigint" => 6
    "buffer" => 7
    "class" | "callback" => 3
    "async" | "native_tasks" | "streams" => 8
    "type_tag" | "freeze" | "seal" => 8
    "external" | "zero_copy" => 1
    "binary_extended" => 7
    "instance_data" => 6
    "symbol_for" | "syntax_error" | "module_filename" => 9
    "property_key" | "external_string" | "buffer_from_arraybuffer" => 10
    "typed_tsfn" => 4
    _ => fail("Unknown N-API feature: \{name}")
  }
}

///|
fn parse_config(value : Json) -> Config raise {
  let items = object(value)
  for key in items.keys() {
    if ![
        "$schema", "napiVersion", "builder", "runtime", "outDir", "sourceDir", "targets",
        "features", "cjs", "esm", "classes", "moduleExports", "nativeTasks", "workerTasks",
        "workerPool",
      ].contains(key) {
      fail("Unknown napi-mbt.json field: \{key}")
    }
  }
  ignore(str(items, "$schema", ""))
  let version = match items.get("napiVersion") {
    None => 4
    Some(Number(n, ..)) if n >= 1 && n <= 10 && n == n.to_int().to_double() =>
      n.to_int()
    _ => fail("napiVersion must be an integer from 1 to 10")
  }
  let cjs = boolean(items, "cjs", true)
  let esm = boolean(items, "esm", true)
  if !cjs && !esm {
    fail("At least one of cjs and esm must be enabled")
  }
  let builder = str(items, "builder", "auto")
  if !["auto", "cmake", "gcc", "clang", "msvc"].contains(builder) {
    fail("Unknown builder: \{builder}")
  }
  let runtime = str(items, "runtime", "vendored")
  if !["vendored", "package"].contains(runtime) {
    fail("Unknown runtime mode: \{runtime}")
  }
  let out_dir = parse_relative_dir(
    str(items, "outDir", "."),
    "outDir",
    allow_dist=true,
  )
  let source_dir = parse_relative_dir(
    str(items, "sourceDir", "."),
    "sourceDir",
    allow_dist=false,
  )
  let targets = unique_strings(items, "targets")
  for target in targets {
    if !supported_targets.contains(target) {
      fail("Unsupported target: \{target}")
    }
  }
  let features = unique_strings(items, "features")
  for feature in features {
    let required = feature_version(feature)
    if version < required {
      fail(
        "napiVersion \{version} is lower than required feature level \{required}",
      )
    }
  }
  let classes = class_configurations(items.get("classes"))
  let module_exports = match items.get("moduleExports") {
    None | Some(Null) => None
    Some(String(name)) if !name.is_empty() => Some(name)
    _ => fail("moduleExports must be a non-empty string")
  }
  let native_tasks = native_task_configurations(items.get("nativeTasks"))
  let worker_tasks = unique_strings(items, "workerTasks")
  let worker_pool = worker_pool_configuration(items.get("workerPool"))
  if !worker_tasks.is_empty() && version < 8 {
    fail("workerTasks requires N-API 8 for process cleanup")
  }
  if !native_tasks.is_empty() && version < 8 {
    fail("Native tasks require N-API 8 for asynchronous environment cleanup")
  }
  if !classes.is_empty() && version < 3 {
    fail("Classes require N-API 3 for environment cleanup")
  }
  {
    napi_version: version,
    builder,
    runtime,
    out_dir,
    source_dir,
    targets,
    features,
    cjs,
    esm,
    classes,
    module_exports,
    native_tasks,
    worker_tasks,
    worker_pool,
  }
}

///|
fn boolean(
  items : Map[String, Json],
  key : String,
  fallback : Bool,
) -> Bool raise {
  match items.get(key) {
    None => fallback
    Some(True) => true
    Some(False) => false
    _ => fail("\{key} must be a boolean")
  }
}

///|
async fn config(dir : String) -> Config {
  parse_config(Json(read_object(dir + "/napi-mbt.json")))
}
