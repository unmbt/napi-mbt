///|
async fn install_outputs(
  dir : String,
  outputs : Array[(String, String)],
  check : Bool,
  removals~ : Array[String] = [],
  create_parents~ : Bool = true,
) -> Unit {
  let dir = normalize_path(dir)
  // Validate all destinations before staging, and never touch the filesystem in
  // check mode (including creating the generator's work directory).
  for (name, text) in outputs {
    let parts = name.replace_all(old="\\", new="/").split("/").to_array()
    for count in 1..<parts.length() {
      let parent = join_path(
        dir,
        parts[:count].map(p => p.to_owned()).join("/"),
      )
      if @fs.exists(parent) &&
        @fs.kind(parent, follow_symlink=false) != Directory {
        fail("Generated output parent must be a directory: \{parent}")
      }
    }
    let path = join_path(dir, name)
    let exists = @fs.exists(path)
    if exists && @fs.kind(path, follow_symlink=false) != Regular {
      fail("Generated output must be a regular file: \{path}")
    }
    if check && (!exists || read_text(path) != text) {
      fail("Generated file is not up-to-date: \{name}")
    }
  }
  for name in removals {
    let path = join_path(dir, name)
    if @fs.exists(path) {
      if @fs.kind(path, follow_symlink=false) != Regular {
        fail("Generated output must be a regular file: \{path}")
      }
      if check {
        fail("Disabled generated file still exists: \{name}")
      }
    }
  }
  if check {
    return
  }
  let token = @fs.tmpdir(prefix="napi-mbt-generate-")
  defer @fs.remove(token)
  let parts = token.replace_all(old="\\", new="/").split("/").to_array()
  let staging = join_path(
    dir,
    ".napi-mbt/" + parts[parts.length() - 1].to_owned(),
  )
  mkdirp(staging)
  defer @fs.remove(staging, recursive=true)
  for i, (_, text) in outputs {
    write_text_file(join_path(staging, "\{i}.new"), text)
  }
  let backups : Array[Int32] = []
  let installed : Array[Int32] = []
  let removed : Array[Int32] = []
  errdefer @async.protect_from_cancel(() => {
    for i in installed.rev() {
      @fs.remove(join_path(dir, outputs[i].0))
    }
    for i in backups.rev() {
      @fs.rename(
        join_path(staging, "\{i}.old"),
        join_path(dir, outputs[i].0),
        replace=true,
      )
    }
    for i in removed.rev() {
      @fs.rename(
        join_path(staging, "\{i}.removed"),
        join_path(dir, removals[i]),
        replace=true,
      )
    }
  })
  for i, name in removals {
    let path = join_path(dir, name)
    if @fs.exists(path) {
      @fs.rename(path, join_path(staging, "\{i}.removed"))
      removed.push(i)
    }
  }
  for i, (name, _) in outputs {
    let destination = join_path(dir, name)
    if create_parents && parent_dir(destination) is Some(parent) {
      mkdirp(parent)
    }
    if @fs.exists(destination) {
      @fs.rename(destination, join_path(staging, "\{i}.old"))
      backups.push(i)
    }
    @fs.rename(join_path(staging, "\{i}.new"), destination)
    installed.push(i)
  }
}
