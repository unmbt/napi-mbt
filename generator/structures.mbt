///|
pub fn TypeDefinition::manifest(self : TypeDefinition) -> Json {
  fn parameter(p : Parameter) -> Json {
    { "name": p.effective_js_name(), "type": p.value_type.runtime_name() }
  }
  match self.shape {
    StructShape(fields) =>
      {
        "name": self.name,
        "kind": "struct",
        "documentation": self.documentation,
        "fields": fields.map(parameter),
      }
    EnumShape(variants) =>
      {
        "name": self.name,
        "kind": if self.is_error {
          "suberror"
        } else {
          "enum"
        },
        "documentation": self.documentation,
        "variants": variants.map(v => {
          ({ "name": v.name, "parameters": v.parameters.map(parameter) } : Json)
        }),
      }
  }
}

///|
fn definition(
  node : @syntax.Node,
  filename : String,
  classes : Array[ClassConfig],
  runtime_alias~ : String = "napi",
  is_error~ : Bool = false,
) -> TypeDefinition raise {
  let location = "\{filename}:\{node.line()}"
  if child(node, "type_parameters") is Some(_) ||
    child(node, "struct_constructor_declaration") is Some(_) {
    fail(
      "\{location}: generic types and structs with custom constructors cannot be exported as values",
    )
  }
  let name = child(node, "identifier").unwrap().text()
  if !valid_identifier(name) {
    fail("\{location}: unsupported type name \{name}")
  }
  let mut rename_all : String? = None
  let mut tag_field = "tag"
  let mut force_flat = false
  let mut number_enum = false
  for directive in napi_directives(node.documentation()) {
    let (keyword, arg) = parse_directive_call(directive, location)
    match keyword {
      "rename_all" => {
        guard arg is Some("camelCase") else {
          fail("\{location}: @napi rename_all supports \"camelCase\"")
        }
        rename_all = Some("camelCase")
      }
      "tag" => {
        guard arg is Some(t) && !t.is_empty() else {
          fail("\{location}: @napi tag requires a non-empty string literal")
        }
        tag_field = t
      }
      "flat" => {
        if arg is Some(_) {
          fail("\{location}: @napi flat does not accept an argument")
        }
        force_flat = true
      }
      "number_enum" => {
        if arg is Some(_) {
          fail("\{location}: @napi number_enum does not accept an argument")
        }
        number_enum = true
      }
      _ => ()
    }
  }
  let mut flat_enum = false
  let mut single_constructor = false
  let shape = if node.kind() == "struct_definition" {
    let fields = []
    let used_js_names : Map[String, Bool] = Map([])
    for field in node.children() {
      if field.kind() != "struct_field_declaration" {
        continue
      }
      let field_location = "\{filename}:\{field.line()}"
      let type_node = find_type_child(field)
      guard type_node is Some(type_node) else {
        fail("\{field_location}: untyped field")
      }
      let field_name = child(field, "lowercase_identifier").unwrap().text()
      if !valid_identifier(field_name) {
        fail("\{field_location}: unsupported field name \{field_name}")
      }
      let mut field_js_name : String? = None
      let mut field_ts_type : String? = None
      for directive in napi_directives(field.documentation()) {
        let (keyword, arg) = parse_directive_call(directive, field_location)
        match keyword {
          "js_name" => {
            guard arg is Some(js) && !js.is_empty() else {
              fail(
                "\{field_location}: @napi js_name requires a non-empty string",
              )
            }
            field_js_name = Some(js)
          }
          "ts_type" => {
            guard arg is Some(ts) && !ts.is_empty() else {
              fail(
                "\{field_location}: @napi ts_type requires a non-empty string",
              )
            }
            field_ts_type = Some(ts)
          }
          _ =>
            fail(
              "\{field_location}: unsupported @napi directive on struct field: \{directive}",
            )
        }
      }
      let effective_js = match field_js_name {
        Some(custom) => Some(custom)
        None =>
          match rename_all {
            Some(_) => {
              let renamed = apply_rename_all(field_name, rename_all)
              if renamed == field_name {
                None
              } else {
                Some(renamed)
              }
            }
            None => None
          }
      }
      let check_name = effective_js.unwrap_or(field_name)
      if used_js_names.contains(check_name) {
        fail("\{field_location}: duplicate JS field name \{check_name}")
      }
      used_js_names[check_name] = true
      fields.push({
        name: field_name,
        js_name: effective_js,
        ts_type: field_ts_type,
        value_type: parse_type_node(
          type_node,
          field_location,
          true,
          runtime_alias~,
        ),
        label: Positional,
      })
    }
    StructShape(fields)
  } else {
    let variants = []
    let used_tags : Map[String, Bool] = Map([])
    let mut has_any_payload = false
    let mut all_payloads_labeled = true
    for item in node.children() {
      if item.kind() != "enum_constructor" {
        continue
      }
      let variant_name = child(item, "uppercase_identifier").unwrap().text()
      let parameters = []
      if child(item, "enum_constructor_payload") is Some(payload) {
        for p in payload.children() {
          if p.kind() != "constructor_parameter" {
            continue
          }
          has_any_payload = true
          let tokens = p.tokens().filter(t => t != "mut")
          let text = tokens.join("")
          let param_type_node = find_type_child(p)
          let (p_name, p_type) = match text.find(":") {
            Some(colon) => {
              let raw_name = text[:colon]
                .to_owned()
                .replace_all(old="~", new="")
              let ty = match param_type_node {
                Some(tn) => parse_type_node(tn, location, true, runtime_alias~)
                None =>
                  parse_value_type(
                    text[colon + 1:].to_owned(),
                    location,
                    true,
                    runtime_alias~,
                  )
              }
              (raw_name, ty)
            }
            None => {
              all_payloads_labeled = false
              let ty = match param_type_node {
                Some(tn) => parse_type_node(tn, location, true, runtime_alias~)
                None => parse_value_type(text, location, true, runtime_alias~)
              }
              ("", ty)
            }
          }
          let effective_js = if p_name.is_empty() {
            None
          } else {
            let renamed = apply_rename_all(p_name, rename_all)
            if renamed == p_name {
              None
            } else {
              Some(renamed)
            }
          }
          parameters.push({
            name: p_name,
            js_name: effective_js,
            ts_type: None,
            value_type: p_type,
            label: Positional,
          })
        }
      }
      let variant_location = "\{filename}:\{item.line()}"
      let mut js_value : String? = None
      for directive in napi_directives(item.documentation()) {
        let (keyword, arg) = parse_directive_call(directive, variant_location)
        if keyword != "value" {
          fail(
            "\{variant_location}: unsupported @napi directive on enum variant",
          )
        }
        guard arg is Some(val) else {
          fail(
            "\{variant_location}: @napi value(...) requires a string literal",
          )
        }
        if !parameters.is_empty() {
          fail(
            "\{variant_location}: @napi value(...) is only supported on plain enum variants",
          )
        }
        if js_value is Some(_) {
          fail("\{variant_location}: duplicate @napi value on enum variant")
        }
        js_value = Some(val)
      }
      let effective_tag = js_value.unwrap_or(variant_name)
      if used_tags.contains(effective_tag) {
        fail("\{variant_location}: duplicate enum tag value: \{effective_tag}")
      }
      used_tags[effective_tag] = true
      variants.push({ name: variant_name, parameters, js_value, })
    }
    if variants.is_empty() && is_error {
      // Single-constructor shorthand: `pub(all) suberror MyError` or `pub(all) suberror MyError(String)`
      single_constructor = true
      let parameters = []
      let mut seen_name = false
      let mut payload_type_node : @syntax.Node? = None
      for item in node.children() {
        if !seen_name {
          if item.kind() == "identifier" {
            seen_name = true
          }
          continue
        }
        if is_type_cst_node(item.kind()) {
          payload_type_node = Some(item)
          break
        }
      }
      if payload_type_node is Some(payload_type_node) {
        has_any_payload = true
        all_payloads_labeled = false
        let p_type = parse_type_node(
          payload_type_node,
          location,
          true,
          runtime_alias~,
        )
        parameters.push({
          name: "",
          js_name: None,
          ts_type: None,
          value_type: p_type,
          label: Positional,
        })
      }
      variants.push({ name, parameters, js_value: None, })
    }
    if variants.is_empty() {
      fail("\{location}: empty enum cannot be exported")
    }
    if number_enum {
      if is_error {
        fail(
          "\{location}: @napi number_enum is not supported on suberror types",
        )
      }
      if has_any_payload {
        fail(
          "\{location}: @napi number_enum requires a plain enum without payloads",
        )
      }
      if variants.any(v => v.js_value is Some(_)) {
        fail(
          "\{location}: @napi number_enum cannot be combined with @napi value(...)",
        )
      }
    }
    flat_enum = has_any_payload && all_payloads_labeled
    if force_flat {
      if !all_payloads_labeled {
        fail(
          "\{location}: @napi flat requires labeled parameters on all payload variants",
        )
      }
      flat_enum = true
    }
    let plain = variants.all(v => v.parameters.is_empty())
    for v in variants {
      let use_flat = flat_enum ||
        (is_error && v.parameters.all(p => !p.name.is_empty()))
      if use_flat {
        let seen_fields : Map[String, Bool] = Map([])
        for p in v.parameters {
          let js_field = p.effective_js_name()
          if js_field == tag_field {
            fail(
              "\{location}: variant \{v.name} field collides with tag field \{tag_field}",
            )
          }
          if seen_fields.contains(js_field) {
            fail(
              "\{location}: duplicate JS field name \{js_field} in variant \{v.name}",
            )
          }
          seen_fields[js_field] = true
        }
      } else if (!plain || is_error) && tag_field == "args" {
        fail(
          "\{location}: @napi tag(\"args\") collides with positional payload field on variant \{v.name}",
        )
      }
    }
    EnumShape(variants)
  }
  let shape = match shape {
    StructShape(fields) =>
      StructShape(
        fields.map(p => {
          name: p.name,
          js_name: p.js_name,
          ts_type: p.ts_type,
          value_type: class_type(p.value_type, classes),
          label: p.label,
        }),
      )
    EnumShape(variants) =>
      EnumShape(
        variants.map(v => {
          name: v.name,
          parameters: v.parameters.map(p => {
            name: p.name,
            js_name: p.js_name,
            ts_type: p.ts_type,
            value_type: class_type(p.value_type, classes),
            label: p.label,
          }),
          js_value: v.js_value,
        }),
      )
  }
  {
    name,
    shape,
    filename,
    line: node.line(),
    documentation: node.documentation(),
    tag_field,
    flat_enum,
    number_enum,
    is_error,
    single_constructor,
  }
}

///|
fn resolve_type(
  value : ValueType,
  declarations : Map[String, (@syntax.Node, String)],
  types : Array[TypeDefinition],
  features : Array[String],
  location : String,
  classes : Array[ClassConfig],
  runtime_alias~ : String = "napi",
) -> Unit raise {
  match value {
    AsyncIteratorType(inner) => {
      for feature in ["async", "streams"] {
        if !features.contains(feature) {
          features.push(feature)
        }
      }
      resolve_type(
        inner,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
    }
    JsPromiseType(inner) => {
      if !features.contains("async") {
        features.push("async")
      }
      resolve_type(
        inner,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
    }
    DateType => if !features.contains("date") { features.push("date") }
    SymbolType => if !features.contains("symbol") { features.push("symbol") }
    SetType(inner) => {
      if !features.contains("set") {
        features.push("set")
      }
      resolve_type(
        inner,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
    }
    IteratorType(inner) => {
      if !features.contains("iterator") {
        features.push("iterator")
      }
      resolve_type(
        inner,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
    }
    CallbackType(params, ret, _) => {
      if !features.contains("callback") {
        features.push("callback")
      }
      for p in params {
        resolve_type(
          p,
          declarations,
          types,
          features,
          location,
          classes,
          runtime_alias~,
        )
      }
      resolve_type(
        ret,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
    }
    OptionType(inner) | ArrayType(inner) | MapType(inner) =>
      resolve_type(
        inner,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
    EitherType(a, b) => {
      resolve_type(
        a,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
      resolve_type(
        b,
        declarations,
        types,
        features,
        location,
        classes,
        runtime_alias~,
      )
    }
    TupleType(items) =>
      for item in items {
        resolve_type(
          item,
          declarations,
          types,
          features,
          location,
          classes,
          runtime_alias~,
        )
      }
    NamedType(name) => {
      if types.any(t => t.name == name) {
        return
      }
      guard declarations.get(name) is Some((node, filename)) else {
        fail("\{location}: unresolved exported type \{name}")
      }
      let def = definition(node, filename, classes, runtime_alias~)
      types.push(def)
      let fields = match def.shape {
        StructShape(fields) => fields
        EnumShape(variants) => variants.map(v => v.parameters).flatten()
      }
      for field in fields {
        if field.value_type is BufferViewType {
          fail(
            "\{filename}:\{def.line}: borrowed BufferView cannot be stored in a value type",
          )
        }
        resolve_type(
          field.value_type,
          declarations,
          types,
          features,
          "\{filename}:\{def.line}",
          classes,
          runtime_alias~,
        )
      }
    }
    BytesType | BufferViewType | OwnedBinaryType(_) =>
      if !features.contains("buffer") {
        features.push("buffer")
      }
    Int64Type | UInt64Type =>
      if !features.contains("bigint") {
        features.push("bigint")
      }
    _ => ()
  }
}

///|
fn format_ts_property_name(name : String) -> String {
  if valid_identifier(name) {
    name
  } else {
    Json(name).stringify()
  }
}

///|
fn enum_ts_union(
  def : TypeDefinition,
  variants : Array[Variant],
  input : Bool,
) -> String {
  let plain = variants.all(v => v.parameters.is_empty())
  let tag_key = format_ts_property_name(def.tag_field)
  let alternatives = variants.mapi((idx, v) => {
    let tag = Json(v.js_value.unwrap_or(v.name)).stringify()
    if def.number_enum {
      idx.to_string()
    } else if plain && !def.flat_enum && !def.is_error {
      tag
    } else if def.flat_enum ||
      (def.is_error && v.parameters.all(p => !p.name.is_empty())) {
      if v.parameters.is_empty() {
        "{ \{tag_key}: \{tag} }"
      } else {
        let fields = v.parameters
          .map(p => {
            let prop = format_ts_property_name(p.effective_js_name())
            let optional = if input && p.value_type is OptionType(_) {
              "?"
            } else {
              ""
            }
            let ty = p.ts_type.unwrap_or(p.value_type.typescript(input~))
            "\{prop}\{optional}: \{ty}"
          })
          .join("; ")
        "{ \{tag_key}: \{tag}; \{fields} }"
      }
    } else {
      "{ \{tag_key}: " +
      tag +
      "; args: [" +
      v.parameters.map(p => p.value_type.typescript(input~)).join(", ") +
      "] }"
    }
  })
  alternatives.join(" | ")
}

///|
fn declarations_types(
  types : Array[TypeDefinition],
  error_types~ : Array[TypeDefinition] = [],
) -> String {
  let out = StringBuilder()
  for def in types {
    for input in [true, false] {
      let name = def.name + (if input { "$Input" } else { "" })
      out.write_string(jsdoc(def.documentation))
      match def.shape {
        StructShape(fields) => {
          out.write_string("export interface \{name} {\n")
          for field in fields {
            let prop = format_ts_property_name(field.effective_js_name())
            let optional = if input && field.value_type is OptionType(_) {
              "?"
            } else {
              ""
            }
            let ty = field.ts_type.unwrap_or(
              field.value_type.typescript(input~),
            )
            out.write_string("  \{prop}\{optional}: \{ty};\n")
          }
          out.write_string("}\n\n")
        }
        EnumShape(variants) =>
          out.write_string(
            "export type \{name} = " +
            enum_ts_union(def, variants, input) +
            ";\n\n",
          )
      }
    }
  }
  for def in error_types {
    if def.shape is EnumShape(variants) {
      out.write_string(jsdoc(def.documentation))
      out.write_string(
        "export type \{def.name}Data = " +
        enum_ts_union(def, variants, false) +
        ";\n",
      )
      out.write_string(
        "export function is\{def.name}(err: unknown): err is Error & { code: string; data: \{def.name}Data };\n\n",
      )
    }
  }
  out.to_string()
}
