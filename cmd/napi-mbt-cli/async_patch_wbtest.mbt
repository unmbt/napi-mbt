///|
test "embedded async checksum uses stable FNV1a64" {
  assert_eq(adapter_checksum(""), "cbf29ce484222325")
  assert_eq(adapter_checksum("hello"), "a430d84680aabd0b")
}

///|
test "async package import overlay preserves existing imports and configuration" {
  let source = "import { \"mine/library\" @mine }\noptions(\"native-stub\": [\"mine.c\"])\n"
  assert_eq(
    append_package_import(
      source, "moonbitlang/async/napi_host", "napi_mbt_async",
    ),
    "import {\n  \"moonbitlang/async/napi_host\" @napi_mbt_async, \"mine/library\" @mine }\noptions(\"native-stub\": [\"mine.c\"])\n",
  )
  let tests = "import { \"mine/test\" } for \"test\"\n"
  assert_true(
    append_package_import(
      tests, "moonbitlang/async/napi_host", "napi_mbt_async",
    ).has_suffix(tests),
  )
}

///|
test "qualify_runtime_symbols qualifies runtime types and values without touching strings or comments" {
  let input = "// NapiEnv comment\nlet s = \"NapiEnv literal\"\nlet b = b\"NapiValue\"\nlet m =\n  #|NapiEnv multiline\n  $|NapiValue interp\nfn f(env:NapiEnv, x : @napi.NapiValue, y : Other::NapiError) -> Unit raise NapiError { raise napi_failure(1, Error, \"x\", \"y\") }\n"
  let output = qualify_runtime_symbols(input, "@napi.")
  assert_true(output.contains("// NapiEnv comment"))
  assert_true(output.contains("let s = \"NapiEnv literal\""))
  assert_true(output.contains("let b = b\"NapiValue\""))
  assert_true(output.contains("#|NapiEnv multiline"))
  assert_true(output.contains("$|NapiValue interp"))
  assert_true(
    output.contains(
      "fn f(env:@napi.NapiEnv, x : @napi.NapiValue, y : Other::NapiError) -> Unit raise @napi.NapiError { raise @napi.napi_failure(1, Error, \"x\", \"y\") }",
    ),
  )
}
