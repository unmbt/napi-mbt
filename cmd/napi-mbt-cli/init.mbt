///|
async fn initialize(
  directory : String,
  requested_name : String?,
  force : Bool,
  runtime~ : String = "package",
  out_dir~ : String = ".",
  source_dir~ : String = ".",
  with_release~ : Bool = false,
  no_ci~ : Bool = false,
  cjs~ : Bool = true,
  esm~ : Bool = true,
) -> Unit {
  if !["vendored", "package"].contains(runtime) {
    fail("Unknown runtime mode: \{runtime}")
  }
  if !cjs && !esm {
    fail("At least one of cjs and esm must be enabled")
  }
  let out_dir = parse_relative_dir(out_dir, "outDir", allow_dist=true)
  let source_dir = parse_relative_dir(source_dir, "sourceDir", allow_dist=false)
  let out_pref = out_prefix(out_dir)
  let src_pref = source_prefix(source_dir)
  mkdirp(directory, recursive=true)
  let dir = normalize_path(@fs.realpath(directory))
  let components = dir.split("/").to_array()
  let name = requested_name.unwrap_or(
    components[components.length() - 1].to_owned(),
  )
  if name.is_empty() || name.contains("\n") || name.contains("\r") {
    fail("Invalid package name")
  }
  let test_scripts = []
  if cjs {
    test_scripts.push("node test/smoke.cjs")
  }
  if esm {
    test_scripts.push("node test/smoke.mjs")
  }
  let primary_types = if cjs && esm {
    "index.d.ts"
  } else if cjs {
    "index.d.cts"
  } else {
    "index.d.mts"
  }
  let pkg_json : Map[String, Json] = {
    "name": Json(name),
    "version": "0.1.0",
    "main": Json(out_pref + (if cjs { "index.cjs" } else { "index.mjs" })),
    "types": Json(out_pref + primary_types),
    "scripts": { "test": Json(test_scripts.join(" && ")) },
    "engines": { "pnpm": ">=10" },
  }
  if esm {
    pkg_json["module"] = Json(out_pref + "index.mjs")
  }
  let files : Map[String, String] = Map([])
  if runtime == "vendored" {
    for asset_name, text in @assets.files() {
      if asset_name.has_prefix("template/") {
        files[src_pref + asset_name[9:].to_owned()] = text
      }
    }
  }
  files["package.json"] = Json(pkg_json).stringify(indent=2) + "\n"
  let config_fields : Map[String, Json] = {
    "$schema": "./.napi-mbt/schema.json",
    "napiVersion": 4,
    "builder": "auto",
    "targets": [
      "win32-x64-msvc", "darwin-arm64", "linux-x64-gnu", "linux-arm64-gnu",
    ],
    "features": [],
    "cjs": Json(cjs),
    "esm": Json(esm),
  }
  if runtime == "package" {
    config_fields["runtime"] = Json(runtime)
  }
  if out_dir != "." {
    config_fields["outDir"] = Json(out_dir)
  }
  if source_dir != "." {
    config_fields["sourceDir"] = Json(source_dir)
  }
  files["napi-mbt.json"] = Json(config_fields).stringify(indent=2) + "\n"
  if with_release {
    files["bump.config.json"] = (
        { "execute": "napi-mbt-cli build --release && pnpm test", "all": true } :
        Json).stringify(indent=2) +
      "\n"
  }
  let mod_source = if source_dir != "." {
    "\nsource = " + Json(source_dir).stringify() + "\n"
  } else {
    ""
  }
  let mod_imports = if runtime == "package" {
    "\nimport {\n  \"unmbt/napi-mbt@\{VERSION}\",\n}\n"
  } else {
    ""
  }
  files["moon.mod"] = "name = " +
    Json(name.replace_all(old="@", new="")).stringify() +
    "\n\nversion = \"0.1.0\"\n" +
    mod_source +
    "\npreferred_target = \"native\"\n\nsupported_targets = \"native\"\n" +
    mod_imports
  let moon_package = if runtime == "package" {
    "pkgtype(kind: \"foreign_library\")\n"
  } else {
    (
      #|import {
      #|  "moonbitlang/core/encoding/utf8",
      #|}
      #|
      #|pkgtype(kind: "foreign_library")
      #|
    )
  }
  files[src_pref + "moon.pkg"] = moon_package
  let lib_mbt =
    #|///|
    #|#export_name("mbt_add")
    #|pub fn add(a : Int32, b : Int32) -> Int32 {
    #|  a + b
    #|}
    #|
  files[src_pref + "lib.mbt"] = lib_mbt
  files[".gitignore"] = "_build/\n.mooncakes/\n.napi-mbt/\nartifacts/\nnode_modules/\n"
  if cjs {
    let cjs_spec = Json("../" + out_pref + "index.cjs").stringify()
    files["test/smoke.cjs"] = "const assert = require('assert');\nconst addon = require(\{cjs_spec});\nassert.strictEqual(addon.mbt_add(2, 3), 5);\nconsole.log('napi-mbt template smoke test passed');\n"
  }
  if esm {
    let esm_spec = Json("../" + out_pref + "index.mjs").stringify()
    files["test/smoke.mjs"] = "import assert from 'assert';\nimport addon, { mbt_add } from \{esm_spec};\nassert.strictEqual(mbt_add(2, 3), 5);\nassert.strictEqual(addon.mbt_add, mbt_add);\n"
  }
  if !no_ci {
    let workflow =
      #|name: build
      #|on: [push, pull_request]
      #|jobs:
      #|  build:
      #|    strategy:
      #|      matrix:
      #|        os: [ubuntu-24.04, macos-15, windows-2025]
      #|        node: ['22', '24', '26']
      #|    runs-on: ${{ matrix.os }}
      #|    steps:
      #|      - uses: actions/checkout@v4
      #|      - uses: hustcer/setup-moonbit@v1
      #|        with:
      #|          version: '1.0.0-rc1+3c0520448'
      #|          core-version: '1.0.0-rc1+3c0520448'
      #|      - run: moon install unmbt/napi-mbt/cmd/napi-mbt-cli
      #|      - name: Add Moon binaries to PATH (Unix)
      #|        if: runner.os != 'Windows'
      #|        shell: bash
      #|        run: echo "$HOME/.moon/bin" >> "$GITHUB_PATH"
      #|      - name: Add Moon binaries to PATH (Windows)
      #|        if: runner.os == 'Windows'
      #|        shell: pwsh
      #|        run: echo "$env:USERPROFILE\.moon\bin" >> $env:GITHUB_PATH
      #|      - run: napi-mbt-cli build --release
      #|      - uses: actions/setup-node@v4
      #|        with: { node-version: '${{ matrix.node }}' }
      #|      - uses: pnpm/action-setup@v4
      #|        with: { version: '>=10' }
      #|      - run: pnpm install --ignore-scripts
      #|      - run: pnpm test
      #|
    files[".github/workflows/build.yml"] = workflow
    if with_release {
      let release_workflow =
        #|name: Release
        #|on:
        #|  push:
        #|    tags: ['v*']
        #|jobs:
        #|  build:
        #|    strategy:
        #|      fail-fast: false
        #|      matrix:
        #|        include:
        #|          - os: ubuntu-24.04
        #|            target: linux-x64-gnu
        #|          - os: ubuntu-24.04-arm
        #|            target: linux-arm64-gnu
        #|          - os: macos-15
        #|            target: darwin-arm64
        #|          - os: windows-2025
        #|            target: win32-x64-msvc
        #|    runs-on: ${{ matrix.os }}
        #|    steps:
        #|      - uses: actions/checkout@v4
        #|      - uses: hustcer/setup-moonbit@v1
        #|        with:
        #|          version: '1.0.0-rc1+3c0520448'
        #|          core-version: '1.0.0-rc1+3c0520448'
        #|      - run: moon install unmbt/napi-mbt/cmd/napi-mbt-cli
        #|      - name: Add Moon binaries to PATH (Unix)
        #|        if: runner.os != 'Windows'
        #|        shell: bash
        #|        run: echo "$HOME/.moon/bin" >> "$GITHUB_PATH"
        #|      - name: Add Moon binaries to PATH (Windows)
        #|        if: runner.os == 'Windows'
        #|        shell: pwsh
        #|        run: echo "$env:USERPROFILE\.moon\bin" >> $env:GITHUB_PATH
        #|      - run: napi-mbt-cli build --release --target ${{ matrix.target }}
        #|      - uses: actions/upload-artifact@v4
        #|        with:
        #|          name: artifacts-${{ matrix.target }}
        #|          path: artifacts/${{ matrix.target }}/napi_mbt.node
        #|  publish:
        #|    needs: [build]
        #|    runs-on: ubuntu-24.04
        #|    permissions:
        #|      contents: read
        #|      id-token: write
        #|    steps:
        #|      - uses: actions/checkout@v4
        #|      - uses: actions/download-artifact@v4
        #|        with:
        #|          pattern: artifacts-*
        #|          path: downloaded-artifacts
        #|      - uses: hustcer/setup-moonbit@v1
        #|        with:
        #|          version: '1.0.0-rc1+3c0520448'
        #|          core-version: '1.0.0-rc1+3c0520448'
        #|      - run: moon install unmbt/napi-mbt/cmd/napi-mbt-cli
        #|      - shell: bash
        #|        run: echo "$HOME/.moon/bin" >> "$GITHUB_PATH"
        #|      - run: napi-mbt-cli artifacts --from downloaded-artifacts
        #|      - run: napi-mbt-cli prepublish
        #|      - uses: actions/setup-node@v4
        #|        with:
        #|          node-version: '24'
        #|          registry-url: 'https://registry.npmjs.org'
        #|      - run: |
        #|          for dir in npm/*; do
        #|            (cd "$dir" && npm publish --provenance --access public)
        #|          done
        #|          npm publish --provenance --access public
        #|        env:
        #|          NODE_AUTH_TOKEN: ${{ secrets.NPM_TOKEN }}
        #|
      files[".github/workflows/release.yml"] = release_workflow
    }
  }
  if !force {
    let names = files.keys().to_array()
    names.append([".napi-mbt/manifest.json", ".napi-mbt/schema.json"])
    if cjs && esm {
      names.push(out_pref + "index.d.ts")
    }
    if cjs {
      names.append([out_pref + "index.cjs", out_pref + "index.d.cts"])
    }
    if esm {
      names.append([out_pref + "index.mjs", out_pref + "index.d.mts"])
    }
    for name in names {
      if @fs.exists(join_path(dir, name)) {
        fail("Refusing to overwrite \{name}; use --force")
      }
      let parts = name.split("/").to_array()
      for count in 1..<parts.length() {
        let parent = join_path(
          dir,
          parts[:count].map(p => p.to_owned()).join("/"),
        )
        if @fs.exists(parent) && @fs.kind(parent) != Directory {
          fail("Not a directory: \{parent}")
        }
      }
    }
  }
  for name, text in files {
    let path = join_path(dir, name)
    if parent_dir(path) is Some(parent) {
      mkdirp(parent, recursive=true)
    }
    write_text_file(path, text)
  }
  ignore(generate(dir, false))
  println("[napi-mbt] initialized \{dir}")
  println("[napi-mbt] next: napi-mbt-cli build --release && pnpm test")
}
