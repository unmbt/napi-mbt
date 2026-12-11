///|
fn native_task_configurations(value : Json?) -> Array[(String, String)] raise {
  let fields = match value {
    None => Map([])
    Some(value) => object(value)
  }
  let names = fields.keys().to_array()
  names.sort_by(lexical_compare)
  names.map(name => {
    guard fields[name] is String(symbol) else {
      fail("nativeTasks values must be C ABI symbol names")
    }
    for value in [name, symbol] {
      if value.is_empty() ||
        value.has_prefix("napi_mbt_") ||
        value.has_prefix("__") ||
        !value
        .iter()
        .all(c => {
          (c >= 'a' && c <= 'z') ||
          (c >= 'A' && c <= 'Z') ||
          (c >= '0' && c <= '9') ||
          c == '_'
        }) ||
        (value[0] >= '0' && value[0] <= '9') {
        fail("Invalid or reserved native task name/symbol: " + value)
      }
    }
    (name, symbol)
  })
}

///|
fn native_task_source(tasks : Array[(String, String)]) -> String {
  tasks
  .map(task => {
    "///|\n#export_name(\"" +
    task.0 +
    "\")\npub async fn napi_mbt_task_export_" +
    task.0 +
    "(input : Bytes) -> Bytes { napi_native_task(\"" +
    task.0 +
    "\", input) }\n"
  })
  .join("\n")
}

///|
fn native_task_glue(tasks : Array[(String, String)]) -> String {
  if tasks.is_empty() {
    return ""
  }
  "\n#include \"napi_native_task_runtime.h\"\n" +
  tasks
  .map(task => "extern void " + task.1 + "(napi_mbt_task_context *);")
  .join("\n") +
  "\nstatic napi_mbt_task_function napi_mbt_task_lookup(const char *name) {\n" +
  tasks
  .map(task => {
    "  if (strcmp(name, \"" + task.0 + "\") == 0) return " + task.1 + ";"
  })
  .join("\n") +
  "\n  return NULL;\n}\n"
}

///|
async fn prepare_native_tasks(
  workspace : String,
  source_dir~ : String = ".",
  is_package_runtime~ : Bool = false,
  runtime_alias~ : String = "napi",
) -> Unit {
  let pkg_dir = source_path(workspace, source_dir)
  let path = join_path(pkg_dir, "moon.pkg")
  let source = read_text(path)
  let (source, package_alias) = ensure_package_import(
    source, "moonbitlang/async", "napi_mbt_tasks",
  )
  let (source, utf8_alias) = ensure_package_import(
    source, "moonbitlang/core/encoding/utf8", "napi_mbt_utf8",
  )
  write_text_file(path, source)
  let mut content = @assets.files()["async/native_tasks.mbt"]
    .replace_all(old="@napi_mbt_tasks", new="@" + package_alias)
    .replace_all(old="@utf8.", new="@" + utf8_alias + ".")
  if is_package_runtime {
    content = qualify_runtime_symbols(content, "@" + runtime_alias + ".")
  }
  write_text_file(join_path(pkg_dir, "napi_native_tasks.mbt"), content)
}
