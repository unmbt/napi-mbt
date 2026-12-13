///|
fn moon_mod_field(text : String, field : String) -> String? raise {
  let tokens = package_tokens(text)
  for i, token in tokens {
    if !token.quoted &&
      token.value == field &&
      tokens.get(i + 1).map(t => t.value) == Some("=") {
      return tokens.get(i + 2).map(t => t.value)
    }
  }
  None
}

///|
fn moon_mod_name(text : String) -> String? raise {
  moon_mod_field(text, "name")
}

///|
fn moon_mod_source(text : String) -> String? raise {
  moon_mod_field(text, "source")
}

///|
fn moon_work_members(text : String) -> Array[String] raise {
  let tokens = package_tokens(text)
  let members = []
  for i, token in tokens {
    if !token.quoted &&
      token.value == "members" &&
      tokens.get(i + 1).map(t => t.value) == Some("=") &&
      tokens.get(i + 2).map(t => t.value) == Some("[") {
      let mut j = i + 3
      while j < tokens.length() && tokens[j].value != "]" {
        if tokens[j].quoted {
          members.push(tokens[j].value)
        }
        j += 1
      }
      break
    }
  }
  members
}

///|
async fn find_workspace_module(
  project_dir : String,
  target_name : String,
) -> String? {
  let mut cursor = normalize_path(project_dir)
  while true {
    let work_file = join_path(cursor, "moon.work")
    if @fs.exists(work_file) {
      for m in moon_work_members(read_text(work_file)) {
        let candidate = if m == "." {
          cursor
        } else if m.has_prefix("/") || (m.length() >= 2 && m[1] == ':') {
          m
        } else {
          join_path(cursor, m)
        }
        let mod_file = join_path(candidate, "moon.mod")
        if @fs.exists(mod_file) &&
          moon_mod_name(read_text(mod_file)) == Some(target_name) &&
          @fs.exists(join_path(candidate, "runtime/moon.pkg")) {
          return Some(@fs.realpath(candidate))
        }
      }
    }
    match parent_dir(cursor) {
      Some(parent) => cursor = parent
      None => break
    }
  }
  None
}

///|
async fn stage_package_runtime(
  project_dir : String,
  staging : String,
  napi_version : Int32,
) -> String {
  let assets = @assets.files()
  mkdirp(join_path(staging, ".napi-mbt/include"))
  for
    header in [
      "napi_callbacks.h", "napi_lifecycle.h", "napi_owned_binary.h", "napi_native_task.h",
      "napi_native_task_runtime.h", "napi_worker_lifecycle.h",
    ] {
    if assets.get("template/" + header) is Some(text) {
      write_text_file(join_path(staging, ".napi-mbt/include/" + header), text)
    }
  }
  let mooncake_mod = join_path(staging, ".mooncakes/unmbt/napi-mbt")
  let mooncake_runtime = join_path(mooncake_mod, "runtime")
  let runtime_dir = if @fs.exists(join_path(mooncake_runtime, "moon.pkg")) {
    let moon_mod_path = join_path(mooncake_mod, "moon.mod")
    let resolved_version = if @fs.exists(moon_mod_path) {
      moon_mod_field(read_text(moon_mod_path), "version").unwrap_or(VERSION)
    } else {
      VERSION
    }
    write_text_file(
      moon_mod_path,
      "name = \"unmbt/napi-mbt\"\n\nversion = \"\{resolved_version}\"\n\npreferred_target = \"native\"\n\nsupported_targets = \"native\"\n",
    )
    mooncake_runtime
  } else {
    let staged_mod = join_path(staging, ".napi-mbt/deps/napi-mbt")
    let staged_runtime = join_path(staged_mod, "runtime")
    mkdirp(staged_runtime, recursive=true)
    write_text_file(
      join_path(staged_mod, "moon.mod"),
      "name = \"unmbt/napi-mbt\"\n\nversion = \"\{VERSION}\"\n\npreferred_target = \"native\"\n\nsupported_targets = \"native\"\n",
    )
    match find_workspace_module(project_dir, "unmbt/napi-mbt") {
      Some(mod_dir) =>
        copy_build_workspace(join_path(mod_dir, "runtime"), staged_runtime, [])
      None => {
        // Materialize the matching embedded runtime when unmbt/napi-mbt has not
        // yet been fetched into .mooncakes/ or linked via moon.work.
        for name, text in assets {
          if name.has_prefix("template/") {
            let rel = name[9:].to_owned()
            if ![
                "napi_native_task.h", "napi_native_task_runtime.h", "napi_worker_lifecycle.h",
              ].contains(rel) {
              write_text_file(join_path(staged_runtime, rel), text)
            }
          }
        }
        write_text_file(
          join_path(staged_runtime, "moon.pkg"),
          "import {\n  \"moonbitlang/core/encoding/utf8\",\n}\n\noptions(\n  \"native-stub\": [ \"stub.c\" ],\n)\n",
        )
      }
    }
    let work_path = join_path(staging, "moon.work")
    let members = if @fs.exists(work_path) {
      moon_work_members(read_text(work_path))
    } else {
      ["."]
    }
    if !members.contains(".") {
      members.push(".")
    }
    if !members.contains("./.napi-mbt/deps/napi-mbt") {
      members.push("./.napi-mbt/deps/napi-mbt")
    }
    write_text_file(
      work_path,
      "members = [\n" +
      members.map(m => "  " + Json(m).stringify() + ",").join("\n") +
      "\n]\n",
    )
    staged_runtime
  }
  mkdirp(join_path(runtime_dir, ".napi-mbt/include"))
  for name, text in assets {
    if name.has_prefix("include/") {
      write_text_file(join_path(runtime_dir, ".napi-mbt/" + name), text)
    }
  }
  let runtime_pkg = join_path(runtime_dir, "moon.pkg")
  write_text_file(
    runtime_pkg,
    runtime_package_overlay(read_text(runtime_pkg), napi_version, windows()),
  )
  runtime_dir
}

///|
async fn build(
  directory : String,
  release : Bool,
  dry_run : Bool,
  target_override : String?,
  output_directory~ : String? = None,
  no_cache~ : Bool = false,
) -> Unit {
  let timer = BuildTimer::new()
  let dir = normalize_path(@fs.realpath(directory))
  let conf = config(dir)
  let target = target_override.unwrap_or(host_target())
  if !conf.targets.is_empty() && !conf.targets.contains(target) {
    fail("Target \{target} is not listed in napi-mbt.json")
  }
  if target != host_target() {
    fail(
      "Cross-compiling \{target} requires a matching host toolchain; current host is \{host_target()}",
    )
  }
  validate_builder(conf.builder, windows())
  let mode = if release { "release" } else { "debug" }
  if dry_run {
    println(
      "[napi-mbt] dry-run: check toolchain; generate bindings; copy isolated workspace; moon build --target native --\{mode} \{conf.source_dir}; publish addon",
    )
    return
  }
  let lock = project_lock(dir)
  defer lock.close()
  let conf = config(dir)
  if !conf.targets.is_empty() && !conf.targets.contains(target) {
    fail("Target is no longer listed in napi-mbt.json")
  }
  validate_builder(conf.builder, windows())
  let package_before = if @fs.exists(join_path(dir, "package.json")) {
    Some(@fs.read_binary(join_path(dir, "package.json")))
  } else {
    None
  }
  let artifact_root = output_path(dir, output_directory)
  let excluded = if @fs.exists(artifact_root) {
    [@fs.realpath(artifact_root)]
  } else {
    []
  }
  if excluded.contains(@fs.realpath(dir)) {
    fail("Output directory must not be the project root")
  }
  let fallback = cache_fallback(dir)
  let cached = !no_cache && fallback is None
  if !no_cache && fallback is Some(reason) {
    eprintln("[napi-mbt] cache disabled: " + reason)
  }
  let stat_index_path = join_path(dir, ".napi-mbt/stat-index.json")
  let stat_index : StatIndex? = if cached {
    Some(StatIndex::load(stat_index_path))
  } else {
    None
  }
  let inputs = input_snapshot(dir, excluded, conf~, stat_index?)
  let toolchain = build_toolchain(
    dir,
    conf.builder,
    cached,
    source_dir=conf.source_dir,
  )
  defer @async.protect_from_cancel(() => toolchain.close())
  timer.stage("toolchain")
  let identity = cache_identity(dir, toolchain, target, mode)
  let partition = join_path(
    dir,
    ".napi-mbt/cache/" + adapter_checksum(stable_json(identity)),
  )
  let raw_inputs_path = join_path(partition, "raw-inputs.json")
  let cache_metadata_path = join_path(partition, "inputs.json")
  let workspace_dir = join_path(partition, "workspace")
  let inputs_digest = adapter_checksum(stable_json(inputs))
  if cached {
    for
      path in [
        join_path(dir, ".napi-mbt/cache"),
        partition,
        workspace_dir,
        join_path(workspace_dir, ".napi-mbt"),
        join_path(workspace_dir, "_build"),
      ] {
      if lstat_kind(path) is Some(kind) && kind != Directory {
        fail("Build cache must contain real directories")
      }
    }
    for
      path in [
        raw_inputs_path,
        join_path(workspace_dir, ".napi-mbt/napi.lib"),
        join_path(workspace_dir, ".napi-mbt/napi.lib.source"),
        join_path(workspace_dir, ".napi-mbt/cc"),
        join_path(workspace_dir, ".napi-mbt/cc.c"),
      ] {
      if lstat_kind(path) is Some(kind) && kind != Regular {
        fail("Build cache metadata must be a regular file")
      }
    }
  }
  let warm_fast_path = if cached &&
    lstat_kind(workspace_dir) == Some(Directory) &&
    lstat_kind(raw_inputs_path) == Some(Regular) &&
    validate_cache_metadata(cache_metadata_path) is Some(_) {
    let raw_matches = try
      read_text(raw_inputs_path).trim().to_owned() == inputs_digest
    catch {
      _ => false
    }
    raw_matches &&
    (if windows() {
      lstat_kind(join_path(workspace_dir, ".napi-mbt/napi.lib")) ==
      Some(Regular)
    } else {
      lstat_kind(join_path(workspace_dir, ".napi-mbt/cc")) == Some(Regular)
    })
  } else {
    false
  }
  let mut staging : String? = None
  defer @async.protect_from_cancel(() => {
    if staging is Some(tmp) && @fs.exists(tmp) {
      @fs.remove(tmp, recursive=true)
    }
  })
  let workspace = if cached {
    workspace_dir
  } else {
    let tmp = normalize_path(@fs.tmpdir(prefix="napi-mbt-build-"))
    staging = Some(tmp)
    tmp
  }
  let generated = if warm_fast_path {
    let gen = generate(dir, false, for_build=true, write=false)
    timer.stage("generate")
    println("[napi-mbt] cache workspace: " + workspace)
    gen
  } else {
    let stage = match staging {
      Some(tmp) => tmp
      None => {
        let tmp = normalize_path(@fs.tmpdir(prefix="napi-mbt-build-"))
        staging = Some(tmp)
        tmp
      }
    }
    copy_build_workspace(dir, stage, [], excluded~)
    if input_snapshot(stage, [], conf~) != inputs {
      fail(
        "Project inputs changed during build; retry to preserve the previous artifacts",
      )
    }
    let generated = generate(stage, false, for_build=true)
    timer.stage("generate")
    mkdirp(join_path(stage, ".napi-mbt/include"))
    for name, text in @assets.files() {
      if !name.has_prefix("template/") &&
        !name.has_prefix("async/") &&
        !name.has_prefix("workers/") {
        write_text_file(join_path(stage, ".napi-mbt/" + name), text)
      }
    }
    let runtime_dir : String? = if conf.runtime == "package" {
      Some(stage_package_runtime(dir, stage, conf.napi_version))
    } else {
      None
    }
    if runtime_dir is Some(rdir) &&
      generated.source.classes.any(c => c.finalizer is Some(_)) {
      let lifecycle = join_path(rdir, "napi_lifecycle.h")
      if !@fs.exists(lifecycle) ||
        !read_text(lifecycle).contains("napi_mbt_class_wrap_finalized") {
        fail(
          "@napi finalize requires unmbt/napi-mbt runtime with class finalizer support (upgrade unmbt/napi-mbt or use runtime: \"vendored\")",
        )
      }
    }
    let uses_async = conf.features.contains("async") ||
      generated.source.features.contains("async")
    if uses_async {
      patch_async_dependency(
        stage,
        source_dir=conf.source_dir,
        is_package_runtime=conf.runtime == "package",
        runtime_dir~,
        runtime_alias=generated.runtime_alias,
      )
    }
    if !conf.native_tasks.is_empty() {
      prepare_native_tasks(
        stage,
        source_dir=conf.source_dir,
        is_package_runtime=conf.runtime == "package",
        runtime_alias=generated.runtime_alias,
      )
    }
    if uses_async {
      let definition = join_path(stage, ".napi-mbt/node_api.def")
      write_text_file(
        definition,
        read_text(definition) +
        "\nuv_handle_size\nuv_handle_get_data\nuv_handle_set_data\nuv_async_init\nuv_async_send\nuv_timer_init\nuv_timer_start\nuv_timer_stop\nuv_ref\nuv_unref\nuv_close\n",
      )
    }
    let staging_pkg_dir = source_path(stage, conf.source_dir)
    if !windows() {
      guard toolchain.report
        is { "compiler": { "path": String(compiler), .. }, .. } else {
        fail("Missing compiler diagnostic")
      }
      let package_text = read_text(join_path(staging_pkg_dir, "moon.pkg"))
      let configured_exports = package_strings(
        package_value(package_text, native_block(package_text), "exports"),
      ) catch {
        _ => []
      }
      // The ELF/Mach-O dynamic symbol table contains generated adapter names,
      // not the JavaScript property names. A JS export called `read` is backed by
      // `napi_mbt_adapter_read` and cannot interpose libc's `read`; only explicit
      // native-link exports and generated native symbols belong in this check.
      let native_exports = generated.source.native_exports()
      native_exports.append(configured_exports)
      validate_unix_export_symbols(compiler, dir, native_exports)
    }
    prepare_package(stage, generated)
    if !windows() {
      guard toolchain.report
        is { "compiler": { "path": String(compiler), .. }, .. } else {
        fail("Missing compiler diagnostic")
      }
      validate_package_compilers(stage, compiler)
      let path = join_path(staging_pkg_dir, "moon.pkg")
      let pkg = read_text(path)
      write_text_file(
        path,
        package_set(
          pkg,
          native_block(pkg),
          "cc",
          Json(join_path(workspace, ".napi-mbt/cc")).stringify(),
        ),
      )
    }
    if cached {
      for path in [join_path(dir, ".napi-mbt/cache"), partition, workspace] {
        if lstat_kind(path) is Some(kind) && kind != Directory {
          fail("Build cache must contain real directories")
        }
      }
      mkdirp(partition)
      // Invalidate warm_fast_path metadata before mutating workspace so a
      // concurrent edit, build failure, or kill can never leave stale
      // raw-inputs.json claiming an older input snapshot matches workspace.
      if lstat_kind(raw_inputs_path) is Some(kind) {
        if kind != Regular {
          fail("Build cache metadata must be a regular file")
        }
        @fs.remove(raw_inputs_path)
      }
      sync_cache_tree(stage, workspace, cache_metadata_path)
      println("[napi-mbt] cache workspace: " + workspace)
    }
    generated
  }
  if windows() {
    guard toolchain.librarian is Some(lib) else {
      fail("MSVC lib.exe is required")
    }
    let def_path = join_path(workspace, ".napi-mbt/node_api.def")
    let lib_path = join_path(workspace, ".napi-mbt/napi.lib")
    let stamp = join_path(workspace, ".napi-mbt/napi.lib.source")
    for path in [def_path, lib_path, stamp] {
      if lstat_kind(path) is Some(kind) && kind != Regular {
        fail("Import library metadata must be a regular file")
      }
    }
    let definition = read_text(def_path)
    if lstat_kind(lib_path) != Some(Regular) ||
      lstat_kind(stamp) != Some(Regular) ||
      read_text(stamp) != definition {
      ignore(
        command(
          lib,
          [
            "/DEF:" + def_path,
            "/OUT:" + lib_path,
            "/MACHINE:" +
            (if target == "win32-arm64-msvc" { "ARM64" } else { "X64" }),
          ],
          workspace,
        ),
      )
      write_regular_atomic(stamp, definition, "Import library metadata")
    }
  }
  timer.stage("prepare")
  let env : Map[String, String] = {
    "MOONBIT_NEW_NATIVE": "0",
    "MOONBIT_ALLOCATOR": "system",
  }
  if !windows() {
    guard toolchain.report
      is { "compiler": { "path": String(compiler), .. }, .. } else {
      fail("Missing compiler diagnostic")
    }
    let driver = prepare_posix_compiler(
      workspace,
      compiler,
      validated=true,
      source_dir=conf.source_dir,
    )
    // Moon's runtime compilation ignores package cc as well as package flags.
    env["MOON_CC"] = driver
  } else if conf.builder == "clang" {
    guard toolchain.report
      is { "compiler": { "path": String(compiler), .. }, .. } else {
      fail("Missing compiler diagnostic")
    }
    env["MOON_CC"] = compiler
  }
  // Moon owns the package dependency graph and the complete linker invocation:
  // this includes every reachable stub archive, native dependency and user flag.
  let build_output = command(
    toolchain.moon,
    ["build", "--target", "native", "--" + mode, conf.source_dir],
    workspace,
    env~,
  )
  if verbose_commands.val {
    println(build_output)
  }
  timer.stage("compile-link")
  let mod_text = read_text(join_path(workspace, "moon.mod"))
  let mod_source = parse_relative_dir(
    moon_mod_source(mod_text).unwrap_or("."),
    "moon.mod source",
    allow_dist=false,
  )
  let pkg_rel = if conf.source_dir == mod_source {
    ""
  } else if mod_source == "." {
    "/" + conf.source_dir
  } else if conf.source_dir.has_prefix(mod_source + "/") {
    conf.source_dir[mod_source.length():].to_owned()
  } else {
    "/" + conf.source_dir
  }
  let default_artifacts = join_path(
      workspace,
      "_build/native/" + mode + "/build",
    ) +
    pkg_rel
  let artifacts = if @fs.exists(join_path(workspace, "moon.work")) {
    match moon_mod_name(mod_text) {
      Some(mod_name) => {
        let workspace_artifacts = join_path(
            workspace,
            "_build/native/" + mode + "/build/" + mod_name,
          ) +
          pkg_rel
        if @fs.exists(workspace_artifacts) {
          workspace_artifacts
        } else {
          default_artifacts
        }
      }
      None => default_artifacts
    }
  } else {
    default_artifacts
  }
  let binaries = @fs.readdir(artifacts, sort=true).filter(file => {
    file.has_suffix(".exe")
  })
  if binaries.length() != 1 {
    fail("Expected one MoonBit foreign-library artifact in \{artifacts}")
  }
  let output = join_path(output_path(dir, output_directory), target)
  mkdirp(output)
  let workspace_parts = workspace.split("/").to_array()
  let pending = join_path(
    output,
    "." + workspace_parts[workspace_parts.length() - 1].to_owned() + ".node",
  )
  let binary_data = @fs.read_binary(join_path(artifacts, binaries[0]))
  validate_artifact(binary_data, target)
  if target.has_prefix("linux-") {
    ignore(validate_linux_libc(binary_data, target))
  }
  write_file(pending, binary_data)
  errdefer @async.protect_from_cancel(() => {
    if @fs.exists(pending) {
      @fs.remove(pending)
    }
  })
  let package_after = if @fs.exists(join_path(dir, "package.json")) {
    Some(@fs.read_binary(join_path(dir, "package.json")))
  } else {
    None
  }
  if package_before != package_after ||
    input_snapshot(dir, excluded, conf~, stat_index?, trust_user_files=false) !=
    inputs ||
    cache_identity(dir, toolchain, target, mode) != identity {
    fail(
      "Project inputs changed during build; retry to preserve the previous artifacts",
    )
  }
  if cached && !warm_fast_path {
    write_regular_atomic(
      raw_inputs_path,
      inputs_digest + "\n",
      "Build cache metadata",
    )
  }
  if stat_index is Some(index) {
    if inputs is Object(files) {
      index.prune(files)
    }
    index.save(stat_index_path)
  }
  let destination = join_path(output, "napi_mbt.node")
  let backup = pending + ".previous"
  let had_binary = @fs.exists(destination)
  if had_binary {
    write_file(backup, @fs.read_binary(destination))
  }
  errdefer @async.protect_from_cancel(() => {
    if had_binary {
      @fs.rename(backup, destination, replace=true)
    } else if @fs.exists(destination) {
      @fs.remove(destination)
    }
  })
  @fs.rename(pending, destination, replace=true)
  mkdirp(join_path(dir, ".napi-mbt"))
  let location_text = (
      { "directory": @fs.realpath(output_path(dir, output_directory)) } : Json).stringify(
      indent=2,
    ) +
    "\n"
  let outputs = generated.user_outputs.copy()
  let output_digests : Map[String, Json] = Map([])
  for (name, text) in generated.user_outputs {
    if name != "package.json" {
      output_digests[name] = Json(content_digest(@utf8.encode(text)))
    }
  }
  let receipt : Json = {
    "schema": 1,
    "target": Json(target),
    "mode": Json(mode),
    "inputs": inputs,
    "identity": identity,
    "outputs": Json(output_digests),
    "binary": Json(content_digest(@fs.read_binary(destination))),
  }
  outputs.push(
    (
      ".napi-mbt/receipt-" + target + ".json",
      receipt.stringify(indent=2) + "\n",
    ),
  )
  outputs.push((".napi-mbt/build-output.json", location_text))
  let user_removals = generated.removals.filter(name => {
    !name.has_suffix(".mbt") && !name.has_suffix(".c")
  })
  if !user_removals.contains("napi_manifest.json") {
    user_removals.push("napi_manifest.json")
  }
  install_outputs(dir, outputs, false, removals=user_removals)
  if had_binary {
    @fs.remove(backup) catch {
      error => eprintln("[napi-mbt] backup cleanup: " + error.to_string())
    }
  }
  timer.stage("publish-artifact")
  println("[napi-mbt] built \{output}/napi_mbt.node")
  if verbose_commands.val {
    eprintln("[napi-mbt] total: \{@env.now() - timer.start} ms")
  }
}
