///|
fn borrowed_type(
  value : ValueType,
  types : Array[TypeDefinition],
  seen : Array[String],
) -> Bool {
  match value {
    BufferViewType
    | EnvType
    | RawValueType
    | ObjectValueType
    | FunctionValueType
    | ArrayValueType
    | ExternalValueType => true
    OptionType(inner)
    | ArrayType(inner)
    | MapType(inner)
    | SetType(inner)
    | IteratorType(inner)
    | JsPromiseType(inner)
    | AsyncIteratorType(inner) => borrowed_type(inner, types, seen)
    EitherType(a, b) =>
      borrowed_type(a, types, seen) || borrowed_type(b, types, seen)
    TupleType(items) => items.any(item => borrowed_type(item, types, seen))
    CallbackType(params, ret, _) =>
      params.any(p => borrowed_type(p, types, seen)) ||
      borrowed_type(ret, types, seen)
    NamedType(name) if !seen.contains(name) => {
      for def in types {
        if def.name == name {
          let path = seen.copy()
          path.push(name)
          let fields = match def.shape {
            StructShape(fields) => fields
            EnumShape(variants) => variants.map(v => v.parameters).flatten()
          }
          return fields.any(p => borrowed_type(p.value_type, types, path))
        }
      }
      false
    }
    _ => false
  }
}

///|
fn async_adapter(
  item : ParsedExport,
  readers : Array[ValueType],
  writers : Array[ValueType],
  error_types~ : Array[TypeDefinition] = [],
  rt~ : String = "",
) -> String {
  let out = StringBuilder()
  let name = "napi_mbt_adapter_" + item.adapter_id()
  let params = ["env : \{rt}NapiEnv"]
  for i, _ in item.parameters {
    params.push("a\{i} : \{rt}NapiValue")
  }
  params.push("options : \{rt}NapiValue")
  out.write_string(
    "\n///|\n#export_name(\"\{name}\")\npub fn \{name}(\n  \{params.join(",\n  ")},\n) -> \{rt}NapiValue {\n  try {\n    let call = napi_async_call_new(env)\n    try {\n      call.listen(options)\n      if !call.promise.settled {\n",
  )
  let args = []
  for i, p in item.parameters {
    out.write_string(
      "        let p\{i} : \{p.value_type.moonbit_with(rt)} = \{convert_read_expr(p.value_type, "a\{i}", readers, rt, typed=false)}\n",
    )
    let arg = match p.label {
      Positional => "p\{i}"
      Labeled => "\{p.name}=p\{i}"
      OptionalLabeled => "\{p.name}?=p\{i}"
    }
    args.push(arg)
  }
  let resolved_err = match item.error_type {
    Some(en) => error_types.iter().find_first(e => e.name == en)
    None => None
  }
  let call_expr = "\{item.source_name}(\{args.join(", ")})"
  let write_expr = convert_write_expr(item.return_type, "result", writers, rt)
  if item.as_result {
    out.write_string(
      "        call.start(() => {\n          let outcome : Result[\{item.return_type.moonbit_with(rt)}, Error] = try {\n            Ok(\{call_expr})\n          } catch {\n            error => {\n              if call.promise.settled || napi_async_closing(env) { raise error }\n              match (error : Error) {\n                \{rt}NapiError::_ as err => raise err\n                err => Err(err)\n              }\n            }\n          }\n          if call.promise.settled || napi_async_closing(env) {\n            return \{rt}moonbit_dummy_napi_value()\n          }\n          match outcome {\n            Ok(result) => {\n              let value = \{write_expr}\n              \{batch_object_expr(rt, [("ok", "\{rt}set_Bool(env, true)"), ("value", "value")])}\n            }\n            Err(err_val) =>\n              match err_val {\n",
    )
    if resolved_err is Some(err_def) {
      let pat = suberror_catch_pattern(err_def)
      out.write_string(
        "                \{pat} => {\n                  let (_, data) = napi_mbt_suberror_\{err_def.name}(env, err)\n                  \{batch_object_expr(rt, [("ok", "\{rt}set_Bool(env, false)"), ("error", "data")])}\n                }\n",
      )
    }
    out.write_string(
      "                error => {\n                  let msg = \{rt}set_String(env, error.to_string())\n                  \{batch_object_expr(rt, [("ok", "\{rt}set_Bool(env, false)"), ("error", "msg")])}\n                }\n              }\n          }\n        })\n",
    )
  } else if resolved_err is Some(err_def) {
    let pat = suberror_catch_pattern(err_def)
    out.write_string(
      "        call.start(() => {\n          try {\n            let result : \{item.return_type.moonbit_with(rt)} = \{call_expr}\n            if call.promise.settled || napi_async_closing(env) { return \{rt}moonbit_dummy_napi_value() }\n            \{write_expr}\n          } catch {\n            \{pat} => {\n              if call.promise.settled || napi_async_closing(env) { raise err }\n              let (code, data) = napi_mbt_suberror_\{err_def.name}(env, err)\n              let js_err = Ref(\{rt}moonbit_dummy_napi_value())\n              \{rt}result_from_status(env, napi_mbt_make_structured_error(env, code, code, data, js_err), b\"Creating structured error\")\n              raise \{rt}NapiError::JavaScriptException(\{rt}NapiReference::new(env, js_err.val))\n            }\n            error => raise error\n          }\n        })\n",
    )
  } else {
    out.write_string(
      "        call.start(() => {\n          let result : \{item.return_type.moonbit_with(rt)} = \{call_expr}\n          if call.promise.settled || napi_async_closing(env) { return \{rt}moonbit_dummy_napi_value() }\n          \{write_expr}\n        })\n",
    )
  }
  out.write_string(
    "      }\n    } catch { error => call.reject(error) }\n    call.promise.promise\n  } catch { error => { \{rt}throw_napi_error(env, error); \{rt}moonbit_dummy_napi_value() } }\n}\n",
  )
  out.to_string()
}
