///|
fn is_napi_directive(line : String) -> Bool {
  let trimmed = line.trim().to_owned()
  trimmed == "@napi" || trimmed.has_prefix("@napi ")
}

///|
fn strip_napi_directives(lines : Array[String]) -> Array[String] {
  lines.filter(line => !is_napi_directive(line))
}

///|
fn napi_directives(lines : Array[String]) -> Array[String] {
  let result = []
  for line in lines {
    let trimmed = line.trim().to_owned()
    if trimmed == "@napi" {
      result.push("")
    } else if trimmed.has_prefix("@napi ") {
      result.push(trimmed[6:].trim().to_owned())
    }
  }
  result
}

///|
fn snake_to_camel(name : String) -> String {
  let out = StringBuilder()
  let mut upper_next = false
  let mut started = false
  for c in name {
    if c == '_' {
      if started {
        upper_next = true
      } else {
        out.write_char(c)
      }
    } else if upper_next {
      if c >= 'a' && c <= 'z' {
        out.write_char((c.to_int() - 32).unsafe_to_char())
      } else {
        out.write_char(c)
      }
      upper_next = false
      started = true
    } else {
      out.write_char(c)
      started = true
    }
  }
  out.to_string()
}

///|
fn apply_rename_all(name : String, style : String?) -> String {
  match style {
    Some("camelCase") => snake_to_camel(name)
    _ => name
  }
}

///|
fn parse_directive_call(
  directive : String,
  location : String,
) -> (String, String?) raise {
  match directive.find("(") {
    None => (directive.trim().to_owned(), None)
    Some(open) => {
      guard directive.has_suffix(")") else {
        fail("\{location}: malformed @napi directive: \{directive}")
      }
      let keyword = directive[:open].trim().to_owned()
      let raw = directive[open + 1:directive.length() - 1].trim().to_owned()
      if raw.is_empty() {
        return (keyword, None)
      }
      guard @json.parse(raw) is String(value) else {
        fail("\{location}: @napi directive argument must be a string literal")
      }
      (keyword, Some(value))
    }
  }
}

///|
priv struct DocFunctionMeta {
  mut export_name : String?
  mut ns : String?
  mut as_result : Bool
  mut ts_args_type : String?
  mut ts_return_type : String?
  mut skip_typescript : Bool
}

///|
fn default_doc_function_meta() -> DocFunctionMeta {
  {
    export_name: None,
    ns: None,
    as_result: false,
    ts_args_type: None,
    ts_return_type: None,
    skip_typescript: false,
  }
}

///|
priv struct DocClassBuilder {
  name : String
  type_name : String
  mut construct : String?
  mut finalizer : String?
  rename_all : String?
  ns : String?
  skip_typescript : Bool
  methods : Array[(String, String)]
  static_methods : Array[(String, String)]
  properties : Array[ClassProperty]
}

///|
fn strip_method_prefix(name : String, prefix : String) -> String {
  if name.has_prefix(prefix) && name.length() > prefix.length() {
    name[prefix.length():].to_owned()
  } else {
    name
  }
}

///|
fn upsert_property_accessor(
  properties : Array[ClassProperty],
  prop_name : String,
  source : String,
  is_getter : Bool,
  location : String,
) -> Unit raise {
  for i, prop in properties {
    if prop.name == prop_name {
      if is_getter {
        if prop.getter is Some(_) {
          fail("\{location}: duplicate @napi getter for \{prop_name}")
        }
        properties[i] = { ..prop, getter: Some(source), }
      } else {
        if prop.setter is Some(_) {
          fail("\{location}: duplicate @napi setter for \{prop_name}")
        }
        properties[i] = { ..prop, setter: Some(source), }
      }
      return
    }
  }
  properties.push({
    name: prop_name,
    getter: if is_getter {
      Some(source)
    } else {
      None
    },
    setter: if is_getter {
      None
    } else {
      Some(source)
    },
  })
}

///|
fn parse_function_doc_meta(
  node : @syntax.Node,
  source_name : String,
  location : String,
) -> DocFunctionMeta raise {
  let meta = default_doc_function_meta()
  let directives = napi_directives(node.documentation())
  for directive in directives {
    if directive.is_empty() {
      let default_name = match source_name.find("::") {
        Some(sep) => snake_to_camel(source_name[sep + 2:].to_owned())
        None => snake_to_camel(source_name)
      }
      if meta.export_name is Some(_) {
        fail("\{location}: duplicate @napi export directive")
      }
      meta.export_name = Some(default_name)
      continue
    }
    let (keyword, arg) = parse_directive_call(directive, location)
    match keyword {
      "fn" => {
        if meta.export_name is Some(_) {
          fail("\{location}: duplicate @napi fn directive")
        }
        let default_name = match source_name.find("::") {
          Some(sep) => snake_to_camel(source_name[sep + 2:].to_owned())
          None => snake_to_camel(source_name)
        }
        meta.export_name = Some(arg.unwrap_or(default_name))
      }
      "namespace" => {
        guard arg is Some(ns) && valid_export(ns) else {
          fail("\{location}: @napi namespace requires a valid identifier")
        }
        meta.ns = Some(ns)
      }
      "result" => {
        if arg is Some(_) {
          fail("\{location}: @napi result does not accept an argument")
        }
        meta.as_result = true
      }
      "ts_args_type" => {
        guard arg is Some(text) else {
          fail("\{location}: @napi ts_args_type requires a string literal")
        }
        meta.ts_args_type = Some(text)
      }
      "ts_return_type" => {
        guard arg is Some(text) else {
          fail("\{location}: @napi ts_return_type requires a string literal")
        }
        meta.ts_return_type = Some(text)
      }
      "skip_typescript" => {
        if arg is Some(_) {
          fail("\{location}: @napi skip_typescript does not accept an argument")
        }
        meta.skip_typescript = true
      }
      _ => ()
    }
  }
  meta
}

///|
fn collect_doc_directives(
  declarations : Map[String, (@syntax.Node, String)],
  error_declarations : Map[String, (@syntax.Node, String)],
  functions : Map[String, (@syntax.Node, String)],
  json_classes : Array[ClassConfig],
  config_module_exports : String?,
) -> (Array[ClassConfig], String?, Map[String, DocFunctionMeta]) raise {
  let builders : Map[String, DocClassBuilder] = Map([])
  let order : Array[String] = []
  let json_type_names = json_classes.map(c => c.type_name)
  let json_js_names = json_classes.map(c => c.name)
  for _, entry in error_declarations {
    let (node, filename) = entry
    let location = "\{filename}:\{node.line()}"
    for directive in napi_directives(node.documentation()) {
      let (keyword, arg) = parse_directive_call(directive, location)
      match keyword {
        "rename_all" => {
          guard arg is Some("camelCase") else {
            fail(
              "\{location}: @napi rename_all currently supports \"camelCase\"",
            )
          }
        }
        "tag" => {
          guard arg is Some(t) && !t.is_empty() else {
            fail("\{location}: @napi tag requires a non-empty string literal")
          }
        }
        "flat" =>
          if arg is Some(_) {
            fail("\{location}: @napi flat does not accept an argument")
          }
        _ =>
          fail(
            "\{location}: unsupported @napi directive on suberror declaration: \{directive}",
          )
      }
    }
  }
  for type_name, entry in declarations {
    let (node, filename) = entry
    let location = "\{filename}:\{node.line()}"
    let directives = napi_directives(node.documentation())
    let mut is_class = false
    let mut class_js_name = type_name
    let mut rename_all : String? = None
    let mut ns_val : String? = None
    let mut skip_typescript = false
    for directive in directives {
      let (keyword, arg) = parse_directive_call(directive, location)
      match keyword {
        "class" => {
          if node.kind() != "struct_definition" {
            fail("\{location}: @napi class is only valid on struct definitions")
          }
          if is_class {
            fail("\{location}: duplicate @napi class on \{type_name}")
          }
          is_class = true
          class_js_name = arg.unwrap_or(type_name)
        }
        "rename_all" => {
          guard arg is Some("camelCase") else {
            fail(
              "\{location}: @napi rename_all currently supports \"camelCase\"",
            )
          }
          rename_all = Some("camelCase")
        }
        "namespace" => {
          guard arg is Some(ns) && valid_export(ns) else {
            fail("\{location}: @napi namespace requires a valid identifier")
          }
          ns_val = Some(ns)
        }
        "skip_typescript" => {
          if arg is Some(_) {
            fail(
              "\{location}: @napi skip_typescript does not accept an argument",
            )
          }
          skip_typescript = true
        }
        "tag" =>
          if node.kind() != "enum_definition" {
            fail("\{location}: @napi tag is only valid on enum definitions")
          } else {
            guard arg is Some(t) && !t.is_empty() else {
              fail("\{location}: @napi tag requires a non-empty string literal")
            }
          }
        "flat" | "number_enum" =>
          if node.kind() != "enum_definition" {
            fail(
              "\{location}: @napi \{keyword} is only valid on enum definitions",
            )
          } else if arg is Some(_) {
            fail("\{location}: @napi \{keyword} does not accept an argument")
          }
        _ =>
          fail(
            "\{location}: unsupported @napi directive on type declaration: \{directive}",
          )
      }
    }
    if !is_class {
      if ns_val is Some(_) {
        fail(
          "\{location}: @napi namespace is only valid on @napi class, fn, or const",
        )
      }
      if skip_typescript {
        fail(
          "\{location}: @napi skip_typescript is only valid on @napi class, fn, or const",
        )
      }
    }
    if is_class {
      if json_type_names.contains(type_name) ||
        json_js_names.contains(class_js_name) {
        fail(
          "\{location}: cannot mix JSON classes config and @napi class directives for \{type_name}",
        )
      }
      builders[type_name] = {
        name: class_js_name,
        type_name,
        construct: None,
        finalizer: None,
        rename_all,
        ns: ns_val,
        skip_typescript,
        methods: [],
        static_methods: [],
        properties: [],
      }
      order.push(type_name)
    }
  }
  let mut doc_module_exports : String? = None
  let fn_meta : Map[String, DocFunctionMeta] = Map([])
  for source_name, entry in functions {
    let (node, filename) = entry
    let location = "\{filename}:\{node.line()}"
    let directives = napi_directives(node.documentation())
    if directives.is_empty() {
      continue
    }
    let has_export_name = match child(node, "attributes") {
      Some(attributes) =>
        attributes
        .children()
        .any(attr => attr.tokens() is ["#", "export_name", ..])
      None => false
    }
    let meta = parse_function_doc_meta(node, source_name, location)
    let mut is_class_member = false
    for directive in directives {
      if directive.is_empty() {
        if has_export_name {
          fail("\{location}: @napi cannot be combined with #export_name")
        }
        continue
      }
      let (keyword, arg) = parse_directive_call(directive, location)
      if keyword == "module_exports" {
        if arg is Some(_) {
          fail("\{location}: @napi module_exports does not accept an argument")
        }
        if has_export_name {
          fail(
            "\{location}: @napi module_exports cannot be combined with #export_name",
          )
        }
        if !child(node, "visibility")
          .map(v => v.tokens().contains("pub"))
          .unwrap_or(false) {
          fail("\{location}: @napi module_exports requires a public function")
        }
        if doc_module_exports is Some(_) || config_module_exports is Some(_) {
          fail("\{location}: duplicate moduleExports hook")
        }
        doc_module_exports = Some(source_name)
        continue
      }
      if [
          "fn", "namespace", "result", "ts_args_type", "ts_return_type", "skip_typescript",
        ].contains(keyword) {
        if keyword == "fn" && has_export_name {
          fail("\{location}: @napi fn cannot be combined with #export_name")
        }
        continue
      }
      if !["constructor", "method", "static", "getter", "setter", "finalize"].contains(
          keyword,
        ) {
        fail("\{location}: unknown @napi directive: \{directive}")
      }
      is_class_member = true
      if has_export_name {
        fail(
          "\{location}: @napi class member directives cannot be combined with #export_name",
        )
      }
      guard source_name.find("::") is Some(sep) else {
        fail(
          "\{location}: @napi \{keyword} requires an associated method Type::fn",
        )
      }
      let type_name = source_name[:sep].to_owned()
      let raw_fn_name = source_name[sep + 2:].to_owned()
      if json_type_names.contains(type_name) {
        fail(
          "\{location}: cannot mix JSON classes config and @napi directives for \{type_name}",
        )
      }
      guard builders.get(type_name) is Some(builder) else {
        fail(
          "\{location}: @napi \{keyword} requires @napi class on struct \{type_name}",
        )
      }
      match keyword {
        "constructor" => {
          if arg is Some(_) {
            fail("\{location}: @napi constructor does not accept an argument")
          }
          if meta.as_result {
            fail(
              "\{location}: @napi result is not supported on @napi constructor",
            )
          }
          if builder.construct is Some(_) {
            fail("\{location}: duplicate @napi constructor on \{type_name}")
          }
          builder.construct = Some(source_name)
        }
        "finalize" => {
          if arg is Some(_) {
            fail("\{location}: @napi finalize does not accept an argument")
          }
          if meta.as_result {
            fail("\{location}: @napi result is not supported on @napi finalize")
          }
          if builder.finalizer is Some(_) {
            fail("\{location}: duplicate @napi finalize on \{type_name}")
          }
          builder.finalizer = Some(source_name)
        }
        "method" =>
          builder.methods.push(
            (
              arg.unwrap_or(apply_rename_all(raw_fn_name, builder.rename_all)),
              source_name,
            ),
          )
        "static" =>
          builder.static_methods.push(
            (
              arg.unwrap_or(apply_rename_all(raw_fn_name, builder.rename_all)),
              source_name,
            ),
          )
        "getter" => {
          if meta.as_result {
            fail("\{location}: @napi result is not supported on @napi getter")
          }
          upsert_property_accessor(
            builder.properties,
            arg.unwrap_or(
              apply_rename_all(
                strip_method_prefix(raw_fn_name, "get_"),
                builder.rename_all,
              ),
            ),
            source_name,
            true,
            location,
          )
        }
        "setter" => {
          if meta.as_result {
            fail("\{location}: @napi result is not supported on @napi setter")
          }
          upsert_property_accessor(
            builder.properties,
            arg.unwrap_or(
              apply_rename_all(
                strip_method_prefix(raw_fn_name, "set_"),
                builder.rename_all,
              ),
            ),
            source_name,
            false,
            location,
          )
        }
        _ => ()
      }
    }
    if is_class_member {
      if meta.export_name is Some(_) {
        fail(
          "\{location}: cannot combine @napi class member with @napi fn export",
        )
      }
      if meta.ns is Some(_) {
        fail("\{location}: @napi namespace is not valid on class members")
      }
    }
    fn_meta[source_name] = meta
  }
  let merged = json_classes.copy()
  for type_name in order {
    let builder = builders[type_name]
    // Factory-only classes (no @napi constructor) are supported when they
    // expose at least one static factory or are returned by another export.
    merged.push({
      name: builder.name,
      type_name: builder.type_name,
      construct: builder.construct,
      finalizer: builder.finalizer,
      ns: builder.ns,
      skip_typescript: builder.skip_typescript,
      methods: builder.methods,
      static_methods: builder.static_methods,
      properties: builder.properties,
    })
  }
  let resolved_hook = match (config_module_exports, doc_module_exports) {
    (Some(name), None) | (None, Some(name)) => Some(name)
    (None, None) => None
    (Some(_), Some(_)) => fail("Duplicate moduleExports configuration")
  }
  (merged, resolved_hook, fn_meta)
}
