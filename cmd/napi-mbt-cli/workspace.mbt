///|
let ignored_build_directories : ReadOnlyArray[String] = [
  ".git", ".github", ".githooks", ".codegraph", ".napi-mbt", ".moonagent", ".repos",
  ".vscode", ".idea", "_build", "target", "node_modules", "artifacts", "dist", "npm",
  "licenses", "docs", "napi-rs", "packages",
]

///|
let ignored_mooncakes_directories : ReadOnlyArray[String] = [
  "examples", "docs", "tests", "benches", "benchmarks", "scripts",
]

///|
fn is_ignored_mooncakes_entry(
  mooncakes_depth : Int32,
  mooncakes_module : String?,
  name : String,
  is_dir : Bool,
) -> Bool {
  if mooncakes_depth < 3 {
    return false
  }
  if mooncakes_module == Some("unmbt/napi-mbt") && mooncakes_depth == 3 {
    return if is_dir {
      name != "runtime"
    } else {
      name != "moon.mod" && name != "LICENSE"
    }
  }
  if is_dir {
    mooncakes_depth == 3 && ignored_mooncakes_directories.contains(name)
  } else {
    name.has_suffix("_test.mbt") ||
    name.has_suffix("_wbtest.mbt") ||
    name.has_suffix(".mbt.md")
  }
}

///|
fn next_mooncakes_state(
  mooncakes_depth : Int32,
  mooncakes_owner : String?,
  mooncakes_module : String?,
  dir_name : String,
) -> (Int32, String?, String?) {
  if mooncakes_depth == 0 {
    if dir_name == ".mooncakes" {
      (1, None, None)
    } else {
      (0, None, None)
    }
  } else if mooncakes_depth == 1 {
    (2, Some(dir_name), None)
  } else if mooncakes_depth == 2 {
    let module_name = match mooncakes_owner {
      Some(owner) => Some(owner + "/" + dir_name)
      None => None
    }
    (3, mooncakes_owner, module_name)
  } else {
    (mooncakes_depth + 1, mooncakes_owner, mooncakes_module)
  }
}

///|
async fn copy_build_workspace(
  source : String,
  destination : String,
  ancestors : Array[String],
  excluded~ : Array[String] = [],
  mooncakes_depth~ : Int32 = 0,
  mooncakes_owner~ : String? = None,
  mooncakes_module~ : String? = None,
) -> Unit {
  let source = normalize_path(source)
  let destination = normalize_path(destination)
  let canonical = @fs.realpath(source)
  if excluded.contains(canonical) {
    return
  }
  if ancestors.contains(canonical) {
    fail("Cyclic directory link in build inputs: \{source}")
  }
  let parents = ancestors.copy()
  parents.push(canonical)
  mkdirp(destination)
  for name in @fs.readdir(source, sort=true) {
    if ignored_build_directories.contains(name) {
      continue
    }
    let src = join_path(source, name)
    let dst = join_path(destination, name)
    let is_dir = @fs.kind(src) == Directory
    if is_ignored_mooncakes_entry(
        mooncakes_depth, mooncakes_module, name, is_dir,
      ) {
      continue
    }
    if is_dir {
      let (next_depth, next_owner, next_module) = next_mooncakes_state(
        mooncakes_depth, mooncakes_owner, mooncakes_module, name,
      )
      copy_build_workspace(
        src,
        dst,
        parents,
        excluded~,
        mooncakes_depth=next_depth,
        mooncakes_owner=next_owner,
        mooncakes_module=next_module,
      )
    } else {
      write_file(dst, @fs.read_binary(src))
      if !windows() && @fs.can_execute(src) {
        @fs.chmod(dst, 0o755)
      }
    }
  }
}
