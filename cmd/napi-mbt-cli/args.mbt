///|
fn cli_command() -> @argparse.Command {
  let directory = @argparse.PositionArg(
    "directory",
    about="Project directory",
    default_values=["."],
    num_args=ValueRange(lower=0, upper=1),
  )
  let target = @argparse.OptionArg(
    "target",
    long="target",
    about="Build target",
  )
  Command(
    "napi-mbt-cli",
    version=VERSION,
    about="Generate and build MoonBit Node-API addons",
    arg_required_else_help=true,
    subcommand_required=true,
    subcommands=[
      Command(
        "init",
        about="Create the official addon template",
        positionals=[directory],
        options=[
          OptionArg("name", long="name", about="Package name"),
          OptionArg(
            "runtime",
            long="runtime",
            about="Runtime mode (package or vendored; default: package)",
          ),
          OptionArg(
            "out-dir",
            long="out-dir",
            about="Directory for generated JS/TS loaders and declarations",
          ),
          OptionArg(
            "source-dir",
            long="source-dir",
            about="MoonBit source directory (default: .)",
          ),
        ],
        flags=[
          FlagArg("force", long="force", about="Overwrite existing files"),
          FlagArg(
            "with-release",
            long="with-release",
            about="Generate bump.config.json for bumpp release automation",
          ),
          FlagArg(
            "no-ci",
            long="no-ci",
            about="Skip generating .github/workflows/build.yml",
          ),
          FlagArg(
            "cjs-only",
            long="cjs-only",
            about="Generate CommonJS loader only",
          ),
          FlagArg("esm-only", long="esm-only", about="Generate ESM loader only"),
        ],
      ),
      Command(
        "generate",
        about="Generate bindings and loaders",
        positionals=[directory],
        flags=[
          FlagArg(
            "check",
            long="check",
            about="Check generated files without writing",
          ),
          FlagArg(
            "emit-glue",
            long="emit-glue",
            about="Also emit napi_exports.mbt and napi_glue.c under .napi-mbt/generated/ for inspection",
          ),
        ],
      ),
      Command(
        "build",
        about="Build the native addon",
        positionals=[directory],
        options=[
          target,
          OptionArg(
            "output-dir",
            long="output-dir",
            about="Artifact directory (relative to project, or absolute)",
          ),
        ],
        flags=[
          FlagArg("release", long="release", about="Release build"),
          FlagArg("dry-run", long="dry-run", about="Show build commands"),
          FlagArg(
            "no-cache",
            long="no-cache",
            about="Build in a disposable workspace",
          ),
          FlagArg(
            "watch",
            long="watch",
            about="Rebuild when project inputs change",
          ),
          FlagArg(
            "verbose",
            long="verbose",
            about="Print commands, compiler output and stage timings",
          ),
        ],
      ),
      Command(
        "clean",
        about="Remove this project's persistent build cache",
        positionals=[directory],
        flags=[FlagArg("cache", long="cache", about="Remove cached workspaces")],
      ),
      Command(
        "doctor",
        about="Check the native compiler, linker and platform SDK",
        positionals=[directory],
        flags=[
          FlagArg(
            "json",
            long="json",
            about="Print machine-readable diagnostics",
          ),
        ],
      ),
      Command(
        "prepublish",
        about="Prepare platform npm packages",
        positionals=[directory],
        options=[target],
      ),
      Command(
        "universalize",
        about="Combine darwin-x64 and darwin-arm64 addons into darwin-universal",
        positionals=[directory],
        options=[
          OptionArg("x64", long="x64", about="Path to darwin-x64 addon"),
          OptionArg("arm64", long="arm64", about="Path to darwin-arm64 addon"),
          OptionArg(
            "output",
            long="output",
            about="Path for darwin-universal addon",
          ),
        ],
      ),
      Command(
        "artifacts",
        about="Collect and validate downloaded CI .node artifacts into artifacts/<target>/",
        positionals=[directory],
        options=[
          OptionArg(
            "from",
            long="from",
            about="Directory containing downloaded CI artifacts (default: artifacts)",
          ),
          OptionArg(
            "output-dir",
            long="output-dir",
            about="Destination artifact directory (default: artifacts)",
          ),
        ],
      ),
      Command("targets", about="List supported targets"),
    ],
  )
}

///|
fn parse_cli(argv : Array[String]) -> Array[String] raise {
  let matches = cli_command().parse(argv~)
  guard matches.subcommand is Some((command, values)) else {
    fail("A subcommand is required")
  }
  let normalized = [command]
  if command == "targets" {
    return normalized
  }
  normalized.push(values.values.get("directory").unwrap()[0])
  for
    option in [
      "name", "target", "output-dir", "runtime", "out-dir", "source-dir", "x64",
      "arm64", "output", "from",
    ] {
    if values.values.get(option) is Some([value, ..]) {
      normalized.push("--" + option)
      normalized.push(value)
    }
  }
  for
    flag in [
      "force", "with-release", "no-ci", "cjs-only", "esm-only", "check", "emit-glue",
      "release", "dry-run", "json", "watch", "verbose", "cache", "no-cache",
    ] {
    if values.flags.get(flag) == Some(true) {
      normalized.push("--" + flag)
    }
  }
  if normalized.contains("--cjs-only") && normalized.contains("--esm-only") {
    fail("--cjs-only cannot be combined with --esm-only")
  }
  if normalized.contains("--watch") && normalized.contains("--dry-run") {
    fail("--watch cannot be combined with --dry-run")
  }
  if command == "clean" && !normalized.contains("--cache") {
    fail("clean requires --cache")
  }
  normalized
}
