///|
pub(all) enum BindingKind {
  FunctionBinding
  ConstructorBinding(Int32)
  MethodBinding(Int32)
  StaticBinding(Int32)
  GetterBinding(Int32)
  SetterBinding(Int32)
  FinalizerBinding(Int32)
}

///|
pub(all) struct ClassProperty {
  name : String
  getter : String?
  setter : String?
}

///|
pub(all) struct ClassConfig {
  name : String
  type_name : String
  construct : String?
  finalizer : String?
  ns : String?
  skip_typescript : Bool
  methods : Array[(String, String)]
  static_methods : Array[(String, String)]
  properties : Array[ClassProperty]
}

///|
pub(all) struct ClassMember {
  name : String
  function : ParsedExport
}

///|
pub(all) struct ParsedClass {
  id : Int32
  name : String
  type_name : String
  construct : ParsedExport?
  finalizer : ParsedExport?
  ns : String?
  skip_typescript : Bool
  members : Array[ClassMember]
}

///|
pub fn ParsedClass::manifest(self : ParsedClass) -> Json {
  let obj : Map[String, Json] = {
    "name": Json(self.name),
    "type": Json(self.type_name),
    "members": Json(
      self.members.map(entry => {
        let kind = match entry.function.binding {
          StaticBinding(_) => "static"
          GetterBinding(_) => "getter"
          SetterBinding(_) => "setter"
          _ => "method"
        }
        (
          {
            "name": entry.name,
            "kind": kind,
            "function": entry.function.manifest(),
          } : Json)
      }),
    ),
  }
  if self.construct is Some(construct) {
    obj["constructor"] = construct.manifest()
  }
  if self.ns is Some(ns) {
    obj["namespace"] = Json(ns)
  }
  Json(obj)
}

///|
fn class_type(value : ValueType, configs : Array[ClassConfig]) -> ValueType {
  match value {
    NamedType(name) => {
      for id, config in configs {
        if name == config.type_name {
          let ts_name = match config.ns {
            Some(ns) => ns + "." + config.name
            None => config.name
          }
          return ClassType(name, ts_name, id)
        }
      }
      value
    }
    OptionType(inner) => OptionType(class_type(inner, configs))
    SetType(inner) => SetType(class_type(inner, configs))
    IteratorType(inner) => IteratorType(class_type(inner, configs))
    JsPromiseType(inner) => JsPromiseType(class_type(inner, configs))
    AsyncIteratorType(inner) => AsyncIteratorType(class_type(inner, configs))
    ArrayType(inner) => ArrayType(class_type(inner, configs))
    MapType(inner) => MapType(class_type(inner, configs))
    EitherType(a, b) =>
      EitherType(class_type(a, configs), class_type(b, configs))
    TupleType(items) => TupleType(items.map(item => class_type(item, configs)))
    CallbackType(params, ret, throws) =>
      CallbackType(
        params.map(p => class_type(p, configs)),
        class_type(ret, configs),
        throws,
      )
    _ => value
  }
}

///|
fn class_function(
  item : ParsedExport,
  configs : Array[ClassConfig],
) -> ParsedExport {
  {
    ..item,
    parameters: item.parameters.map(p => {
      ..p,
      value_type: class_type(p.value_type, configs),
    }),
    return_type: class_type(item.return_type, configs),
  }
}

///|
fn parse_classes(
  configs : Array[ClassConfig],
  functions : Map[String, (@syntax.Node, String)],
  declarations : Map[String, (@syntax.Node, String)],
  runtime_alias~ : String = "napi",
) -> Array[ParsedClass] raise {
  let classes = []
  let names : Map[String, Bool] = Map([])
  let type_names : Map[String, Bool] = Map([])
  for id, config in configs {
    let scoped_name = match config.ns {
      Some(ns) => ns + "." + config.name
      None => config.name
    }
    if !valid_export(config.name) ||
      names.contains(scoped_name) ||
      type_names.contains(config.type_name) {
      fail("Invalid or duplicate class name/type: \{config.name}")
    }
    names[scoped_name] = true
    type_names[config.type_name] = true
    guard declarations.get(config.type_name) is Some((node, filename)) else {
      fail("Unresolved class type: \{config.type_name}")
    }
    if node.kind() != "struct_definition" ||
      child(node, "type_parameters") is Some(_) {
      fail("\{filename}:\{node.line()}: class requires a concrete struct")
    }
    fn function(
      source : String,
      suffix : String,
      binding : BindingKind,
    ) -> ParsedExport raise {
      guard functions.get(source) is Some((node, filename)) else {
        fail("Unknown class member function: \{source}")
      }
      class_function(
        parse_signature(
          node,
          filename,
          "class_\{id}_" + suffix,
          node.line(),
          binding,
          runtime_alias~,
          self_type=Some(config.type_name),
        ),
        configs,
      )
    }
    let construct = match config.construct {
      Some(source) => {
        let ctor = function(source, "construct", ConstructorBinding(id))
        guard ctor.return_type is ClassType(_, _, result_id) && result_id == id else {
          fail("Class constructor must return \{config.type_name}")
        }
        Some(ctor)
      }
      None => None
    }
    let finalizer = match config.finalizer {
      Some(source) => {
        let fin = function(source, "finalize", FinalizerBinding(id))
        if fin.is_async {
          fail("Class finalizer \{source} must be synchronous")
        }
        if fin.throws {
          fail("Class finalizer \{source} cannot raise errors")
        }
        guard fin.parameters
          is [{ value_type: ClassType(_, _, receiver), label: Positional, .. }] &&
          receiver == id &&
          fin.return_type is UnitType else {
          fail(
            "Class finalizer \{source} must have signature (\{config.type_name}) -> Unit",
          )
        }
        Some(fin)
      }
      None => None
    }
    let members : Array[ClassMember] = []
    let member_names : Map[String, Bool] = {
      "dispose": true,
      "constructor": true,
    }
    fn check_name(name : String) -> Unit raise {
      if !valid_export(name) || member_names.contains(name) {
        fail("Invalid or duplicate class member: \{config.name}.\{name}")
      }
      member_names[name] = true
    }
    fn instance(
      source : String,
      suffix : String,
      binding : BindingKind,
    ) -> ParsedExport raise {
      let fn_item = function(source, suffix, binding)
      guard fn_item.parameters.get(0)
        is Some({ value_type: ClassType(_, _, receiver), .. }) &&
        receiver == id else {
        fail("\{source} must take \{config.type_name} as its first parameter")
      }
      fn_item
    }
    for i, (name, source) in config.methods {
      check_name(name)
      members.push({
        name,
        function: instance(source, "method_\{i}", MethodBinding(id)),
      })
    }
    for i, property in config.properties {
      check_name(property.name)
      if property.getter is Some(source) {
        let fn_item = instance(source, "get_\{i}", GetterBinding(id))
        if fn_item.parameters.length() != 1 || fn_item.return_type is UnitType {
          fail(
            "Getter \{source} must take only its receiver and return a value",
          )
        }
        members.push({ name: property.name, function: fn_item, })
      }
      if property.setter is Some(source) {
        let fn_item = instance(source, "set_\{i}", SetterBinding(id))
        if fn_item.parameters.length() != 2 ||
          !(fn_item.return_type is UnitType) {
          fail(
            "Setter \{source} must take its receiver and value and return Unit",
          )
        }
        members.push({ name: property.name, function: fn_item, })
      }
    }
    let static_names : Map[String, Bool] = { "prototype": true }
    for i, (name, source) in config.static_methods {
      if !valid_export(name) || static_names.contains(name) {
        fail("Invalid or duplicate static method: \{config.name}.\{name}")
      }
      static_names[name] = true
      members.push({
        name,
        function: function(source, "static_\{i}", StaticBinding(id)),
      })
    }
    classes.push({
      id,
      name: config.name,
      type_name: config.type_name,
      construct,
      finalizer,
      ns: config.ns,
      skip_typescript: config.skip_typescript,
      members,
    })
  }
  classes
}

///|
fn ParsedSource::all_functions(self : ParsedSource) -> Array[ParsedExport] {
  let result = self.exports.copy()
  for cls in self.classes {
    if cls.construct is Some(construct) {
      result.push(construct)
    }
    for fn_item in cls.members {
      result.push(fn_item.function)
    }
  }
  result
}

///|
pub fn ParsedSource::native_exports(self : ParsedSource) -> Array[String] {
  let result = ["moonbit_init"]
  for item in self.all_functions() {
    result.push("napi_mbt_adapter_" + item.adapter_id())
  }
  for i, _ in self.constants {
    result.push("napi_mbt_const_\{i}")
  }
  for cls in self.classes {
    result.push("napi_mbt_class_dispose_\{cls.id}")
    if cls.finalizer is Some(_) {
      result.push("napi_mbt_class_finalize_\{cls.id}")
    }
  }
  if self.module_exports is Some(_) {
    result.push("napi_mbt_module_exports")
  }
  result
}

///|
fn render_class_declaration(
  cls : ParsedClass,
  error_types : Array[TypeDefinition],
  indent~ : String = "",
) -> String {
  if cls.skip_typescript {
    return ""
  }
  let out = StringBuilder()
  let export_kw = if indent.is_empty() { "export " } else { "" }
  out.write_string(
    "\{indent}\{export_kw}class \{cls.name} {\n\{indent}  private readonly $napiType: never;\n",
  )
  match cls.construct {
    Some(construct) => {
      let args = construct.ts_args_type.unwrap_or(
        typescript_parameters(construct.parameters),
      )
      out.write_string(
        export_documentation(construct, indent=indent + "  ") +
        "\{indent}  constructor(\{args});\n",
      )
    }
    None => out.write_string("\{indent}  private constructor();\n")
  }
  out.write_string(
    "\{indent}  /** Release this instance. Repeated calls are safe. */\n\{indent}  dispose(): void;\n\{indent}  [Symbol.dispose](): void;\n",
  )
  for entry in cls.members {
    let item = entry.function
    if item.skip_typescript {
      continue
    }
    out.write_string(export_documentation(item, indent=indent + "  "))
    match item.binding {
      GetterBinding(_) => {
        let ret = item.ts_return_type.unwrap_or(item.return_type.typescript())
        out.write_string("\{indent}  get \{entry.name}(): \{ret};\n")
      }
      SetterBinding(_) => {
        let val_ty = item.ts_args_type.unwrap_or(
          item.parameters[1].value_type.typescript(input=true),
        )
        out.write_string("\{indent}  set \{entry.name}(value: \{val_ty});\n")
      }
      StaticBinding(_) => {
        let args = item.ts_args_type.unwrap_or(
          typescript_parameters(item.parameters, is_async=item.is_async),
        )
        out.write_string(
          "\{indent}  static \{entry.name}(\{args}): \{typescript_result(item, error_types~)};\n",
        )
      }
      _ => {
        let args = item.ts_args_type.unwrap_or(
          typescript_parameters(
            item.parameters[1:].to_owned(),
            is_async=item.is_async,
          ),
        )
        out.write_string(
          "\{indent}  \{entry.name}(\{args}): \{typescript_result(item, error_types~)};\n",
        )
      }
    }
  }
  out.write_string("\{indent}}\n\n")
  out.to_string()
}

///|
fn class_declarations(
  classes : Array[ParsedClass],
  error_types~ : Array[TypeDefinition] = [],
) -> String {
  let out = StringBuilder()
  for cls in classes {
    if cls.ns is None {
      out.write_string(render_class_declaration(cls, error_types))
    }
  }
  out.to_string()
}
