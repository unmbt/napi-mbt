///|
fn worker_pool_configuration(value : Json?) -> Json raise {
  let fields = match value {
    None => Map([])
    Some(value) => object(value)
  }
  for key in fields.keys() {
    if !["size", "maxQueue", "idleTimeoutMs"].contains(key) {
      fail("Unknown workerPool setting: " + key)
    }
  }
  for
    (key, fallback, minimum, maximum) in [
      ("size", 2, 1, 64),
      ("maxQueue", 64, 0, 100000),
      ("idleTimeoutMs", 30000, 1, 2147483647),
    ] {
    match fields.get(key) {
      None => fields[key] = Json(fallback)
      Some(Number(value, ..)) if value >= minimum.to_double() &&
        value <= maximum.to_double() &&
        value == value.to_int().to_double() => ()
      _ => fail("Invalid workerPool." + key)
    }
  }
  Json(fields)
}

///|
fn worker_outputs(
  source : @generator.ParsedSource,
  conf : Config,
) -> Array[(String, String)] raise {
  if conf.worker_tasks.is_empty() {
    return []
  }
  let config = object(@json.parse(conf.worker_pool.stringify()))
  let tasks : Map[String, Json] = Map([])
  let facade_exports : Array[String] = []
  let seen : Map[String, Bool] = Map([])
  fn push_export(name : String) -> Unit {
    if !seen.contains(name) {
      seen[name] = true
      facade_exports.push(name)
    }
  }
  for item in source.exports {
    match item.ns {
      None => {
        push_export(item.export_name)
        if conf.worker_tasks.contains(item.export_name) {
          tasks[item.export_name] = Json(item.parameters.length())
        }
      }
      Some(ns) => push_export(ns)
    }
  }
  for item in source.constants {
    match item.ns {
      None => push_export(item.export_name)
      Some(ns) => push_export(ns)
    }
  }
  for cls in source.classes {
    match cls.ns {
      None => push_export(cls.name)
      Some(ns) => push_export(ns)
    }
  }
  config["tasks"] = Json(tasks)
  config["exports"] = Json(facade_exports)
  [
    (
      "napi_workers.cjs",
      @assets.files()["workers/pool.cjs"].replace_all(
        old="/* NAPI_MBT_WORKER_CONFIG */",
        new="JSON.parse(" + Json(Json(config).stringify()).stringify() + ")",
      ),
    ),
    ("napi_worker_entry.cjs", @assets.files()["workers/entry.cjs"]),
  ]
}
