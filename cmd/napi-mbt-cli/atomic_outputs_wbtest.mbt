///|
async test "check mode performs no writes and rejects stale output" {
  let dir = @fs.tmpdir(prefix="napi-mbt-check-")
  defer @fs.remove(dir, recursive=true)
  write_text_file(dir + "/one.txt", "same")
  let before = @fs.mtime(dir + "/one.txt")
  install_outputs(dir, [("one.txt", "same")], true)
  assert_eq(@fs.mtime(dir + "/one.txt"), before)
  assert_true(!@fs.exists(dir + "/.napi-mbt"))
  try install_outputs(dir, [("one.txt", "changed")], true) catch {
    _ => ()
  } noraise {
    _ => fail("Expected stale file rejection")
  }
  assert_eq(@fs.read_text(dir + "/one.txt"), "same")
  assert_true(!@fs.exists(dir + "/.napi-mbt"))
}

///|
async test "output batch restores earlier files after a later rename fails" {
  let dir = @fs.tmpdir(prefix="napi-mbt-atomic-")
  defer @fs.remove(dir, recursive=true)
  write_text_file(dir + "/one.txt", "original")
  write_text_file(dir + "/disabled.txt", "restore me")
  try
    install_outputs(
      dir,
      [("one.txt", "changed"), ("missing/two.txt", "new")],
      false,
      removals=["disabled.txt"],
      create_parents=false,
    )
  catch {
    _ => ()
  } noraise {
    _ => fail("Expected failed installation")
  }
  assert_eq(@fs.read_text(dir + "/one.txt"), "original")
  assert_eq(@fs.read_text(dir + "/disabled.txt"), "restore me")
  assert_true(!@fs.exists(dir + "/missing/two.txt"))
  install_outputs(
    dir,
    [
      ("one.txt", "changed"),
      ("two.txt", "new"),
      ("dist/index.cjs", "module.exports = {};\n"),
      (".napi-mbt/manifest.json", "{}\n"),
    ],
    false,
  )
  assert_eq(@fs.read_text(dir + "/one.txt"), "changed")
  assert_eq(@fs.read_text(dir + "/two.txt"), "new")
  assert_eq(@fs.read_text(dir + "/dist/index.cjs"), "module.exports = {};\n")
  assert_eq(@fs.read_text(dir + "/.napi-mbt/manifest.json"), "{}\n")
  write_text_file(dir + "/blocked", "not a dir")
  try install_outputs(dir, [("blocked/file.txt", "nope")], false) catch {
    _ => ()
  } noraise {
    _ => fail("Expected file-as-parent rejection")
  }
}
