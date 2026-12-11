///|
async fn prepare_package(dir : String, generated : Generated) -> Unit {
  if !windows() {
    prepare_dependency_pic(dir)
  }
  let pkg_dir = source_path(dir, generated.config.source_dir)
  let exports = generated.source.native_exports()
  for name in generated.config.worker_tasks {
    exports.push("napi_mbt_adapter___napi_mbt_snapshot_" + name)
  }
  let path = join_path(pkg_dir, "moon.pkg")
  let mut pkg_text = read_text(path)
  if generated.config.runtime == "package" {
    let (updated, _) = ensure_package_import(
      pkg_text,
      "unmbt/napi-mbt/runtime",
      generated.runtime_alias,
    )
    pkg_text = updated
  }
  let overlay = build_package_overlay(
    pkg_text,
    exports,
    generated.config.napi_version,
    windows(),
    is_package_runtime=generated.config.runtime == "package",
  )
  let overlay = if host_target().has_prefix("linux") {
    let symbols = package_strings(
      package_value(overlay, native_block(overlay), "exports"),
    )
    write_text_file(
      join_path(dir, ".napi-mbt/exports.map"),
      elf_export_map(symbols),
    )
    append_native_flag(
      overlay, "cc-link-flags", "-Wl,-Bsymbolic -Wl,--version-script=./.napi-mbt/exports.map",
    )
  } else if host_target().has_prefix("darwin") {
    append_native_flag(overlay, "cc-link-flags", "-undefined dynamic_lookup")
  } else {
    overlay
  }
  write_text_file(path, foreign_library_executable_overlay(overlay))
  for file in @fs.readdir(pkg_dir, sort=true) {
    if file.has_suffix(".mbt") {
      let source_path_file = join_path(pkg_dir, file)
      let source = read_text(source_path_file)
      let stripped = strip_export_name_attributes(source)
      if stripped != source {
        write_text_file(source_path_file, stripped)
      }
    }
  }
  // An executable package needs a main entry point. This source is written
  // only to the isolated workspace and is never installed into the user's
  // project or included in generated outputs; a loaded addon never calls it.
  write_text_file(
    join_path(pkg_dir, "napi_mbt_main.mbt"),
    "///|\nfn main { }\n",
  )
  // Reference the registration translation unit from MoonBit initialization,
  // so the native linker pulls it from the package's stub archive.
  write_text_file(
    join_path(pkg_dir, "napi_link.mbt"),
    "///|\nextern \"c\" fn napi_link_anchor() -> Unit = \"napi_mbt_link_anchor\"\n///|\nfn init { napi_link_anchor() }\n",
  )
  let glue_path = join_path(pkg_dir, "napi_glue.c")
  write_text_file(
    glue_path,
    read_text(glue_path) + "\nvoid napi_mbt_link_anchor(void) {}\n",
  )
}

///|
// Hide bundled runtime/C++ dependency symbols from Node and other addons while
// retaining the package's explicit C exports and the Node-API registration.
fn elf_export_map(exports : Array[String]) -> String {
  let symbols = exports.copy()
  if !symbols.contains("napi_register_module_v1") {
    symbols.push("napi_register_module_v1")
  }
  "{\n  global:\n" +
  symbols.map(name => "    " + Json(name).stringify() + ";").join("\n") +
  "\n  local: *;\n};\n"
}

///|
// Only the isolated copy is changed. Moon still chooses the dependency closure
// and owns all stub archive/link inputs; user flags and libraries are retained.
async fn prepare_dependency_pic(dir : String) -> Unit {
  for name in @fs.readdir(dir) {
    let path = dir + "/" + name
    if @fs.kind(path) == Directory {
      if [".napi-mbt", "_build", ".git"].contains(name) {
        continue
      }
      prepare_dependency_pic(path)
    } else if name == "moon.pkg" {
      let original = read_text(path)
      let updated = dependency_pic_overlay(original)
      if original != updated {
        write_text_file(path, updated)
      }
    }
  }
}
