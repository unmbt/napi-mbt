///|
async fn main {
  let args = parse_cli(@env.args()[1:].to_owned())
  let options : Map[String, String] = Map([])
  let flags : Array[String] = []
  for i = 2; i < args.length(); {
    if [
        "--name", "--target", "--output-dir", "--runtime", "--out-dir", "--source-dir",
        "--x64", "--arm64", "--output", "--from",
      ].contains(args[i]) {
      options[args[i]] = args[i + 1]
      continue i + 2
    } else {
      flags.push(args[i])
      continue i + 1
    }
  }
  if args[0] == "targets" {
    for target in supported_targets {
      println(target)
    }
    return
  }
  let dir = args[1]
  match args[0] {
    "doctor" => doctor(dir, flags.contains("--json"))
    "init" => {
      let cjs_only = flags.contains("--cjs-only")
      let esm_only = flags.contains("--esm-only")
      initialize(
        dir,
        options.get("--name"),
        flags.contains("--force"),
        runtime=options.get("--runtime").unwrap_or("package"),
        out_dir=options.get("--out-dir").unwrap_or("."),
        source_dir=options.get("--source-dir").unwrap_or("."),
        with_release=flags.contains("--with-release"),
        no_ci=flags.contains("--no-ci"),
        cjs=!esm_only,
        esm=!cjs_only,
      )
    }
    "generate" =>
      ignore(
        generate(
          dir,
          flags.contains("--check"),
          emit_glue=flags.contains("--emit-glue"),
        ),
      )
    "clean" => clean_cache(dir)
    "build" => {
      verbose_commands.val = flags.contains("--verbose")
      if flags.contains("--watch") {
        watch_build(
          dir,
          flags.contains("--release"),
          options.get("--target"),
          options.get("--output-dir"),
          no_cache=flags.contains("--no-cache"),
        )
      } else {
        build(
          dir,
          flags.contains("--release"),
          flags.contains("--dry-run"),
          options.get("--target"),
          output_directory=options.get("--output-dir"),
          no_cache=flags.contains("--no-cache"),
        )
      }
    }
    "prepublish" => prepublish(dir, options.get("--target"))
    "artifacts" =>
      collect_artifacts(dir, options.get("--from"), options.get("--output-dir"))
    "universalize" =>
      universalize(
        dir,
        x64_path=options.get("--x64"),
        arm64_path=options.get("--arm64"),
        output_path=options.get("--output"),
      )
    _ => fail("Unknown command")
  }
}
