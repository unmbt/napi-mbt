///|
pub(all) struct Parameter {
  name : String
  js_name : String?
  ts_type : String?
  value_type : ValueType
  label : ParameterLabel
}

///|
fn Parameter::effective_js_name(self : Parameter) -> String {
  self.js_name.unwrap_or(self.name)
}

///|
pub(all) struct ParsedExport {
  source_name : String
  export_name : String
  parameters : Array[Parameter]
  return_type : ValueType
  throws : Bool
  error_type : String?
  as_result : Bool
  is_async : Bool
  ns : String?
  ts_args_type : String?
  ts_return_type : String?
  skip_typescript : Bool
  filename : String
  line : Int32
  binding : BindingKind
  documentation : Array[String]
}

///|
pub(all) struct ParsedSource {
  exports : Array[ParsedExport]
  constants : Array[ParsedConst]
  features : Array[String]
  types : Array[TypeDefinition]
  error_types : Array[TypeDefinition]
  classes : Array[ParsedClass]
  module_exports : ParsedExport?
}

///|
fn valid_identifier(value : String) -> Bool {
  if value.is_empty() {
    return false
  }
  for i, c in value {
    if !((c >= 'a' && c <= 'z') ||
      (c >= 'A' && c <= 'Z') ||
      c == '_' ||
      (i > 0 && c >= '0' && c <= '9')) {
      return false
    }
  }
  true
}

///|
fn valid_export(value : String) -> Bool {
  let reserved = "auto break case char const continue default do double else enum extern float for goto if int long register return short signed sizeof static struct switch typedef union unsigned void volatile while inline restrict _Bool _Complex _Imaginary await catch class debugger delete export extends finally function import in instanceof let new super this throw try typeof var with yield implements interface package private protected public null true false"
  valid_identifier(value) && !reserved.split(" ").any(word => word == value)
}

///|
fn child(node : @syntax.Node, kind : String) -> @syntax.Node? {
  for item in node.children() {
    if item.kind() == kind {
      return Some(item)
    }
  }
  None
}

///|
fn syntax_error_line(node : @syntax.Node) -> Int32 {
  for item in node.children() {
    if item.has_error() || item.is_error() {
      return syntax_error_line(item)
    }
  }
  node.line()
}

///|
fn find_type_annotation(node : @syntax.Node) -> @syntax.Node? {
  for item in node.children() {
    if item.kind() == "type_annotation" {
      return Some(item)
    }
    if item.kind() == "positional_parameter" ||
      item.kind() == "labelled_parameter" ||
      item.kind() == "optional_parameter" ||
      item.kind() == "optional_parameter_with_default" {
      if find_type_annotation(item) is Some(found) {
        return Some(found)
      }
    }
  }
  None
}

///|
fn find_type_child(node : @syntax.Node) -> @syntax.Node? {
  for item in node.children() {
    if item.kind() == "type_annotation" || is_type_cst_node(item.kind()) {
      return Some(item)
    }
  }
  None
}

///|
fn parse_function(
  node : @syntax.Node,
  filename : String,
  runtime_alias~ : String = "napi",
) -> ParsedExport? raise {
  let attrs = match child(node, "attributes") {
    Some(attributes) =>
      attributes
      .children()
      .filter(attr => attr.tokens() is ["#", "export_name", ..])
    None => []
  }
  let name_node = child(node, "function_identifier")
  let source_name = name_node.map(n => n.tokens().join("")).unwrap_or("")
  let doc_meta = parse_function_doc_meta(
    node,
    source_name,
    "\{filename}:\{node.line()}",
  )
  if attrs.is_empty() && doc_meta.export_name is None {
    return None
  }
  if attrs.length() > 1 {
    fail("\{filename}:\{node.line()}: duplicate #export_name")
  }
  if !attrs.is_empty() && doc_meta.export_name is Some(_) {
    fail("\{filename}:\{node.line()}: cannot combine #export_name and @napi fn")
  }
  let (export_name, line) = if !attrs.is_empty() {
    let attr = attrs[0]
    let location = "\{filename}:\{attr.line()}"
    if !child(node, "visibility")
      .map(v => v.tokens().contains("pub"))
      .unwrap_or(false) {
      fail("\{location}: #export_name requires a public function")
    }
    let text = attr.tokens().join("")
    guard text.find("(") is Some(begin) && text.has_suffix(")") else {
      fail("\{location}: malformed #export_name")
    }
    let raw = text[begin + 1:text.length() - 1].trim().to_owned()
    guard @json.parse(raw) is String(export_name) && valid_export(export_name) else {
      fail("\{location}: invalid export name")
    }
    (export_name, attr.line())
  } else {
    let export_name = doc_meta.export_name.unwrap()
    let location = "\{filename}:\{node.line()}"
    if !child(node, "visibility")
      .map(v => v.tokens().contains("pub"))
      .unwrap_or(false) {
      fail("\{location}: @napi export requires a public function")
    }
    if !valid_export(export_name) {
      fail("\{location}: invalid export name \{export_name}")
    }
    (export_name, node.line())
  }
  let parsed = parse_signature(
    node,
    filename,
    export_name,
    line,
    FunctionBinding,
    runtime_alias~,
  )
  Some({
    ..parsed,
    as_result: doc_meta.as_result,
    ns: doc_meta.ns,
    ts_args_type: doc_meta.ts_args_type,
    ts_return_type: doc_meta.ts_return_type,
    skip_typescript: doc_meta.skip_typescript,
  })
}

///|
fn parse_const_definition(
  node : @syntax.Node,
  filename : String,
  runtime_alias~ : String = "napi",
) -> ParsedConst? raise {
  let location = "\{filename}:\{node.line()}"
  let directives = napi_directives(node.documentation())
  if directives.is_empty() {
    return None
  }
  let mut is_const = false
  let mut custom_name : String? = None
  let mut ns_val : String? = None
  let mut ts_type : String? = None
  let mut skip_typescript = false
  for directive in directives {
    let (keyword, arg) = parse_directive_call(directive, location)
    match keyword {
      "const" => {
        if is_const {
          fail("\{location}: duplicate @napi const directive")
        }
        is_const = true
        custom_name = arg
      }
      "namespace" => {
        guard arg is Some(ns) && valid_export(ns) else {
          fail("\{location}: @napi namespace requires a valid identifier")
        }
        ns_val = Some(ns)
      }
      "ts_type" => {
        guard arg is Some(t) else {
          fail("\{location}: @napi ts_type requires a string literal")
        }
        ts_type = Some(t)
      }
      "skip_typescript" => {
        if arg is Some(_) {
          fail("\{location}: @napi skip_typescript does not accept an argument")
        }
        skip_typescript = true
      }
      _ =>
        fail("\{location}: unsupported @napi directive on const: \{directive}")
    }
  }
  if !is_const {
    return None
  }
  let mut is_pub = child(node, "visibility")
    .map(v => v.tokens().contains("pub"))
    .unwrap_or(false) ||
    child(node, "pub") is Some(_)
  if !is_pub {
    for tok in node.tokens() {
      if tok == "const" {
        break
      }
      if tok == "pub" {
        is_pub = true
        break
      }
    }
  }
  if !is_pub {
    fail("\{location}: @napi const requires a public constant")
  }
  let mut source_name = ""
  for item in node.children() {
    let k = item.kind()
    if k == "uppercase_identifier" || k == "identifier" {
      source_name = item.text()
      break
    }
  }
  if !valid_identifier(source_name) {
    fail("\{location}: unable to read constant name")
  }
  let export_name = custom_name.unwrap_or(source_name)
  if !valid_export(export_name) {
    fail("\{location}: invalid exported constant name \{export_name}")
  }
  let type_node = find_type_annotation(node)
  guard type_node is Some(type_node) else {
    fail(
      "\{location}: @napi const \{source_name} requires an explicit type annotation",
    )
  }
  let value_type = parse_type_node(type_node, location, false, runtime_alias~)
  match value_type {
    IntType
    | UIntType
    | FloatType
    | DoubleType
    | Int64Type
    | UInt64Type
    | BoolType
    | StringType => ()
    _ =>
      fail(
        "\{location}: @napi const only supports primitive scalar and String constants",
      )
  }
  Some({
    source_name,
    export_name,
    value_type,
    ns: ns_val,
    ts_type,
    skip_typescript,
    filename,
    line: node.line(),
    documentation: node.documentation(),
  })
}

///|
fn parse_signature(
  node : @syntax.Node,
  filename : String,
  export_name : String,
  line : Int32,
  binding : BindingKind,
  runtime_alias~ : String = "napi",
  self_type~ : String? = None,
) -> ParsedExport raise {
  let location = "\{filename}:\{line}"
  let name = child(node, "function_identifier")
  guard name is Some(name) && child(node, "parameters") is Some(params) else {
    fail("\{location}: expected an ordinary function")
  }
  let parameters = []
  for p in params.children() {
    if p.kind() != "parameter" {
      continue
    }
    let text = p.tokens().join("")
    let type_node = find_type_annotation(p)
    if type_node is None {
      if text == "self" && self_type is Some(owner_type) {
        parameters.push({
          name: "self",
          js_name: None,
          ts_type: None,
          value_type: NamedType(owner_type),
          label: Positional,
        })
        continue
      }
      fail("\{location}: parameter must have a type")
    }
    guard text.find(":") is Some(colon) else {
      fail("\{location}: parameter must have a type")
    }
    let lhs = text[:colon].trim().to_owned()
    let (label, param_name) = if lhs.has_suffix("~") {
      (Labeled, lhs[:lhs.length() - 1].trim().to_owned())
    } else if lhs.has_suffix("?") {
      (OptionalLabeled, lhs[:lhs.length() - 1].trim().to_owned())
    } else {
      (Positional, lhs)
    }
    if !valid_identifier(param_name) {
      fail("\{location}: unsupported parameter \{text}")
    }
    let raw_rhs = text[colon + 1:].trim().to_owned()
    let mut has_default = false
    let mut depth = 0
    for c in raw_rhs {
      if c == '(' || c == '[' {
        depth += 1
      } else if c == ')' || c == ']' {
        depth -= 1
      } else if depth == 0 && c == '=' {
        has_default = true
        break
      }
    }
    if has_default && !(label is OptionalLabeled) {
      fail("\{location}: default value requires optional parameter \{lhs}")
    }
    let parsed_type = parse_type_node(
      type_node.unwrap(),
      location,
      true,
      runtime_alias~,
      self_type~,
    )
    let value_type = if label is OptionalLabeled {
      if parsed_type is (EnvType | BufferViewType) {
        fail(
          "\{location}: optional parameter \{param_name} cannot have type \{type_node.unwrap().text()}",
        )
      }
      OptionType(parsed_type)
    } else {
      parsed_type
    }
    parameters.push({
      name: param_name,
      js_name: None,
      ts_type: None,
      value_type,
      label,
    })
  }
  let mut throws = false
  let mut error_type : String? = None
  if child(node, "error_annotation") is Some(err_node) {
    let (t, e) = parse_error_annotation(err_node)
    throws = t
    error_type = e
  }
  let return_type = match child(node, "return_type") {
    None => UnitType
    Some(ret_node) => {
      let (t, e) = parse_return_type_error(ret_node)
      if t {
        throws = true
      }
      if e is Some(_) {
        error_type = e
      }
      match find_type_child(ret_node) {
        Some(t_node) =>
          parse_type_node(t_node, location, false, runtime_alias~, self_type~)
        None => UnitType
      }
    }
  }
  let mut is_async = false
  for token in node.tokens() {
    if token == "fn" {
      break
    }
    if token == "async" {
      is_async = true
    }
  }
  if child(node, "type_parameters") is Some(_) {
    fail("\{location}: generic exports are unsupported")
  }
  if is_async &&
    binding is (ConstructorBinding(_) | GetterBinding(_) | SetterBinding(_)) {
    fail("\{location}: constructors and accessors must be synchronous")
  }
  let doc_meta = parse_function_doc_meta(node, name.tokens().join(""), location)
  if doc_meta.as_result &&
    binding
    is (ConstructorBinding(_)
    | GetterBinding(_)
    | SetterBinding(_)
    | FinalizerBinding(_)) {
    fail(
      "\{location}: @napi result is not supported on constructors, accessors, or finalizers",
    )
  }
  {
    source_name: name.tokens().join(""),
    export_name,
    parameters,
    return_type,
    throws,
    error_type,
    as_result: doc_meta.as_result,
    is_async,
    ns: None,
    ts_args_type: doc_meta.ts_args_type,
    ts_return_type: doc_meta.ts_return_type,
    skip_typescript: doc_meta.skip_typescript,
    filename,
    line,
    binding,
    documentation: node.documentation(),
  }
}

///|
fn visit(
  node : @syntax.Node,
  filename : String,
  exports : Array[ParsedExport],
  constants : Array[ParsedConst],
  features : Array[String],
  runtime_alias~ : String = "napi",
) -> Unit raise {
  let kind = node.kind()
  if kind.contains("comment") || kind.contains("string") {
    return
  }
  if kind == "function_definition" {
    if parse_function(node, filename, runtime_alias~) is Some(item) {
      exports.push(item)
    }
  }
  if kind == "const_definition" {
    if parse_const_definition(node, filename, runtime_alias~) is Some(item) {
      constants.push(item)
    }
  }
  if kind == "identifier" ||
    kind == "function_identifier" ||
    kind == "lowercase_identifier" {
    let text = node.text()
    for feature in ["threadsafe_function", "bigint", "promise", "async"] {
      if text.has_prefix("napi_") &&
        text.contains(feature) &&
        !features.contains(feature) {
        features.push(feature)
      }
    }
  }
  for item in node.children() {
    visit(item, filename, exports, constants, features, runtime_alias~)
  }
}

///|
/// Parse complete MoonBit syntax, then validate the supported exported signatures.
pub fn parse_source(source : String, filename : String) -> ParsedSource raise {
  parse_sources([(filename, source)])
}

///|
/// Resolve all exported types across the package before rendering any output.
pub fn parse_sources(
  sources : Array[(String, String)],
  classes~ : Array[ClassConfig] = [],
  module_exports~ : String? = None,
  runtime_alias~ : String = "napi",
) -> ParsedSource raise {
  let exports = []
  let constants = []
  let features = []
  let declarations : Map[String, (@syntax.Node, String)] = Map([])
  let error_declarations : Map[String, (@syntax.Node, String)] = Map([])
  let functions : Map[String, (@syntax.Node, String)] = Map([])
  for (filename, source) in sources {
    let tree = @syntax.parse(source.replace_all(old="\r\n", new="\n"))
    if tree.has_error() {
      fail("\{filename}:\{syntax_error_line(tree)}: MoonBit syntax error")
    }
    for node in tree.children() {
      if node.kind() == "function_definition" {
        if child(node, "function_identifier") is Some(name) {
          functions[name.tokens().join("")] = (node, filename)
        }
      }
      if node.kind() == "struct_definition" || node.kind() == "enum_definition" {
        if child(node, "identifier") is Some(name) {
          let name = name.text()
          if declarations.contains(name) {
            fail("\{filename}:\{node.line()}: duplicate type \{name}")
          }
          declarations[name] = (node, filename)
        }
      }
      if node.kind() == "error_type_definition" {
        if child(node, "identifier") is Some(name) {
          let name = name.text()
          if error_declarations.contains(name) {
            fail("\{filename}:\{node.line()}: duplicate suberror \{name}")
          }
          error_declarations[name] = (node, filename)
        }
      }
    }
    visit(tree, filename, exports, constants, features, runtime_alias~)
  }
  let (all_classes, resolved_hook_name, _) = collect_doc_directives(
    declarations, error_declarations, functions, classes, module_exports,
  )
  let resolved_hook = match resolved_hook_name {
    None => None
    Some(hook_name) => {
      guard functions.get(hook_name) is Some((node, filename)) else {
        fail("Unknown moduleExports function: \{hook_name}")
      }
      if !child(node, "visibility")
        .map(v => v.tokens().contains("pub"))
        .unwrap_or(false) {
        fail(
          "\{filename}:\{node.line()}: moduleExports requires a public function",
        )
      }
      let has_export_name = match child(node, "attributes") {
        Some(attributes) =>
          attributes
          .children()
          .any(attr => attr.tokens() is ["#", "export_name", ..])
        None => false
      }
      if has_export_name {
        fail(
          "\{filename}:\{node.line()}: moduleExports function cannot also use #export_name",
        )
      }
      let parsed = parse_signature(
        node,
        filename,
        "napi_mbt_module_exports",
        node.line(),
        FunctionBinding,
        runtime_alias~,
      )
      if parsed.is_async {
        fail(
          "\{filename}:\{node.line()}: moduleExports hook must be synchronous",
        )
      }
      guard parsed.parameters
        is [
          { value_type: EnvType, label: Positional, .. },
          { value_type: ObjectValueType, label: Positional, .. },
        ] &&
        parsed.return_type is UnitType else {
        fail(
          "\{filename}:\{node.line()}: moduleExports hook must have signature (NapiEnv, NapiObject) -> Unit",
        )
      }
      Some(parsed)
    }
  }
  let types : Array[TypeDefinition] = []
  let error_types : Array[TypeDefinition] = []
  for i, item in exports {
    exports[i] = class_function(item, all_classes)
  }
  let parsed = {
    exports,
    constants,
    features,
    types,
    error_types,
    classes: parse_classes(all_classes, functions, declarations, runtime_alias~),
    module_exports: resolved_hook,
  }
  if !all_classes.is_empty() {
    features.push("class")
  }
  for c in constants {
    resolve_type(
      c.value_type,
      declarations,
      types,
      features,
      "\{c.filename}:\{c.line}",
      all_classes,
      runtime_alias~,
    )
  }
  for item in parsed.all_functions() {
    let location = "\{item.filename}:\{item.line}"
    if item.is_async && !features.contains("async") {
      features.push("async")
    }
    for p in item.parameters {
      resolve_type(
        p.value_type,
        declarations,
        types,
        features,
        location,
        all_classes,
        runtime_alias~,
      )
    }
    resolve_type(
      item.return_type,
      declarations,
      types,
      features,
      location,
      all_classes,
      runtime_alias~,
    )
    if item.error_type is Some(err_name) {
      if error_declarations.get(err_name) is Some((err_node, err_file)) {
        if !error_types.any(e => e.name == err_name) {
          let def = definition(
            err_node,
            err_file,
            all_classes,
            runtime_alias~,
            is_error=true,
          )
          error_types.push(def)
          let fields = match def.shape {
            StructShape(fields) => fields
            EnumShape(variants) => variants.map(v => v.parameters).flatten()
          }
          for field in fields {
            if field.value_type is BufferViewType {
              fail(
                "\{err_file}:\{def.line}: borrowed BufferView cannot be stored in suberror",
              )
            }
            resolve_type(
              field.value_type,
              declarations,
              types,
              features,
              "\{err_file}:\{def.line}",
              all_classes,
              runtime_alias~,
            )
          }
        }
      }
    }
  }
  for item in parsed.all_functions() {
    if item.is_async {
      for p in item.parameters {
        if borrowed_type(p.value_type, types, []) {
          fail(
            "\{item.filename}:\{item.line}: BufferView cannot cross an async boundary; use Bytes",
          )
        }
      }
      if borrowed_type(item.return_type, types, []) {
        fail(
          "\{item.filename}:\{item.line}: BufferView cannot cross an async boundary; use Bytes",
        )
      }
    }
  }
  parsed
}
