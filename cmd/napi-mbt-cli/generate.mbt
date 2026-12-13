///|
struct Generated {
  config : Config
  source : @generator.ParsedSource
  user_outputs : Array[(String, String)]
  removals : Array[String]
  runtime_alias : String
}

///|
async fn generate(
  dir : String,
  check : Bool,
  check_package~ : Bool = true,
  emit_glue~ : Bool = false,
  for_build~ : Bool = false,
  write~ : Bool = true,
) -> Generated {
  let dir = normalize_path(dir)
  let conf = config(dir)
  let pkg_dir = source_path(dir, conf.source_dir)
  if conf.runtime == "vendored" {
    let runtime = read_text(join_path(pkg_dir, "napi_runtime_version.mbt"))
    guard runtime.find("=") is Some(equal) &&
      @json.parse(runtime[equal + 1:].trim().to_owned()) ==
      Json(@assets.runtime_version()) else {
      fail("Runtime template version does not match this generator")
    }
  }
  let runtime_alias = if conf.runtime == "package" {
    let pkg_file = join_path(pkg_dir, "moon.pkg")
    if @fs.exists(pkg_file) {
      find_package_import_alias(read_text(pkg_file), "unmbt/napi-mbt/runtime").unwrap_or(
        "napi",
      )
    } else {
      "napi"
    }
  } else {
    ""
  }
  let excluded = [
    "napi_exports.mbt", "_napi_bindings.mbt", "napi_bindings.mbt", "napi_features.mbt",
    "napi_types.mbt", "napi_runtime.mbt", "napi_error.mbt", "napi_values.mbt", "napi_classes.mbt",
    "napi_callbacks.mbt", "napi_reference.mbt", "napi_collections.mbt", "napi_owned_binary.mbt",
    "napi_arraybuffer.mbt", "napi_dates.mbt", "napi_symbols.mbt", "napi_iterators.mbt",
    "napi_low_level.mbt", "napi_advanced.mbt", "napi_typed_tsfn.mbt", "napi_either.mbt",
    "napi_traits.mbt", "napi_native_tasks.mbt", "napi_native_exports.mbt",
  ]
  let features = conf.features.copy()
  let seen : Map[String, String] = Map([])
  let sources = []
  for file in @fs.readdir(pkg_dir, sort=true) {
    if !file.has_suffix(".mbt") ||
      file.has_suffix("_test.mbt") ||
      file.has_suffix("_wbtest.mbt") ||
      excluded.contains(file) {
      continue
    }
    sources.push((file, read_text(join_path(pkg_dir, file))))
  }
  if !conf.native_tasks.is_empty() {
    sources.push(
      ("napi_native_exports.mbt", native_task_source(conf.native_tasks)),
    )
    if !features.contains("native_tasks") {
      features.push("native_tasks")
    }
  }
  let source = @generator.parse_sources(
    sources,
    classes=conf.classes,
    module_exports=conf.module_exports,
    runtime_alias=if conf.runtime == "package" { runtime_alias } else { "napi" },
  )
  let exports = source.exports
  for feature in source.features {
    if !features.contains(feature) {
      features.push(feature)
    }
  }
  for item in source.exports {
    let key = match item.ns {
      Some(ns) => ns + "." + item.export_name
      None => item.export_name
    }
    if seen.contains(key) {
      fail(
        "\{item.filename}:\{item.line}: duplicate export name \{key} (first in \{seen[key]})",
      )
    }
    seen[key] = item.filename
  }
  features.sort()
  let conf = { ..conf, features, }
  for feature in features {
    let required = feature_version(feature)
    if conf.napi_version < required {
      fail(
        "napiVersion \{conf.napi_version} is lower than inferred API requirement \{required}",
      )
    }
  }
  exports.sort_by((a, b) => lexical_compare(a.export_name, b.export_name))
  let pkg = read_object(join_path(dir, "package.json"))
  let rendered = @generator.render(
    source,
    str(pkg, "name", "napi-mbt-package"),
    conf.napi_version,
    package_version=str(pkg, "version", "0.1.0"),
    cjs=conf.cjs,
    esm=conf.esm,
    worker_tasks=conf.worker_tasks,
    runtime_prefix=if conf.runtime == "package" {
      "@" + runtime_alias + "."
    } else {
      ""
    },
    out_dir_depth=out_dir_depth(conf.out_dir),
  )
  let out_pref = out_prefix(conf.out_dir)
  let src_pref = source_prefix(conf.source_dir)
  let glue_outputs : Array[(String, String)] = []
  let user_outputs : Array[(String, String)] = []
  for (name, content) in rendered {
    if name == "napi_exports.mbt" {
      glue_outputs.push((name, content))
    } else if name == "napi_glue.c" {
      let full = if !conf.native_tasks.is_empty() {
        content + native_task_glue(conf.native_tasks)
      } else {
        content
      }
      glue_outputs.push((name, full))
    } else {
      user_outputs.push((out_pref + name, content))
    }
  }
  for (name, content) in worker_outputs(source, conf) {
    user_outputs.push((out_pref + name, content))
  }
  if !conf.native_tasks.is_empty() {
    glue_outputs.push(
      ("napi_native_exports.mbt", native_task_source(conf.native_tasks)),
    )
  }
  let manifest : Json = {
    "runtimeTemplateVersion": @assets.runtime_version(),
    "napiVersion": conf.napi_version,
    "requiredNapiVersion": conf.napi_version,
    "features": features,
    "targets": conf.targets,
    "cjs": conf.cjs,
    "esm": conf.esm,
    "builder": conf.builder,
    "exports": exports.map(e => e.manifest()),
    "types": source.types.map(t => t.manifest()),
    "classes": source.classes.map(c => c.manifest()),
    "nativeTasks": Map::from_array(conf.native_tasks),
    "workerTasks": conf.worker_tasks,
    "workerPool": conf.worker_pool,
  }
  let manifest_text = manifest.stringify(indent=2) + "\n"
  user_outputs.push((".napi-mbt/manifest.json", manifest_text))
  user_outputs.push(
    (".napi-mbt/schema.json", config_schema().stringify(indent=2) + "\n"),
  )
  let root_manifest_path = join_path(dir, "napi_manifest.json")
  let keep_prepublished_manifest = check &&
    @fs.exists(root_manifest_path) &&
    @fs.kind(root_manifest_path, follow_symlink=false) == Regular &&
    (try read_text(root_manifest_path) == manifest_text catch {
      _ => false
    })
  user_outputs.push(
    (
      "package.json",
      package_metadata(pkg, conf, include_manifest=keep_prepublished_manifest).stringify(
        indent=2,
      ) +
      "\n",
    ),
  )
  let outputs = user_outputs.copy()
  if for_build {
    for (name, content) in glue_outputs {
      outputs.push((src_pref + name, content))
    }
  } else if emit_glue {
    for (name, content) in glue_outputs {
      outputs.push((".napi-mbt/generated/" + name, content))
    }
  }
  let removals = []
  if !check && !for_build {
    removals.push("napi_manifest.json")
  }
  if conf.worker_tasks.is_empty() {
    removals.append([
      out_pref + "napi_workers.cjs",
      out_pref + "napi_worker_entry.cjs",
    ])
  }
  if for_build && conf.native_tasks.is_empty() {
    removals.append([
      src_pref + "napi_native_exports.mbt",
      src_pref + "napi_native_tasks.mbt",
    ])
  }
  if emit_glue && conf.native_tasks.is_empty() {
    removals.push(".napi-mbt/generated/napi_native_exports.mbt")
  }
  if !conf.cjs {
    removals.append([
      out_pref + "index.d.ts",
      out_pref + "index.cjs",
      out_pref + "index.d.cts",
    ])
  } else if !conf.esm {
    removals.append([
      out_pref + "index.d.ts",
      out_pref + "index.mjs",
      out_pref + "index.d.mts",
    ])
  }
  if write {
    install_outputs(
      dir,
      if check && !check_package {
        outputs.filter(output => output.0 != "package.json")
      } else {
        outputs
      },
      check,
      removals~,
    )
    if !check && !for_build {
      println("Generated \{exports.length()} N-API export(s).")
    }
  }
  { config: conf, source, user_outputs, removals, runtime_alias, }
}
