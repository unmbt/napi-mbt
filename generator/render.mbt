///|
/// Render every artifact from the validated type IR before doing any file I/O.
pub fn render(
  source : ParsedSource,
  package_name : String,
  napi_version : Int32,
  package_version~ : String,
  cjs~ : Bool = true,
  esm~ : Bool = true,
  worker_tasks~ : Array[String] = [],
  runtime_prefix~ : String = "",
  out_dir_depth~ : Int32 = 0,
) -> Array[(String, String)] raise {
  validate_ir(source, napi_version)
  let exports = source.exports
  if !worker_tasks.is_empty() && napi_version < 8 {
    fail("workerTasks requires N-API 8 for process cleanup registration")
  }
  let snapshots = worker_snapshots(source, worker_tasks)
  if !cjs && !esm {
    fail("At least one module mode must be enabled")
  }
  let scoped_names : Map[String, Bool] = Map([])
  let top_names : Map[String, Bool] = Map([])
  for item in exports {
    if !worker_tasks.is_empty() && item.export_name.has_prefix("__napi_mbt_") {
      fail("Reserved internal worker export: " + item.export_name)
    }
    let key = match item.ns {
      Some(ns) => ns + "." + item.export_name
      None => item.export_name
    }
    if !valid_export(item.export_name) || scoped_names.contains(key) {
      fail(
        "\{item.filename}:\{item.line}: invalid or duplicate export \{item.export_name}",
      )
    }
    scoped_names[key] = true
    if item.ns is None {
      top_names[item.export_name] = true
    }
  }
  for item in source.constants {
    let key = match item.ns {
      Some(ns) => ns + "." + item.export_name
      None => item.export_name
    }
    if !valid_export(item.export_name) || scoped_names.contains(key) {
      fail(
        "\{item.filename}:\{item.line}: invalid or duplicate constant \{item.export_name}",
      )
    }
    scoped_names[key] = true
    if item.ns is None {
      top_names[item.export_name] = true
    }
  }
  for cls in source.classes {
    let key = match cls.ns {
      Some(ns) => ns + "." + cls.name
      None => cls.name
    }
    if scoped_names.contains(key) {
      fail("Duplicate class/export name: \{cls.name}")
    }
    scoped_names[key] = true
    if cls.ns is None {
      top_names[cls.name] = true
    }
  }
  let namespaces = collect_namespaces(exports, source.constants, source.classes)
  for ns in namespaces {
    if top_names.contains(ns) {
      fail("Namespace \{ns} collides with a top-level export")
    }
    top_names[ns] = true
  }
  let export_names : Array[String] = []
  for item in exports {
    if item.ns is None {
      export_names.push(item.export_name)
    }
  }
  for item in source.constants {
    if item.ns is None {
      export_names.push(item.export_name)
    }
  }
  for cls in source.classes {
    if cls.ns is None {
      export_names.push(cls.name)
    }
  }
  for ns in namespaces {
    export_names.push(ns)
  }
  let error_guards = source.error_types.map(e => e.name)
  for err in error_guards {
    let guard_name = "is" + err
    if top_names.contains(guard_name) {
      fail(
        "Generated error guard \{guard_name} collides with a top-level export",
      )
    }
    export_names.push(guard_name)
    top_names[guard_name] = true
  }
  let (cjs_loader, esm_loader) = loaders(
    export_names,
    package_name,
    package_version,
    napi_version,
    workers=!worker_tasks.is_empty(),
    out_dir_depth~,
    error_guards~,
  )
  let types = declarations(
    exports,
    source.constants,
    source.types,
    source.error_types,
    source.classes,
    workers=worker_tasks,
  )
  let ts_export_names : Array[String] = []
  for item in exports {
    if item.ns is None && !item.skip_typescript {
      ts_export_names.push(item.export_name)
    }
  }
  for item in source.constants {
    if item.ns is None && !item.skip_typescript {
      ts_export_names.push(item.export_name)
    }
  }
  for cls in source.classes {
    if cls.ns is None && !cls.skip_typescript {
      ts_export_names.push(cls.name)
    }
  }
  for ns in namespaces {
    let has_ts = exports.any(e => e.ns == Some(ns) && !e.skip_typescript) ||
      source.constants.any(c => c.ns == Some(ns) && !c.skip_typescript) ||
      source.classes.any(c => c.ns == Some(ns) && !c.skip_typescript)
    if has_ts {
      ts_export_names.push(ns)
    }
  }
  for err in error_guards {
    ts_export_names.push("is" + err)
  }
  let esm_types = types +
    "\ndeclare const $napiAddon: {\n" +
    ts_export_names
    .map(name => "  " + name + ": typeof " + name + ";")
    .join("\n") +
    "\n};\nexport default $napiAddon;\n"
  let all_fns = source.all_functions()
  let readers = conversion_types(
    all_fns,
    source.types,
    true,
    error_types=source.error_types,
  )
  let snapshot_values = snapshots
    .map(item => {
      item.parameters.map(p => { ..item, return_type: p.value_type, })
    })
    .flatten()
  let writers = conversion_types(
    all_fns + snapshot_values,
    source.types,
    false,
    error_types=source.error_types,
  )
  let (_, needs_pkg_write) = needs_package_field_helpers(
    readers,
    writers,
    source.types,
    source.error_types,
    all_fns,
  )
  let outputs = [
    (
      "napi_exports.mbt",
      adapters(
        all_fns,
        source.constants,
        source.types,
        source.error_types,
        source.classes,
        snapshots~,
        module_exports=source.module_exports,
        rt=runtime_prefix,
      ),
    ),
    (
      "napi_glue.c",
      c_glue(
        exports + snapshots,
        source.constants,
        source.classes,
        workers=!worker_tasks.is_empty(),
        module_exports=source.module_exports is Some(_),
        needs_batch_object=!runtime_prefix.is_empty() && needs_pkg_write,
        has_suberrors=!source.error_types.is_empty(),
      ),
    ),
  ]
  if cjs && esm {
    outputs.append([
      ("index.d.ts", types),
      ("index.cjs", cjs_loader),
      ("index.d.cts", types),
      ("index.mjs", esm_loader),
      ("index.d.mts", esm_types),
    ])
  } else if cjs {
    outputs.append([("index.cjs", cjs_loader), ("index.d.cts", types)])
  } else {
    outputs.append([("index.mjs", esm_loader), ("index.d.mts", esm_types)])
  }
  outputs
}
