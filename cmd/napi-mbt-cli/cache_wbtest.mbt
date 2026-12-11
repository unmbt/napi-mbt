///|
test "cache command arguments are explicit" {
  assert_eq(parse_cli(["build", "--no-cache"]), ["build", ".", "--no-cache"])
  assert_eq(parse_cli(["clean", "work", "--cache"]), [
    "clean", "work", "--cache",
  ])
  try ignore(parse_cli(["clean"])) catch {
    _ => ()
  } noraise {
    _ => fail("clean needs --cache")
  }
}

///|
async test "cache sync retains timestamps, removes stale inputs and rebuilds corrupt metadata" {
  let temp = @fs.tmpdir(prefix="napi-mbt-cache-unit-")
  defer @fs.remove(temp, recursive=true)
  let source = temp + "/source"
  let workspace = temp + "/workspace"
  let metadata = temp + "/inputs.json"
  mkdirp(source)
  write_text_file(source + "/keep.mbt", "same")
  write_text_file(source + "/remove.mbt", "old")
  sync_cache_tree(source, workspace, metadata)
  let stamp = @fs.mtime(workspace + "/keep.mbt")
  sync_cache_tree(source, workspace, metadata)
  assert_eq(@fs.mtime(workspace + "/keep.mbt"), stamp)
  @fs.remove(source + "/remove.mbt")
  write_text_file(source + "/new.mbt", "new")
  sync_cache_tree(source, workspace, metadata)
  assert_true(!@fs.exists(workspace + "/remove.mbt"))
  assert_eq(read_text(workspace + "/new.mbt"), "new")
  mkdirp(workspace + "/_build")
  write_text_file(workspace + "/_build/sentinel", "cached object")
  write_text_file(source + "/new.h", "changed native input")
  sync_cache_tree(source, workspace, metadata)
  assert_true(!@fs.exists(workspace + "/_build"))
  write_text_file(temp + "/outside", "preserve")
  write_text_file(metadata, "{\"../outside\":\"invalid\"}")
  sync_cache_tree(source, workspace, metadata)
  assert_eq(read_text(temp + "/outside"), "preserve")
  assert_eq(read_text(workspace + "/keep.mbt"), "same")
}

///|
async test "mooncakes dependency filtering skips non-build directories and tests and keeps package cache enabled" {
  let temp = @fs.tmpdir(prefix="napi-mbt-mooncakes-filter-")
  defer @fs.remove(temp, recursive=true)
  let project = temp + "/project"
  let staging = temp + "/staging"
  mkdirp(project + "/.mooncakes/moonbitlang/async/src")
  mkdirp(project + "/.mooncakes/moonbitlang/async/examples/udp_ping_pong")
  mkdirp(project + "/.mooncakes/unmbt/napi-mbt/runtime")
  mkdirp(project + "/.mooncakes/unmbt/napi-mbt/cmd/napi-mbt-cli")
  write_text_file(
    project + "/napi-mbt.json",
    "{\"napiVersion\":8,\"runtime\":\"package\"}\n",
  )
  write_text_file(project + "/moon.pkg", "pkgtype(kind: \"foreign_library\")\n")
  write_text_file(project + "/lib.mbt", "///|\npub fn f() -> Int32 { 1 }\n")
  write_text_file(
    project + "/.mooncakes/moonbitlang/async/src/async.mbt",
    "///|\npub fn ok() -> Unit { () }\n",
  )
  write_text_file(
    project + "/.mooncakes/moonbitlang/async/src/async_test.mbt",
    "test { () }\n",
  )
  write_text_file(
    project +
    "/.mooncakes/moonbitlang/async/examples/udp_ping_pong/deprecated.mbt",
    "///|\nfn main { () }\n",
  )
  write_text_file(
    project + "/.mooncakes/unmbt/napi-mbt/moon.mod",
    "name = \"unmbt/napi-mbt\"\n",
  )
  write_text_file(
    project + "/.mooncakes/unmbt/napi-mbt/moon.pkg",
    "options(link: {\"native\": {\"cc-flags\": \"${build.NAPI_C_FLAGS}\"}})\n",
  )
  write_text_file(
    project + "/.mooncakes/unmbt/napi-mbt/runtime/moon.pkg",
    "options(\"native-stub\": [\"stub.c\"])\n",
  )
  write_text_file(
    project + "/.mooncakes/unmbt/napi-mbt/cmd/napi-mbt-cli/moon.pkg",
    "dev_build(rule: \"gen\", input: \"../../moon.mod\", output: \"x.mbt\")\n",
  )
  assert_eq(cache_fallback(project), None)
  copy_build_workspace(project, staging, [])
  assert_true(
    @fs.exists(staging + "/.mooncakes/moonbitlang/async/src/async.mbt"),
  )
  assert_true(
    !@fs.exists(staging + "/.mooncakes/moonbitlang/async/src/async_test.mbt"),
  )
  assert_true(!@fs.exists(staging + "/.mooncakes/moonbitlang/async/examples"))
  assert_true(
    @fs.exists(staging + "/.mooncakes/unmbt/napi-mbt/runtime/moon.pkg"),
  )
  assert_true(!@fs.exists(staging + "/.mooncakes/unmbt/napi-mbt/cmd"))
  let snap = stable_json(input_snapshot(project, []))
  assert_true(snap.contains("async/src/async.mbt"))
  assert_true(!snap.contains("async_test.mbt"))
  assert_true(!snap.contains("udp_ping_pong"))
  assert_true(!snap.contains("cmd/napi-mbt-cli"))
}
