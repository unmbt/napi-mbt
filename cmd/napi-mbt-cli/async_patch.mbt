///|
const PINNED_ASYNC_VERSION : String = "0.22.10"

///|
let package_runtime_symbols : ReadOnlyArray[String] = [
  "NapiEnv", "NapiValue", "NapiDeferred", "NapiReference", "NapiCallback", "NapiError",
  "napi_promise_new", "napi_promise_resolve", "napi_promise_reject", "napi_failure",
  "result_from_status", "throw_napi_error", "moonbit_dummy_napi_value", "napi_closure_new",
  "set_Unit", "set_Bool", "get_Bool", "napi_error_value", "napi_is_nullish", "napi_require_object",
  "napi_null", "napi_undefined", "napi_field_get", "napi_field_set", "napi_array_new",
  "napi_object_new",
]

///|
fn is_ident_start(c : UInt16) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_'
}

///|
fn is_ident_continue(c : UInt16) -> Bool {
  is_ident_start(c) || (c >= '0' && c <= '9')
}

///|
fn qualify_runtime_symbols(source : String, rt : String) -> String {
  if rt.is_empty() {
    return source
  }
  let out = StringBuilder()
  let n = source.length()
  let mut i = 0
  while i < n {
    let c = source[i]
    if (c == '/' && i + 1 < n && source[i + 1] == '/') ||
      ((c == '#' || c == '$') && i + 1 < n && source[i + 1] == '|') {
      let start = i
      while i < n && source[i] != '\n' {
        i += 1
      }
      out.write_string(source[start:i].to_owned())
      continue
    }
    if (c == 'b' || c == 'B') && i + 1 < n && source[i + 1] == '"' {
      let start = i
      i += 2
      while i < n && source[i] != '"' && source[i] != '\n' {
        if source[i] == '\\' && i + 1 < n {
          i += 1
        }
        i += 1
      }
      if i < n {
        i += 1
      }
      out.write_string(source[start:i].to_owned())
      continue
    }
    if c == '"' || c == '\'' {
      let quote = c
      let start = i
      i += 1
      while i < n && source[i] != quote && source[i] != '\n' {
        if source[i] == '\\' && i + 1 < n {
          i += 1
        }
        i += 1
      }
      if i < n {
        i += 1
      }
      out.write_string(source[start:i].to_owned())
      continue
    }
    if is_ident_start(c) {
      let start = i
      i += 1
      while i < n && is_ident_continue(source[i]) {
        i += 1
      }
      let ident = source[start:i].to_owned()
      let already_qualified = (
          start > 0 && (source[start - 1] == '.' || source[start - 1] == '@')
        ) ||
        (start >= 2 && source[start - 1] == ':' && source[start - 2] == ':')
      if !already_qualified && package_runtime_symbols.contains(ident) {
        out.write_string(rt)
      }
      out.write_string(ident)
      continue
    }
    out.write_string(source[i:i + 1].to_owned())
    i += 1
  }
  out.to_string()
}

///|
fn adapter_checksum(text : String) -> String {
  let mut digest = 14695981039346656037UL
  for byte in @utf8.encode(text) {
    digest = (digest ^ byte.to_uint64()) * 1099511628211UL
  }
  digest.to_string(radix=16)
}

///|
/// Only call on a copied build workspace. Validate all upstream files before
/// applying any replacements; never patch the user's dependency cache.
async fn patch_async_dependency(
  workspace : String,
  source_dir~ : String = ".",
  is_package_runtime~ : Bool = false,
  runtime_dir~ : String? = None,
  runtime_alias~ : String = "napi",
) -> Unit {
  let assets = @assets.files()
  let root = join_path(workspace, ".mooncakes/moonbitlang/async")
  if !@fs.exists(join_path(root, "moon.mod")) {
    fail(
      "Async exports require moonbitlang/async@\{PINNED_ASYNC_VERSION}; run moon add moonbitlang/async@\{PINNED_ASYNC_VERSION} first",
    )
  }
  let manifest = read_text(join_path(root, "moon.mod"))
  let tokens = package_tokens(manifest)
  let mut version : String? = None
  for i, token in tokens {
    if token.value == "version" &&
      tokens.get(i + 1).map(t => t.value) == Some("=") {
      version = tokens.get(i + 2).map(t => t.value)
      break
    }
  }
  if version != Some(PINNED_ASYNC_VERSION) {
    fail(
      "Async adapter requires exactly moonbitlang/async \{PINNED_ASYNC_VERSION}; found " +
      version.unwrap_or("no version"),
    )
  }
  guard assets.get("async/manifest.json") is Some(metadata) &&
    @json.parse(metadata) is { "files": Array(files), .. } else {
    fail("Missing embedded async adapter manifest")
  }
  let outputs : Array[(String, String)] = []
  for entry in files {
    guard entry
      is { "path": String(path), "before": before, "after": String(after), .. } else {
      fail("Invalid async adapter entry")
    }
    if path.contains("..") || !path.has_prefix("src/") {
      fail("Invalid async adapter path")
    }
    let target = join_path(root, path)
    match before {
      String(checksum) => {
        let source = @fs.read_text(target).replace_all(old="\r\n", new="\n")
        if adapter_checksum(source) != checksum {
          fail(
            "Async \{PINNED_ASYNC_VERSION} source checksum mismatch: \{path}",
          )
        }
      }
      Null =>
        if @fs.exists(target) {
          fail("Async adapter file already exists: \{path}")
        }
      _ => fail("Invalid async adapter checksum")
    }
    guard assets.get("async/files/" + path) is Some(patched) &&
      adapter_checksum(patched) == after else {
      fail("Corrupt embedded async adapter: \{path}")
    }
    outputs.push((target, patched))
  }
  mkdirp(join_path(root, "src/napi_host"))
  for (path, text) in outputs {
    write_text_file(path, text)
  }
  let event_package = join_path(root, "src/internal/event_loop/moon.pkg")
  write_text_file(
    event_package,
    append_package_import(
      read_text(event_package),
      "moonbitlang/async/io",
      "io",
    ),
  )
  let pkg_dir = source_path(workspace, source_dir)
  let rt = "@" + runtime_alias + "."
  for name in ["napi_async.h", "napi_async.mbt", "LIBUV-LICENSE"] {
    let target = if name == "napi_async.h" && is_package_runtime {
      match runtime_dir {
        Some(dir) => join_path(dir, name)
        None => {
          mkdirp(join_path(workspace, ".napi-mbt/include"))
          join_path(workspace, ".napi-mbt/include/" + name)
        }
      }
    } else {
      join_path(pkg_dir, name)
    }
    let text = if name == "napi_async.mbt" && is_package_runtime {
      "///|\nextern \"c\" fn napi_reference_empty() -> \{rt}NapiReference = \"napi_mbt_callback_empty\"\n\n///|\n#borrow(result)\nextern \"c\" fn napi_is_promise(\n  env : \{rt}NapiEnv,\n  value : \{rt}NapiValue,\n  result : Ref[Bool],\n) -> Int32 = \"moonbit_napi_is_promise\"\n\n" +
      qualify_runtime_symbols(assets["async/" + name], rt)
    } else {
      assets["async/" + name]
    }
    write_text_file(target, text)
  }
  let pkg_path = join_path(pkg_dir, "moon.pkg")
  let pkg = read_text(pkg_path)
  if pkg.contains("@napi_mbt_async") {
    fail("Package alias @napi_mbt_async is reserved for the async adapter")
  }
  write_text_file(
    pkg_path,
    append_package_import(pkg, "moonbitlang/async/napi_host", "napi_mbt_async"),
  )
  let c_target = if is_package_runtime {
    match runtime_dir {
      Some(dir) => join_path(dir, "stub.c")
      None => join_path(pkg_dir, "napi_glue.c")
    }
  } else {
    join_path(pkg_dir, "stub.c")
  }
  write_text_file(
    c_target,
    read_text(c_target) + "\n#include \"napi_async.h\"\n",
  )
}

///|
fn append_package_import(
  source : String,
  path : String,
  package_alias : String,
) -> String raise {
  let tokens = package_tokens(source)
  for i, token in tokens {
    if token.value == "import" &&
      tokens.get(i + 1).map(t => t.value) == Some("{") {
      let end = package_close(tokens, i + 1)
      if tokens.get(end + 1).map(t => t.value) == Some("for") {
        continue
      }
      if tokens[i + 1:end].any(t => t.quoted && t.value == path) {
        fail(
          "Async adapter import conflicts with an existing import of \{path}",
        )
      }
      let insert = tokens[i + 1].end
      return source[:insert].to_owned() +
        "\n  " +
        Json(path).stringify() +
        " @" +
        package_alias +
        "," +
        source[insert:].to_owned()
    }
  }
  "import { " + Json(path).stringify() + " @" + package_alias + " }\n" + source
}
