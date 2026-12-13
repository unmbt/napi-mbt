///|
fn class_callbacks(classes : Array[ParsedClass]) -> String {
  let out = StringBuilder()
  if !classes.is_empty() {
    out.write_string(
      "\nextern int napi_mbt_save_constructor(napi_env, napi_value, int);\nextern int napi_mbt_construct_pending(napi_env, napi_value, int, bool *);\n",
    )
    if classes.any(c => c.finalizer is Some(_)) {
      out.write_string(
        "extern int napi_mbt_class_wrap_finalized(napi_env, napi_value, void *, int, void (*)(void *));\nextern int napi_mbt_construct_pending_finalized(napi_env, napi_value, int, void (*)(void *), bool *);\n",
      )
    }
  }
  for cls in classes {
    // Each concrete MoonBit pointer type needs its own external declaration.
    // Reusing a symbol causes the compiler to choose one class's C prototype.
    out.write_string(
      "extern void *napi_mbt_class_payload(void *);\nextern int napi_mbt_class_create(napi_env, void *, int, napi_value *);\nextern int napi_mbt_class_wrap(napi_env, napi_value, void *, int);\n" +
      "void *napi_mbt_class_payload_\{cls.id}(void *handle) { return napi_mbt_class_payload(handle); }\n" +
      "int napi_mbt_class_create_\{cls.id}(napi_env env, void *value, int type, napi_value *result) { return napi_mbt_class_create(env, value, type, result); }\n",
    )
    if cls.finalizer is Some(_) {
      out.write_string(
        "extern void napi_mbt_class_finalize_\{cls.id}(void *);\n" +
        "static void napi_mbt_class_finalize_trampoline_\{cls.id}(void *payload) { napi_mbt_class_finalize_\{cls.id}(payload); }\n" +
        "int napi_mbt_class_wrap_\{cls.id}(napi_env env, napi_value receiver, void *value, int type) { return napi_mbt_class_wrap_finalized(env, receiver, value, type, napi_mbt_class_finalize_trampoline_\{cls.id}); }\n",
      )
    } else {
      out.write_string(
        "int napi_mbt_class_wrap_\{cls.id}(napi_env env, napi_value receiver, void *value, int type) { return napi_mbt_class_wrap(env, receiver, value, type); }\n",
      )
    }
    let functions = []
    if cls.construct is Some(construct) {
      functions.push(construct)
    }
    for entry in cls.members {
      functions.push(entry.function)
    }
    if cls.construct is None {
      let pending_call = if cls.finalizer is Some(_) {
        "napi_mbt_construct_pending_finalized(env, receiver, \{cls.id}, napi_mbt_class_finalize_trampoline_\{cls.id}, &handled)"
      } else {
        "napi_mbt_construct_pending(env, receiver, \{cls.id}, &handled)"
      }
      out.write_string(
        (
          $|static napi_value napi_mbt_callback_class_\{cls.id}_construct(napi_env env, napi_callback_info info) {
          $|  napi_value receiver;
          $|  napi_status status = napi_get_cb_info(env, info, NULL, NULL, &receiver, NULL);
          $|  if (status != napi_ok) return napi_mbt_error(env, status, 0, "ERR_NAPI_CALLBACK", "Reading class arguments");
          $|  void *previous;
          $|  int entered = napi_mbt_enter(env, &previous);
          $|  if (entered != napi_ok) return napi_mbt_error(env, entered, 0, "ERR_NAPI_ENVIRONMENT", "Entering class environment");
          $|  napi_value result = NULL;
          $|  napi_value target;
          $|  status = napi_get_new_target(env, info, &target);
          $|  if (status != napi_ok || target == NULL) {
          $|    result = napi_mbt_error(env, status == napi_ok ? napi_invalid_arg : status, 1, "ERR_NAPI_CONSTRUCTOR", "Class constructor requires new");
          $|    goto leave;
          $|  }
          $|  bool handled = false;
          $|  int pending = \{pending_call};
          $|  if (pending != napi_ok) { result = napi_mbt_error(env, pending, 0, "ERR_NAPI_CONSTRUCTOR", "Wrapping factory result"); goto leave; }
          $|  if (handled) { result = receiver; goto leave; }
          $|  result = napi_mbt_error(env, napi_invalid_arg, 1, "ERR_NAPI_CONSTRUCTOR", "Class \{cls.name} has no public constructor");
          $|leave:
          $|  napi_mbt_leave(previous);
          $|  return result;
          $|}
          $|
        ),
      )
    }
    for item in functions {
      let construct = item.binding is ConstructorBinding(_)
      let instance = item.binding
        is (MethodBinding(_) | GetterBinding(_) | SetterBinding(_))
      let parameters = item.parameters[if instance { 1 } else { 0 }:]
      let n = parameters.length() + (if item.is_async { 1 } else { 0 })
      let mut required = 0
      for i, p in parameters {
        if !(p.label is OptionalLabeled) && !(p.value_type is OptionType(_)) {
          required = i + 1
        }
      }
      if item.is_async {
        required = 0
      }
      out.write_string(
        "extern napi_value napi_mbt_adapter_\{item.export_name}(napi_env",
      )
      if construct {
        out.write_string(", napi_value")
      }
      for _ in item.parameters {
        out.write_string(", napi_value")
      }
      if item.is_async {
        out.write_string(", napi_value")
      }
      out.write_string(");\n")
      out.write_string(
        (
          $|static napi_value napi_mbt_callback_\{item.export_name}(napi_env env, napi_callback_info info) {
          $|  size_t argc = \{n};
          $|  napi_value argv[\{if n == 0 { 1 } else { n }}], receiver;
          $|  napi_status status = napi_get_cb_info(env, info, &argc, argv, &receiver, NULL);
          $|  if (status != napi_ok) return napi_mbt_error(env, status, 0, "ERR_NAPI_CALLBACK", "Reading class arguments");
          $|  void *previous;
          $|  int entered = napi_mbt_enter(env, &previous);
          $|  if (entered != napi_ok) return napi_mbt_error(env, entered, 0, "ERR_NAPI_ENVIRONMENT", "Entering class environment");
          $|  napi_value result = NULL;
          $|
        ),
      )
      if construct {
        let pending_call = if cls.finalizer is Some(_) {
          "napi_mbt_construct_pending_finalized(env, receiver, \{cls.id}, napi_mbt_class_finalize_trampoline_\{cls.id}, &handled)"
        } else {
          "napi_mbt_construct_pending(env, receiver, \{cls.id}, &handled)"
        }
        out.write_string(
          (
            $|  napi_value target;
            $|  status = napi_get_new_target(env, info, &target);
            $|  if (status != napi_ok || target == NULL) {
            $|    result = napi_mbt_error(env, status == napi_ok ? napi_invalid_arg : status, 1, "ERR_NAPI_CONSTRUCTOR", "Class constructor requires new");
            $|    goto leave;
            $|  }
            $|  bool handled = false;
            $|  int pending = \{pending_call};
            $|  if (pending != napi_ok) { result = napi_mbt_error(env, pending, 0, "ERR_NAPI_CONSTRUCTOR", "Wrapping factory result"); goto leave; }
            $|  if (handled) { result = receiver; goto leave; }
            $|
          ),
        )
      }
      out.write_string(
        (
          $|  if (argc < \{required}) { result = napi_mbt_error(env, napi_invalid_arg, 1, "ERR_NAPI_ARGUMENTS", "Missing argument"); goto leave; }
          $|  for (size_t i = argc; i < \{n}; ++i) {
          $|    status = napi_get_undefined(env, &argv[i]);
          $|    if (status != napi_ok) { result = napi_mbt_error(env, status, 0, "ERR_NAPI_CALLBACK", "Filling class arguments"); goto leave; }
          $|  }
          $|
        ),
      )
      out.write_string("  result = napi_mbt_adapter_\{item.export_name}(env")
      if construct || instance {
        out.write_string(", receiver")
      }
      for i in 0..<n {
        out.write_string(", argv[\{i}]")
      }
      out.write_string(
        ");\nleave:\n  napi_mbt_leave(previous);\n  return result;\n}\n",
      )
    }
    out.write_string(
      (
        $|extern napi_value napi_mbt_class_dispose_\{cls.id}(napi_env, napi_value);
        $|static napi_value napi_mbt_dispose_callback_\{cls.id}(napi_env env, napi_callback_info info) {
        $|  napi_value receiver;
        $|  napi_status status = napi_get_cb_info(env, info, NULL, NULL, &receiver, NULL);
        $|  if (status != napi_ok) return napi_mbt_error(env, status, 0, "ERR_NAPI_CALLBACK", "Reading dispose receiver");
        $|  void *previous;
        $|  int entered = napi_mbt_enter(env, &previous);
        $|  if (entered != napi_ok) return napi_mbt_error(env, entered, 0, "ERR_NAPI_ENVIRONMENT", "Disposing class instance");
        $|  napi_value result = napi_mbt_class_dispose_\{cls.id}(env, receiver);
        $|  napi_mbt_leave(previous);
        $|  return result;
        $|}
        $|
      ),
    )
  }
  out.to_string()
}

///|
fn class_registration(classes : Array[ParsedClass]) -> String {
  let out = StringBuilder()
  for cls in classes {
    let indexes : Map[String, Int32] = Map([])
    for entry in cls.members {
      let key = (if entry.function.binding is StaticBinding(_) {
          "static:"
        } else {
          "instance:"
        }) +
        entry.name
      if !indexes.contains(key) {
        indexes[key] = indexes.length()
      }
    }
    let dispose = indexes.length()
    out.write_string(
      "  napi_property_descriptor class_\{cls.id}_properties[\{dispose + 1}] = {0};\n",
    )
    for entry in cls.members {
      let key = (if entry.function.binding is StaticBinding(_) {
          "static:"
        } else {
          "instance:"
        }) +
        entry.name
      let p = "class_\{cls.id}_properties[\{indexes[key]}]"
      let (field, attributes) = match entry.function.binding {
        GetterBinding(_) => ("getter", "napi_configurable")
        SetterBinding(_) => ("setter", "napi_configurable")
        StaticBinding(_) =>
          ("method", "napi_writable | napi_configurable | napi_static")
        _ => ("method", "napi_writable | napi_configurable")
      }
      out.write_string(
        "  \{p}.utf8name = " +
        Json(entry.name).stringify() +
        ";\n  \{p}.\{field} = napi_mbt_callback_\{entry.function.export_name};\n  \{p}.attributes = (napi_property_attributes)(\{attributes});\n",
      )
    }
    let ctor_cb = match cls.construct {
      Some(c) => "napi_mbt_callback_" + c.export_name
      None => "napi_mbt_callback_class_\{cls.id}_construct"
    }
    let target_obj = match cls.ns {
      Some(ns) => "ns_" + ns
      None => "exports"
    }
    out.write_string(
      (
        $|  class_\{cls.id}_properties[\{dispose}].utf8name = "dispose";
        $|  class_\{cls.id}_properties[\{dispose}].method = napi_mbt_dispose_callback_\{cls.id};
        $|  class_\{cls.id}_properties[\{dispose}].attributes = (napi_property_attributes)(napi_writable | napi_configurable);
        $|  napi_value class_\{cls.id};
        $|  int class_\{cls.id}_status = napi_define_class(env, \{Json(cls.name).stringify()}, NAPI_AUTO_LENGTH, \{ctor_cb}, NULL, 0, NULL, &class_\{cls.id});
        $|  if (class_\{cls.id}_status != napi_ok) return napi_mbt_registration_error(env, class_\{cls.id}_status, previous, "Defining class");
        $|  napi_value prototype_\{cls.id};
        $|  class_\{cls.id}_status = napi_get_named_property(env, class_\{cls.id}, "prototype", &prototype_\{cls.id});
        $|  if (class_\{cls.id}_status != napi_ok) return napi_mbt_registration_error(env, class_\{cls.id}_status, previous, "Reading class prototype");
        $|  for (size_t i = 0; i < \{dispose + 1}; ++i) {
        $|    napi_property_descriptor *property = &class_\{cls.id}_properties[i];
        $|    napi_value target = (property->attributes & napi_static) ? class_\{cls.id} : prototype_\{cls.id};
        $|    property->attributes = (napi_property_attributes)(property->attributes & ~napi_static);
        $|    class_\{cls.id}_status = napi_define_properties(env, target, 1, property);
        $|    if (class_\{cls.id}_status != napi_ok) return napi_mbt_registration_error(env, class_\{cls.id}_status, previous, "Defining class member");
        $|  }
        $|  {
        $|    napi_value sym_global = NULL, sym_ctor = NULL, sym_dispose = NULL;
        $|    napi_valuetype sym_type = napi_undefined;
        $|    napi_status sym_status = napi_get_global(env, &sym_global);
        $|    if (sym_status == napi_ok) sym_status = napi_get_named_property(env, sym_global, "Symbol", &sym_ctor);
        $|    if (sym_status == napi_ok) sym_status = napi_typeof(env, sym_ctor, &sym_type);
        $|    if (sym_status == napi_ok && sym_type == napi_function) {
        $|      sym_status = napi_get_named_property(env, sym_ctor, "dispose", &sym_dispose);
        $|      if (sym_status == napi_ok) sym_status = napi_typeof(env, sym_dispose, &sym_type);
        $|      if (sym_status == napi_ok && sym_type == napi_symbol) {
        $|        napi_property_descriptor sym_prop = {0};
        $|        sym_prop.name = sym_dispose;
        $|        sym_prop.method = napi_mbt_dispose_callback_\{cls.id};
        $|        sym_prop.attributes = (napi_property_attributes)(napi_writable | napi_configurable);
        $|        sym_status = napi_define_properties(env, prototype_\{cls.id}, 1, &sym_prop);
        $|      }
        $|    }
        $|    if (sym_status != napi_ok) return napi_mbt_registration_error(env, (int)sym_status, previous, "Defining Symbol.dispose");
        $|  }
        $|  class_\{cls.id}_status = napi_mbt_save_constructor(env, class_\{cls.id}, \{cls.id});
        $|  if (class_\{cls.id}_status != napi_ok) return napi_mbt_registration_error(env, class_\{cls.id}_status, previous, "Retaining class constructor");
        $|  class_\{cls.id}_status = moonbit_napi_field_set(env, \{target_obj}, \{Json(cls.name).stringify()}, class_\{cls.id});
        $|  if (class_\{cls.id}_status != napi_ok) return napi_mbt_registration_error(env, class_\{cls.id}_status, previous, "Exporting class");
        $|
      ),
    )
  }
  out.to_string()
}
