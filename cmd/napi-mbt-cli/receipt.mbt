///|
async fn verify_receipt(
  dir : String,
  target : String,
  artifact_root : String,
) -> Unit {
  let path = dir + "/.napi-mbt/receipt-" + target + ".json"
  if !@fs.exists(path) {
    fail(
      "Missing build receipt for " +
      target +
      "; run build --release before prepublish",
    )
  }
  guard @json.parse(read_text(path))
    is {
      "schema": Number(1, ..),
      "target": String(recorded_target),
      "mode": String(mode),
      "inputs": inputs,
      "identity": identity,
      "outputs": Object(outputs),
      "binary": String(binary),
      ..
    } else {
    fail("Invalid build receipt; rebuild before prepublish")
  }
  if recorded_target != target || !["release", "debug"].contains(mode) {
    fail("A matching build receipt for " + target + " is required")
  }
  let excluded = if @fs.exists(artifact_root) {
    [@fs.realpath(artifact_root)]
  } else {
    []
  }
  let conf = config(dir)
  if input_snapshot(dir, excluded, conf~) != inputs {
    fail("Build inputs changed; run build --release before prepublish")
  }
  if content_digest(
      @fs.read_binary(artifact_root + "/" + target + "/napi_mbt.node"),
    ) !=
    binary {
    fail("Binary does not match its build receipt; rebuild before prepublish")
  }
  for name, digest in outputs {
    if !is_generated_output_path(
        name,
        out_dir=conf.out_dir,
        source_dir=conf.source_dir,
      ) {
      fail("Invalid receipt output: " + name)
    }
    let full = join_path(dir, name)
    if !@fs.exists(full) ||
      Json(content_digest(@fs.read_binary(full))) != digest {
      fail("Generated output does not match its build receipt: " + name)
    }
  }
  if target == host_target() {
    let toolchain = build_toolchain(
      dir,
      conf.builder,
      true,
      source_dir=conf.source_dir,
    )
    defer @async.protect_from_cancel(() => toolchain.close())
    if cache_identity(dir, toolchain, target, mode) != identity {
      fail(
        "Build toolchain or configuration changed; rebuild before prepublish",
      )
    }
  }
}
