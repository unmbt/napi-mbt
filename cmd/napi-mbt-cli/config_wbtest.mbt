///|
test "configuration rejects silent mistakes and invalid feature levels" {
  for
    value in (
      [
        { "generator": "moonbit" },
        { "unknown": true },
        { "cjs": "false" },
        { "cjs": false, "esm": false },
        { "napiVersion": 4.5 },
        { "napiVersion": 11 },
        { "builder": "unknown" },
        { "targets": ["linux-riscv64-musl"] },
        { "targets": ["darwin-arm64", "darwin-arm64"] },
        { "features": ["promise", "promise"] },
        { "features": ["unknown"] },
        { "features": ["bigint"] },
        { "features": ["buffer"], "napiVersion": 6 },
        { "classes": {} },
        { "classes": [{}] },
        {
          "classes": [
            {
              "name": "C",
              "type": "C",
              "constructor": "C::new",
              "unknown": true,
            },
          ],
        },
        {
          "classes": [
            {
              "name": "C",
              "type": "C",
              "constructor": "C::new",
              "methods": { "f": "" },
            },
          ],
        },
        {
          "classes": [
            {
              "name": "C",
              "type": "C",
              "constructor": "C::new",
              "properties": { "x": {} },
            },
          ],
        },
        {
          "classes": [
            {
              "name": "C",
              "type": "C",
              "constructor": "C::new",
              "properties": { "x": { "get": "", "set": "C::set" } },
            },
          ],
        },
        {
          "classes": [
            {
              "name": "C",
              "type": "C",
              "constructor": "C::new",
              "properties": { "x": { "typo": "C::get" } },
            },
          ],
        },
        {
          "classes": [{ "name": "C", "type": "C", "constructor": "C::new" }],
          "napiVersion": 2,
        },
        { "features": ["callback"], "napiVersion": 2 },
        { "features": ["async"], "napiVersion": 7 },
        { "nativeTasks": { "compute": "my_task" } },
        { "nativeTasks": { "compute": "my_task" }, "napiVersion": 7 },
        { "nativeTasks": [], "napiVersion": 8 },
        { "nativeTasks": { "compute": 1 }, "napiVersion": 8 },
        { "nativeTasks": { "compute": "x;evil" }, "napiVersion": 8 },
        { "nativeTasks": { "napi_mbt_reserved": "x" }, "napiVersion": 8 },
        { "workerTasks": ["work"] },
        { "workerTasks": ["work", "work"], "napiVersion": 8 },
        { "workerPool": { "size": 0 } },
        { "workerPool": { "maxQueue": -1 } },
        { "workerPool": { "idleTimeoutMs": 0 } },
        { "workerPool": { "size": 1.5 } },
        { "workerPool": { "unknown": 1 } },
      ] : Array[Json]) {
    try parse_config(value) catch {
      _ => ()
    } noraise {
      _ => fail("Expected rejected config: " + value.stringify())
    }
  }
  let default = parse_config({})
  assert_eq(default.napi_version, 4)
  assert_true(default.cjs && default.esm)
  assert_true(!parse_config({ "cjs": false }).cjs)
  assert_true(!parse_config({ "esm": false }).esm)
  assert_eq(
    parse_config({ "features": ["buffer"], "napiVersion": 7 }).napi_version,
    7,
  )
}

///|
test "Node engines follow NAPI and module requirements" {
  assert_eq(node_engine(4, false), ">=10.16.0 <11 || >=11.8.0 <12 || >=12.0.0")
  assert_eq(node_engine(4, true), ">=12.20.0 <13 || >=14.13.1")
  assert_eq(
    node_engine(8, true),
    ">=12.22.0 <13 || >=14.17.0 <15 || >=15.12.0 <16 || >=16.0.0",
  )
  assert_eq(node_engine(10, false), ">=22.14.0 <23 || >=23.6.0")
  assert_eq(node_engine(8, true, streams=true), ">=18.0.0")
  assert_eq(node_engine(10, true, streams=true), ">=22.14.0 <23 || >=23.6.0")
}

///|
test "metadata preserves custom fields subpaths engines and files" {
  let original : Json = {
    "name": "test",
    "custom": true,
    "files": ["custom.txt", "index.cjs"],
    "engines": { "npm": ">=10" },
    "exports": { "./custom": "./custom.txt" },
  }
  let updated = package_metadata(
    object(original),
    parse_config({ "cjs": false }),
  )
  assert_true(
    updated
    is {
      "custom": true,
      "types": "index.d.mts",
      "engines": { "npm": ">=10", .. },
      "exports": {
        "./custom": "./custom.txt",
        ".": {
          "import": { "types": "./index.d.mts", "default": "./index.mjs", .. },
          "require"? : None,
          ..
        },
        ..
      },
      ..
    },
  )
  let files = strings(object(updated), "files")
  assert_true(
    files.contains("custom.txt") &&
    files.contains("index.d.mts") &&
    files.contains("index.mjs") &&
    !files.contains("index.d.ts") &&
    !files.contains("index.cjs") &&
    !files.contains("napi_manifest.json"),
  )
  let dist_pkg = package_metadata(
    object({ "name": "test" }),
    parse_config({ "outDir": "dist" }),
    include_manifest=true,
  )
  assert_true(
    dist_pkg
    is {
      "main": "dist/index.cjs",
      "module": "dist/index.mjs",
      "types": "dist/index.d.ts",
      "exports": {
        ".": {
          "require": {
            "types": "./dist/index.d.cts",
            "default": "./dist/index.cjs",
            ..
          },
          "import": {
            "types": "./dist/index.d.mts",
            "default": "./dist/index.mjs",
            ..
          },
          "default": "./dist/index.cjs",
          ..
        },
        ..
      },
      ..
    },
  )
  let dist_files = strings(object(dist_pkg), "files")
  assert_true(
    dist_files.contains("dist/index.cjs") &&
    dist_files.contains("dist/index.mjs") &&
    dist_files.contains("dist/index.d.ts") &&
    dist_files.contains("dist/index.d.cts") &&
    dist_files.contains("dist/index.d.mts") &&
    dist_files.contains("napi_manifest.json"),
  )
  // Switching outDir from dist back to root removes stale dist/* entries.
  let switched = package_metadata(object(dist_pkg), parse_config({}))
  let switched_files = strings(object(switched), "files")
  assert_true(
    switched_files.contains("index.cjs") &&
    !switched_files.contains("dist/index.cjs") &&
    !switched_files.contains("dist/index.mjs") &&
    !switched_files.contains("dist/index.d.ts"),
  )
}

///|
test "outDir and sourceDir validation rejects unsafe paths" {
  for
    value in (
      [
        { "outDir": "" },
        { "outDir": "../escape" },
        { "outDir": "/abs" },
        { "outDir": "C:/abs" },
        { "outDir": ".napi-mbt" },
        { "outDir": "artifacts/sub" },
        { "outDir": "licenses" },
        { "outDir": ".github" },
        { "outDir": "docs" },
        { "outDir": "out/.git" },
        { "outDir": "out/licenses" },
        { "outDir": "dist/docs" },
        { "outDir": "a//b" },
        { "sourceDir": "" },
        { "sourceDir": "../escape" },
        { "sourceDir": "dist" },
        { "sourceDir": "src/dist" },
        { "sourceDir": "src/packages" },
        { "sourceDir": "src/.git" },
        { "sourceDir": ".mooncakes/foo" },
      ] : Array[Json]) {
    try parse_config(value) catch {
      _ => ()
    } noraise {
      _ => fail("Expected rejected path config: " + value.stringify())
    }
  }
  assert_eq(parse_config({ "outDir": "./dist/" }).out_dir, "dist")
  assert_eq(parse_config({ "outDir": "dist/js" }).out_dir, "dist/js")
  assert_eq(parse_config({ "sourceDir": "./src/" }).source_dir, "src")
  assert_eq(parse_config({}).out_dir, ".")
  assert_eq(parse_config({}).source_dir, ".")
  assert_eq(parent_dir("C:/addon"), None)
  assert_eq(parent_dir("C:/addon/sub"), Some("C:/addon"))
}

///|
test "config schema covers all supported features and matches root schema file" {
  let schema = config_schema()
  guard schema
    is {
      "properties": {
        "features": { "items": { "enum": Array(schema_features), .. }, .. },
        "targets": { "items": { "enum": Array(schema_targets), .. }, .. },
        ..
      },
      ..
    } else {
    fail("Schema missing features or targets enum")
  }
  let feature_names = schema_features.map(v => {
    guard v is String(s) else { fail("Feature name must be string") }
    s
  })
  for
    name in [
      "date", "set", "iterator", "symbol", "promise", "bigint", "buffer", "async",
      "streams", "typed_tsfn",
    ] {
    assert_true(
      feature_names.contains(name),
      msg="Missing feature in schema: \{name}",
    )
    ignore(feature_version(name))
  }
  let target_names = schema_targets.map(v => {
    guard v is String(s) else { fail("Target name must be string") }
    s
  })
  assert_true(target_names.contains("win32-arm64-msvc"))
  assert_eq(
    detect_artifact_target("artifacts-win32-x64-msvc/napi_mbt.node"),
    Some("win32-x64-msvc"),
  )
  assert_eq(
    detect_artifact_target("win32-arm64-msvc/napi_mbt.node"),
    Some("win32-arm64-msvc"),
  )
  assert_eq(
    detect_artifact_target("napi_mbt.linux-x64-gnu.node"),
    Some("linux-x64-gnu"),
  )
  // Leaf filename takes precedence over parent directory name
  assert_eq(
    detect_artifact_target("darwin-x64/napi_mbt.darwin-arm64.node"),
    Some("darwin-arm64"),
  )
  // Ambiguous ancestor directories fail
  assert_true(
    try {
      ignore(detect_artifact_target("darwin-x64/darwin-arm64/napi_mbt.node"))
      false
    } catch {
      _ => true
    },
  )
  // Byte-swapped FAT_CIGAM magic must be rejected for darwin-universal
  let bad_fat = Bytes::makei(64, i => {
    match i {
      0 => b'\xbe'
      1 => b'\xba'
      2 => b'\xfe'
      3 => b'\xca'
      _ => b'\x00'
    }
  })
  assert_true(
    try {
      validate_artifact(bad_fat, "darwin-universal")
      false
    } catch {
      _ => true
    },
  )
  assert_eq(detect_artifact_target("unknown/file.node"), None)
}

///|
test "lstat_kind, file_stat, and StatIndex prune handle regular, missing, and stale entries" {
  assert_eq(lstat_kind("moon.pkg"), Some(Regular))
  assert_eq(lstat_kind("."), Some(Directory))
  assert_eq(lstat_kind("definitely-does-not-exist-napi-mbt-99999"), None)
  let st = file_stat("moon.pkg")
  assert_true(st is Some(_))
  guard st is Some(info) else { fail("expected FileStat") }
  assert_true(info.size > 0L)
  assert_true(!info.ino.is_empty())
  let idx : StatIndex = {
    entries: Map([
      ("keep.mbt", { stat: info, digest: "1:a", }),
      ("removed.mbt", { stat: info, digest: "2:b", }),
    ]),
    now_sec: wall_time_sec(),
    dirty: false,
  }
  idx.prune(Map([("keep.mbt", Json("1:a"))]))
  assert_true(idx.dirty)
  assert_true(idx.entries.contains("keep.mbt"))
  assert_true(!idx.entries.contains("removed.mbt"))
}
