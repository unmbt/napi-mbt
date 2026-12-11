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
