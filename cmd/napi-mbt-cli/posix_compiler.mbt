///|
async fn resolve_compiler(path : String, dir : String) -> String {
  if path.contains("/") {
    @fs.realpath(if path.has_prefix("/") { path } else { dir + "/" + path })
  } else {
    require_command(path)
  }
}

///|
async fn configured_native_compiler(
  dir : String,
  builder : String,
  source_dir~ : String = ".",
) -> String? {
  if builder == "gcc" || builder == "clang" {
    return Some(require_command(builder))
  }
  if @env.get_env_var("MOON_CC") is Some(path) {
    return Some(resolve_compiler(path, dir))
  }
  package_native_compiler(source_path(dir, source_dir))
}

///|
async fn package_native_compiler(dir : String) -> String? {
  if !@fs.exists(dir + "/moon.pkg") {
    return None
  }
  let text = read_text(dir + "/moon.pkg")
  let tokens = package_tokens(text)
  let has_link = package_call(tokens, "link") is Some(_) ||
    (
      package_call(tokens, "options") is Some(open) &&
      package_field(tokens, open, "link") is Some(_)
    )
  if !has_link {
    return None
  }
  if package_value(text, native_block(text), "cc") is Some(raw) {
    guard @json.parse(raw) is String(path) else {
      fail("Native cc must be a compiler path")
    }
    return Some(resolve_compiler(path, dir))
  }
  None
}

///|
async fn validate_package_compilers(dir : String, compiler : String) -> Unit {
  if package_native_compiler(dir) is Some(selected) &&
    @fs.realpath(selected) != @fs.realpath(compiler) {
    fail(
      "Native compiler in \{dir}/moon.pkg conflicts with the addon toolchain: \{selected} vs \{compiler}",
    )
  }
  for name in @fs.readdir(dir) {
    if [".napi-mbt", "_build", ".git"].contains(name) {
      continue
    }
    let path = dir + "/" + name
    if @fs.kind(path) == Directory {
      validate_package_compilers(path, compiler)
    }
  }
}

///|
// The pinned Moon builder does not forward package flags when compiling its
// runtime objects. A native compiler driver adds PIC to that invocation too.
// It delegates to the already-probed compiler and preserves every argument.
async fn prepare_posix_compiler(
  workspace : String,
  compiler : String,
  validated~ : Bool = false,
  source_dir~ : String = ".",
) -> String {
  if !validated {
    validate_package_compilers(workspace, compiler)
  }
  let source = join_path(workspace, ".napi-mbt/cc.c")
  let driver = join_path(workspace, ".napi-mbt/cc")
  for path in [source, driver] {
    if lstat_kind(path) is Some(kind) && kind != Regular {
      fail("Compiler wrapper must be a regular file")
    }
  }
  let archiver = @env.get_env_var("MOON_AR").unwrap_or(
    command(compiler, ["-print-prog-name=ar"], workspace).trim().to_owned(),
  )
  let archive_path = resolve_compiler(archiver, workspace)
  let archive_link = join_path(workspace, ".napi-mbt/ar")
  match lstat_kind(archive_link) {
    None => @fs.symlink(archive_link, target=archive_path)
    Some(SymLink) =>
      if !@fs.exists(archive_link) ||
        @fs.realpath(archive_link) != @fs.realpath(archive_path) {
        @fs.remove(archive_link)
        @fs.symlink(archive_link, target=archive_path)
      }
    Some(_) => fail("Archiver wrapper link must be a symlink")
  }
  let compiler_literal = Json(compiler).stringify()
  let contents = "#include <unistd.h>\n#include <stdlib.h>\n#include <stdio.h>\nint main(int argc, char **argv) {\n  char **args = calloc((size_t)argc + 2, sizeof(char *));\n  if (!args) return 127;\n  args[0] = " +
    compiler_literal +
    ";\n  for (int i = 1; i < argc; i++) args[i] = argv[i];\n  args[argc] = \"-fPIC\";\n  execv(args[0], args);\n  perror(\"napi-mbt native compiler\");\n  free(args);\n  return 127;\n}\n"
  if lstat_kind(driver) != Some(Regular) ||
    lstat_kind(source) != Some(Regular) ||
    read_text(source) != contents {
    write_regular_atomic(source, contents, "Compiler wrapper source")
    ignore(command(compiler, [source, "-o", driver], workspace))
  }
  let path = join_path(source_path(workspace, source_dir), "moon.pkg")
  let text = read_text(path)
  let updated = package_set(
    text,
    native_block(text),
    "cc",
    Json(driver).stringify(),
  )
  if text != updated {
    write_text_file(path, updated)
  }
  driver
}
