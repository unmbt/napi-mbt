///|
test "command defaults" {
  assert_eq(parse_cli(["targets"]), ["targets"])
  for command in ["init", "generate", "build", "prepublish"] {
    assert_eq(parse_cli([command]), [command, "."])
  }
}

///|
test "normalize native command options and directory" {
  assert_eq(parse_cli(["init", "--name=demo", "--force", "my project"]), [
    "init", "my project", "--name", "demo", "--force",
  ])
  assert_eq(parse_cli(["generate", "--check", "src"]), [
    "generate", "src", "--check",
  ])
  assert_eq(
    parse_cli(["build", "--release", "--target=linux-x64-gnu", "--dry-run"]),
    ["build", ".", "--target", "linux-x64-gnu", "--release", "--dry-run"],
  )
  assert_eq(parse_cli(["prepublish", "pkg", "--target", "darwin-arm64"]), [
    "prepublish", "pkg", "--target", "darwin-arm64",
  ])
  assert_eq(
    parse_cli([
      "init", "pkg", "--out-dir", "dist", "--source-dir", "src", "--with-release",
      "--no-ci", "--cjs-only",
    ]),
    [
      "init", "pkg", "--out-dir", "dist", "--source-dir", "src", "--with-release",
      "--no-ci", "--cjs-only",
    ],
  )
  assert_eq(parse_cli(["generate", "pkg", "--emit-glue"]), [
    "generate", "pkg", "--emit-glue",
  ])
}

///|
test "reject invalid commands options and values" {
  for
    argv in [
      ["unknown"],
      ["targets", "extra"],
      ["init", "a", "b"],
      ["build", "--unknown"],
      ["generate", "--generator"],
      ["generate", "--generator=invalid"],
      ["init", "--name"],
      ["init", "--cjs-only", "--esm-only"],
      ["generate", "--release"],
    ] {
    let rejected = try {
      ignore(parse_cli(argv))
      false
    } catch {
      _ => true
    }
    assert_true(rejected, msg="Expected rejection: \{Repr(argv)}")
  }
}
