///|
// Node-API introduction versions, matching napi-rs/cli/src/utils/version.ts.
fn node_engine(version : Int32, esm : Bool, streams~ : Bool = false) -> String {
  if streams && version <= 8 {
    return ">=18.0.0"
  }
  if esm && version <= 7 {
    return ">=12.20.0 <13 || >=14.13.1"
  }
  let versions = match version {
    1 => ["8.6.0", "9.0.0", "10.0.0"]
    2 => ["8.10.0", "9.3.0", "10.0.0"]
    3 => ["6.14.2", "8.11.2", "9.11.0", "10.0.0"]
    4 => ["10.16.0", "11.8.0", "12.0.0"]
    5 => ["10.17.0", "12.11.0", "13.0.0"]
    6 => ["10.20.0", "12.17.0", "14.0.0"]
    7 => ["10.23.0", "12.19.0", "14.12.0", "15.0.0"]
    8 => ["12.22.0", "14.17.0", "15.12.0", "16.0.0"]
    9 => ["18.17.0", "20.3.0", "21.1.0"]
    _ => ["22.14.0", "23.6.0"]
  }
  let ranges = []
  for i, value in versions {
    let last = i == versions.length() - 1
    let major = value.split(".").to_array()[0].to_owned()
    let upper = match major {
      "6" => 7
      "8" => 9
      "9" => 10
      "10" => 11
      "11" => 12
      "12" => 13
      "13" => 14
      "14" => 15
      "15" => 16
      "18" => 19
      "20" => 21
      "21" => 22
      "22" => 23
      _ => 24
    }
    let range = ">=" + value + (if last { "" } else { " <\{upper}" })
    ranges.push(range)
  }
  ranges.join(" || ")
}

///|
let managed_package_files : Array[String] = [
  "index.cjs", "index.mjs", "index.d.ts", "index.d.cts", "index.d.mts", "napi_manifest.json",
  "napi_workers.cjs", "napi_worker_entry.cjs",
]

///|
fn extract_managed_prefix(entry : String) -> String? {
  let mut normalized = entry.replace_all(old="\\", new="/")
  if normalized.has_prefix("./") {
    normalized = normalized[2:].to_owned()
  }
  for name in managed_package_files {
    if normalized == name {
      return Some("")
    }
    if normalized.has_suffix("/" + name) {
      return Some(normalized[:normalized.length() - name.length()].to_owned())
    }
  }
  None
}

///|
fn collect_managed_prefixes(
  pkg : Map[String, Json],
  current_prefix : String,
) -> Array[String] {
  let prefixes = ["", current_prefix]
  fn add_path(value : Json?) -> Unit {
    if value is Some(String(path)) &&
      extract_managed_prefix(path) is Some(prefix) &&
      !prefixes.contains(prefix) {
      prefixes.push(prefix)
    }
  }
  add_path(pkg.get("main"))
  add_path(pkg.get("module"))
  add_path(pkg.get("types"))
  if pkg.get("exports") is Some(Object(exports)) &&
    exports.get(".") is Some(Object(root)) {
    add_path(root.get("default"))
    for cond in ["require", "import"] {
      if root.get(cond) is Some(Object(branch)) {
        add_path(branch.get("default"))
        add_path(branch.get("types"))
      }
    }
  }
  prefixes
}

///|
fn is_managed_package_file(file : String, prefixes : Array[String]) -> Bool {
  for prefix in prefixes {
    if prefix.is_empty() {
      if managed_package_files.contains(file) {
        return true
      }
    } else if file.has_prefix(prefix) &&
      managed_package_files.contains(file[prefix.length():].to_owned()) {
      return true
    }
  }
  false
}

///|
fn package_metadata(
  pkg : Map[String, Json],
  conf : Config,
  include_manifest~ : Bool = false,
) -> Json raise {
  let prefix = out_prefix(conf.out_dir)
  let prefixes = collect_managed_prefixes(pkg, prefix)
  let dual = conf.cjs && conf.esm
  let primary_types = if dual {
    "index.d.ts"
  } else if conf.cjs {
    "index.d.cts"
  } else {
    "index.d.mts"
  }
  pkg["main"] = Json(
    prefix + (if conf.cjs { "index.cjs" } else { "index.mjs" }),
  )
  if conf.esm {
    pkg["module"] = Json(prefix + "index.mjs")
  } else {
    pkg.remove("module")
  }
  pkg["types"] = Json(prefix + primary_types)
  let root : Map[String, Json] = Map([])
  if conf.cjs {
    root["require"] = {
      "types": Json("./" + prefix + "index.d.cts"),
      "default": Json("./" + prefix + "index.cjs"),
    }
  }
  if conf.esm {
    root["import"] = {
      "types": Json("./" + prefix + "index.d.mts"),
      "default": Json("./" + prefix + "index.mjs"),
    }
  }
  root["default"] = Json(
    "./" + prefix + (if conf.cjs { "index.cjs" } else { "index.mjs" }),
  )
  let exports = match pkg.get("exports") {
    Some(Object(values)) if values.keys().any(key => key.has_prefix(".")) =>
      values
    _ => Map([])
  }
  exports["."] = Json(root)
  pkg["exports"] = Json(exports)
  let files = strings(pkg, "files").filter(file => {
    !is_managed_package_file(file, prefixes)
  })
  if !files.contains("licenses") {
    files.push("licenses")
  }
  if dual {
    files.push(prefix + "index.d.ts")
  }
  if include_manifest {
    files.push("napi_manifest.json")
  }
  if !conf.worker_tasks.is_empty() {
    files.append([prefix + "napi_workers.cjs", prefix + "napi_worker_entry.cjs"])
  }
  if conf.cjs {
    files.append([prefix + "index.cjs", prefix + "index.d.cts"])
  }
  if conf.esm {
    files.append([prefix + "index.mjs", prefix + "index.d.mts"])
  }
  pkg["files"] = Json(files)
  let engines = match pkg.get("engines") {
    Some(value) => object(value)
    None => Map([])
  }
  engines["node"] = Json(
    node_engine(
      conf.napi_version,
      conf.esm,
      streams=conf.features.contains("streams"),
    ),
  )
  pkg["engines"] = Json(engines)
  Json(pkg)
}
