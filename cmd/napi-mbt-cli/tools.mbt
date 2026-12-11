///|
let verbose_commands : Ref[Bool] = Ref(false)

///|
fn lexical_compare(a : String, b : String) -> Int32 {
  let length = if a.length() < b.length() { a.length() } else { b.length() }
  for i in 0..<length {
    let difference = a[i].to_int() - b[i].to_int()
    if difference != 0 {
      return difference
    }
  }
  a.length() - b.length()
}

///|
fn normalize_path(path : String) -> String {
  let mut normalized = path.replace_all(old="\\", new="/")
  while normalized.length() > 1 &&
        normalized.has_suffix("/") &&
        !(normalized.length() == 3 && normalized[1] == ':') {
    normalized = normalized[:normalized.length() - 1].to_owned()
  }
  normalized
}

///|
fn join_path(base : String, child : String) -> String {
  let left = normalize_path(base)
  let mut right = child.replace_all(old="\\", new="/")
  while right.has_prefix("/") {
    right = right[1:].to_owned()
  }
  while right.length() > 1 && right.has_suffix("/") {
    right = right[:right.length() - 1].to_owned()
  }
  if right.is_empty() || right == "." {
    left
  } else if left.is_empty() {
    right
  } else if left.has_suffix("/") {
    left + right
  } else {
    left + "/" + right
  }
}

///|
fn parent_dir(path : String) -> String? {
  let normalized = normalize_path(path)
  match normalized.rev_find("/") {
    Some(slash) if slash > 0 =>
      if slash == 2 && normalized[1] == ':' {
        None
      } else {
        Some(normalized[:slash].to_owned())
      }
    _ => None
  }
}

///|
async fn mkdirp(path : String, recursive~ : Bool = true) -> Unit {
  let path = normalize_path(path)
  if @fs.exists(path) {
    if @fs.kind(path) != Directory {
      fail("Not a directory: \{path}")
    }
  } else {
    @fs.mkdir(path, recursive~)
  }
}

///|
async fn write_file(path : String, data : BytesView) -> Unit {
  @fs.write_binary(path, data, create_mode=CreateOrTruncate)
}

///|
// Text emitted by the CLI always goes through the UTF-8 encoder explicitly.
// This keeps project files portable across Windows code pages and prevents a
// native build from later failing while MoonBit decodes a generated source.
async fn write_text_file(path : String, text : String) -> Unit {
  @fs.write_binary(path, @utf8.encode(text), create_mode=CreateOrTruncate)
}

///|
// Native Windows tools may write diagnostics in the active code page instead
// of UTF-8. Their output is informational, so invalid byte sequences must not
// abort the build while being decoded.
fn command_output(data : Bytes) -> String {
  @utf8.decode_lossy(data)
}

///|
// Keep malformed source files from surfacing as the unhelpful
// `Malformed.Malformed` exception from the UTF-8 decoder.  Project source is
// required to be UTF-8 because the generator parses it as MoonBit text.
async fn read_text(path : String) -> String {
  let data = @fs.read_binary(path)
  @utf8.decode(data) catch {
    _ => fail("File is not valid UTF-8: \{path}")
  }
}

///|
async fn command(
  program : String,
  args : Array[String],
  dir : String,
  env? : Map[String, String],
) -> String {
  if verbose_commands.val {
    eprintln(
      "[napi-mbt] command " +
      Json(program).stringify() +
      " " +
      args.map(arg => Json(arg).stringify()).join(" ") +
      " [cwd=" +
      dir +
      "]",
    )
  }
  let res = @process.run(
    program,
    args,
    cwd=dir,
    extra_env=env.unwrap_or(Map([])),
    stdout=Collect,
    stderr=Collect,
  )
  let out = command_output(res.stdout_binary())
  let err = command_output(res.stderr_binary())
  if res.exit_code != 0 {
    fail("\{program} exited with status \{res.exit_code}:\n\{out}\{err}")
  }
  out + err
}

///|
async fn find_command(name : String) -> String? {
  let suffixes = if windows() { [".exe", ""] } else { [""] }
  for
    dir in @env.get_env_var("PATH")
    .unwrap_or("")
    .split(if windows() { ";" } else { ":" }) {
    for suffix in suffixes {
      let path = dir.to_owned() + "/" + name + suffix
      if @fs.exists(path) && @fs.can_execute(path) {
        return Some(@fs.realpath(path))
      }
    }
  }
  None
}

///|
async fn require_command(name : String) -> String {
  guard find_command(name) is Some(path) else {
    fail("Required tool not found on PATH: \{name}")
  }
  path
}

///|
fn visual_studio_generator(
  version : String,
  capabilities : Json,
) -> String raise {
  let major = version.split(".").to_array()[0]
  guard capabilities is { "generators": Array(items), .. } else {
    fail("Invalid CMake capabilities")
  }
  for item in items {
    if item is { "name": String(name), .. } &&
      name.has_prefix("Visual Studio \{major} ") {
      return name
    }
  }
  fail("CMake has no generator for Visual Studio \{major}; update CMake")
}

///|
async fn visual_studio(dir : String) -> (String, String) {
  let pf = @env.get_env_var("ProgramFiles(x86)").unwrap_or(
    "C:/Program Files (x86)",
  )
  let data = command(
    pf + "/Microsoft Visual Studio/Installer/vswhere.exe",
    [
      "-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
      "-format", "json", "-utf8",
    ],
    dir,
  )
  guard @json.parse(data)
    is [
      {
        "installationPath": String(path),
        "installationVersion": String(version),
        ..
      },
      ..,
    ] else {
    fail("Visual Studio C++ build tools are required")
  }
  (path, version)
}
