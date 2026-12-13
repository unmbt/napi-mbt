///|
test "CST type parser preserves types ending in raise and named error annotations" {
  let source =
    #|pub(all) struct Appraise { score : Int }
    #|pub(all) suberror CustomError { Failed(reason~ : String) }
    #|/// @napi
    #|pub fn evaluate_item(cb : () -> Appraise raise) -> Appraise raise CustomError {
    #|  cb() catch { _ => raise CustomError::Failed(reason="boom") }
    #|}
  let parsed = @generator.parse_source(source, "cst.mbt")
  assert_eq(parsed.exports.length(), 1)
  assert_eq(parsed.exports[0].export_name, "evaluateItem")
  assert_true(
    parsed.exports[0].parameters[0].value_type
    is CallbackType([], NamedType("Appraise"), true),
  )
  assert_true(parsed.exports[0].return_type is NamedType("Appraise"))
  assert_eq(parsed.exports[0].error_type, Some("CustomError"))
  assert_eq(parsed.error_types.length(), 1)
  let dts = rendered(parsed, "index.d.ts")
  assert_true(
    dts.contains(
      "export type CustomErrorData = { tag: \"Failed\"; reason: string };",
    ),
  )
  assert_true(
    dts.contains(
      "export function isCustomError(err: unknown): err is Error & { code: string; data: CustomErrorData };",
    ),
  )
  let cjs = rendered(parsed, "index.cjs")
  assert_true(cjs.contains("addon.isCustomError = function isCustomError"))
  let exports_mbt = rendered(parsed, "napi_exports.mbt")
  assert_true(
    exports_mbt.contains("napi_field_get_static(env, value, b\"score\", true)"),
  )
  assert_true(
    exports_mbt.contains("napi_object_from_fields(env, [b\"score\"], [f0])"),
  )
  assert_true(exports_mbt.contains("CustomError::_ as err"))
}

///|
test "review regressions: single-constructor suberror, validation guards, attributed const, hidden namespace" {
  // Single-constructor suberror with payload
  let single_src =
    #|pub(all) suberror SimpleErr String
    #|/// @napi
    #|pub fn fail_simple() -> Unit raise SimpleErr { raise SimpleErr("bad") }
  let single = @generator.parse_source(single_src, "single_err.mbt")
  let single_mbt = rendered(single, "napi_exports.mbt")
  assert_true(single_mbt.contains("SimpleErr(_) as err =>"))
  assert_true(single_mbt.contains("SimpleErr(p0) =>"))
  assert_true(!single_mbt.contains("SimpleErr::SimpleErr("))
  assert_true(single_mbt.contains("b\"SimpleErr::SimpleErr\""))
  let single_dts = rendered(single, "index.d.ts")
  assert_true(
    single_dts.contains(
      "export type SimpleErrData = { tag: \"SimpleErr\"; args: [string] };",
    ),
  )

  // Attributed pub const
  let attr_const_src =
    #|/// @napi const
    #|#deprecated("use V2")
    #|pub const OLD_VER : Int = 1
  let attr_const = @generator.parse_source(attr_const_src, "attr_const.mbt")
  assert_eq(attr_const.constants.length(), 1)
  assert_eq(attr_const.constants[0].export_name, "OLD_VER")

  // Namespace whose only member has skip_typescript must not appear in $napiAddon
  let hidden_ns_src =
    #|/// @napi
    #|/// @napi namespace("hidden")
    #|/// @napi skip_typescript
    #|pub fn secret() -> Int { 1 }
  let hidden_ns = @generator.parse_source(hidden_ns_src, "hidden_ns.mbt")
  let hidden_dmts = rendered(hidden_ns, "index.d.mts")
  assert_true(!hidden_dmts.contains("hidden: typeof hidden"))

  // Reject named error on callback parameter
  let bad_cb =
    #|pub(all) suberror MyErr { Boom }
    #|/// @napi
    #|pub fn run_cb(cb : () -> Int raise MyErr) -> Int { ignore(cb); 0 }
  assert_true(
    try {
      ignore(@generator.parse_source(bad_cb, "bad_cb.mbt"))
      false
    } catch {
      _ => true
    },
  )

  // Reject async callback type
  let async_cb =
    #|/// @napi
    #|pub fn run_async_cb(cb : async (Int) -> Int) -> Int { ignore(cb); 0 }
  assert_true(
    try {
      ignore(@generator.parse_source(async_cb, "async_cb.mbt"))
      false
    } catch {
      _ => true
    },
  )

  // Reject number_enum on suberror
  let num_err =
    #|/// @napi number_enum
    #|pub(all) suberror NumErr { A; B }
    #|/// @napi
    #|pub fn fail_num() -> Unit raise NumErr { raise NumErr::A }
  assert_true(
    try {
      ignore(@generator.parse_source(num_err, "num_err.mbt"))
      false
    } catch {
      _ => true
    },
  )

  // Reject raising finalizer
  let bad_fin =
    #|/// @napi class("Res")
    #|pub struct Res { x : Int }
    #|/// @napi finalize
    #|pub fn Res::drop_it(self : Self) -> Unit raise { ignore(self) }
  assert_true(
    try {
      ignore(@generator.parse_source(bad_fin, "bad_fin.mbt"))
      false
    } catch {
      _ => true
    },
  )

  // Reject is<Err> guard collision with top-level export
  let guard_clash =
    #|pub(all) suberror ClashErr { A }
    #|/// @napi
    #|pub fn fail_clash() -> Unit raise ClashErr { raise ClashErr::A }
    #|/// @napi fn("isClashErr")
    #|pub fn custom_guard() -> Bool { false }
  let clash_parsed = @generator.parse_source(guard_clash, "clash.mbt")
  assert_true(
    try {
      ignore(
        @generator.render(clash_parsed, "fixture", 8, package_version="0.1.0"),
      )
      false
    } catch {
      _ => true
    },
  )

  // Reject @napi result on class constructor/getter/setter, tag("args"), duplicate variant fields, arg on flat
  for
    bad_member in [
      "/// @napi class(\"Box\")\npub struct Box { v : Int }\n/// @napi constructor\n/// @napi result\npub fn Box::new(v : Int) -> Box { { v } }",
      "/// @napi class(\"Box\")\npub struct Box { v : Int }\n/// @napi getter\n/// @napi result\npub fn Box::get_v(self : Self) -> Int { self.v }",
      "/// @napi class(\"Box\")\npub struct Box { mut v : Int }\n/// @napi setter\n/// @napi result\npub fn Box::set_v(self : Self, v : Int) -> Unit { self.v = v }",
      "/// @napi tag(\"args\")\npub(all) enum PosEnum { A(Int) }\n/// @napi\npub fn echo_pos(x : PosEnum) -> PosEnum { x }",
      "/// @napi rename_all(\"camelCase\")\npub(all) enum DupEnum { A(foo_bar~ : Int, fooBar~ : Int) }\n/// @napi\npub fn echo_dup(x : DupEnum) -> DupEnum { x }",
      "/// @napi flat(\"bad\")\npub(all) enum BadFlat { A(x~ : Int) }\n/// @napi\npub fn echo_flat(x : BadFlat) -> BadFlat { x }",
    ] {
    assert_true(
      try {
        ignore(@generator.parse_source(bad_member, "bad.mbt"))
        false
      } catch {
        _ => true
      },
    )
  }

  // Async @napi result checks closing/settled before N-API calls
  let async_res_src =
    #|pub(all) suberror AsyncErr { Failed }
    #|/// @napi
    #|/// @napi result
    #|pub async fn run_checked() -> Int raise AsyncErr { 1 }
  let async_res = @generator.parse_source(async_res_src, "async_res.mbt")
  let async_files = @generator.render(
    async_res,
    "fixture",
    8,
    package_version="0.1.0",
  )
  let async_res_mbt = async_files
    .iter()
    .find_first(pair => pair.0 == "napi_exports.mbt")
    .unwrap().1
  assert_true(
    async_res_mbt.contains("if call.promise.settled || napi_async_closing(env)"),
  )

  // Namespaced class emits namespace-qualified TS type (math.ScopedHandle) outside its namespace
  let ns_class_src =
    #|/// @napi class("ScopedHandle")
    #|/// @napi namespace("math")
    #|pub struct ScopedHandle { v : Int }
    #|/// @napi static
    #|pub fn ScopedHandle::make(v : Int) -> Self { { v } }
    #|/// @napi
    #|pub fn unwrap_handle(h : ScopedHandle) -> ScopedHandle { h }
  let ns_class = @generator.parse_source(ns_class_src, "ns_class.mbt")
  let ns_class_dts = rendered(ns_class, "index.d.ts")
  assert_true(
    ns_class_dts.contains(
      "export function unwrapHandle(h: math.ScopedHandle): math.ScopedHandle;",
    ),
  )

  // JSON-configured class constructor with @napi result must be rejected
  let json_class_res_src =
    #|pub struct JsonBox { v : Int }
    #|/// @napi result
    #|pub fn JsonBox::new(v : Int) -> JsonBox { { v } }
  let json_cls : @generator.ClassConfig = {
    name: "JsonBox",
    type_name: "JsonBox",
    construct: Some("JsonBox::new"),
    finalizer: None,
    methods: [],
    static_methods: [],
    properties: [],
    ns: None,
    skip_typescript: false,
  }
  assert_true(
    try {
      ignore(
        @generator.parse_sources([("json_box.mbt", json_class_res_src)], classes=[
          json_cls,
        ]),
      )
      false
    } catch {
      _ => true
    },
  )
}

///|
test "bare self, Self type, factory-only class, finalize and rename_all camelCase" {
  let source =
    #|/// @napi class("Handle")
    #|/// @napi rename_all("camelCase")
    #|pub struct Handle { mut count : Int }
    #|/// @napi static
    #|pub fn Handle::from_seed(seed : Int) -> Self { { count: seed } }
    #|/// @napi method
    #|pub fn Handle::bump_by(self, delta : Int) -> Int { self.count += delta; self.count }
    #|/// @napi method
    #|pub fn Handle::clone_handle(self : Self) -> Self { { count: self.count } }
    #|/// @napi finalize
    #|pub fn Handle::cleanup(self) -> Unit { ignore(self) }
  let parsed = @generator.parse_source(source, "factory_class.mbt")
  assert_eq(parsed.classes.length(), 1)
  assert_true(parsed.classes[0].construct is None)
  assert_true(parsed.classes[0].finalizer is Some(_))
  let dts = rendered(parsed, "index.d.ts")
  assert_true(dts.contains("private constructor();"))
  assert_true(dts.contains("[Symbol.dispose](): void;"))
  assert_true(dts.contains("static fromSeed(seed: number): Handle;"))
  assert_true(dts.contains("bumpBy(delta: number): number;"))
  assert_true(dts.contains("cloneHandle(): Handle;"))
  let glue = rendered(parsed, "napi_glue.c")
  assert_true(glue.contains("Class Handle has no public constructor"))
  assert_true(glue.contains("napi_mbt_construct_pending_finalized"))
  assert_true(glue.contains("Symbol"))
  let exports_mbt = rendered(parsed, "napi_exports.mbt")
  assert_true(exports_mbt.contains("napi_mbt_class_finalize_0"))
}

///|
test "constants, namespaces, TS escape hatches, flat enums, number_enum and result wrapper" {
  let source =
    #|/// @napi const
    #|/// @napi namespace("math")
    #|pub const MAX_LIMIT : Int = 100
    #|/// @napi rename_all("camelCase")
    #|pub(all) struct Config {
    #|  max_retries : Int
    #|  /// @napi js_name("customKey")
    #|  /// @napi ts_type("`prefix_${string}`")
    #|  raw_key : String
    #|}
    #|/// @napi tag("type")
    #|/// @napi rename_all("camelCase")
    #|pub(all) enum Action {
    #|  Idle
    #|  MoveTo(target_x~ : Int, target_y~ : Int)
    #|}
    #|/// @napi number_enum
    #|pub(all) enum Level {
    #|  Low
    #|  High
    #|}
    #|pub(all) suberror MathErr { DivZero }
    #|/// @napi fn("safeDiv")
    #|/// @napi namespace("math")
    #|/// @napi result
    #|pub fn safe_div(a : Int, b : Int) -> Int raise MathErr {
    #|  if b == 0 { raise MathErr::DivZero }
    #|  a / b
    #|}
    #|/// @napi
    #|/// @napi ts_args_type("raw: unknown")
    #|/// @napi ts_return_type("boolean")
    #|pub fn inspect_cfg(cfg : Config, action : Action, level : Level) -> Bool {
    #|  ignore((cfg, action, level)); true
    #|}
    #|/// @napi
    #|/// @napi skip_typescript
    #|pub fn hidden_helper() -> Int { 1 }
  let parsed = @generator.parse_source(source, "features.mbt")
  assert_eq(parsed.constants.length(), 1)
  assert_eq(parsed.exports.length(), 3)
  let dts = rendered(parsed, "index.d.ts")
  assert_true(dts.contains("maxRetries: number;"))
  assert_true(dts.contains("customKey: `prefix_${string}`;"))
  assert_true(
    dts.contains(
      "export type Action = { type: \"Idle\" } | { type: \"MoveTo\"; targetX: number; targetY: number };",
    ),
  )
  assert_true(dts.contains("export type Level = 0 | 1;"))
  assert_true(dts.contains("export namespace math {"))
  assert_true(dts.contains("  const MAX_LIMIT: number;"))
  assert_true(
    dts.contains(
      "  function safeDiv(a: number, b: number): ({ ok: true; value: number } | { ok: false; error: MathErrData });",
    ),
  )
  assert_true(
    dts.contains("export function inspectCfg(raw: unknown): boolean;"),
  )
  assert_true(!dts.contains("hiddenHelper"))
  let glue = rendered(parsed, "napi_glue.c")
  assert_true(glue.contains("napi_value ns_math;"))
  assert_true(glue.contains("napi_mbt_const_0(env)"))
  let mjs = rendered(parsed, "index.mjs")
  assert_true(mjs.contains("export const math = $napiAddon.math;"))
}
