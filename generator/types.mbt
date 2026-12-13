///|
pub(all) enum ValueType {
  EnvType
  RawValueType
  ObjectValueType
  FunctionValueType
  ArrayValueType
  ExternalValueType
  IntType
  UIntType
  FloatType
  DateType
  SymbolType
  SetType(ValueType)
  IteratorType(ValueType)
  EitherType(ValueType, ValueType)
  JsonType
  JsPromiseType(ValueType)
  AsyncIteratorType(ValueType)
  OwnedBinaryType(BinaryKind)
  Int64Type
  UInt64Type
  DoubleType
  BoolType
  StringType
  BytesType
  BufferViewType
  UnitType
  OptionType(ValueType)
  ArrayType(ValueType)
  MapType(ValueType)
  TupleType(Array[ValueType])
  NamedType(String)
  ClassType(String, String, Int32)
  CallbackType(Array[ValueType], ValueType, Bool)
}

///|
pub fn ValueType::runtime_name(self : ValueType) -> String {
  match self {
    EnvType => "NapiEnv"
    RawValueType => "NapiValue"
    ObjectValueType => "NapiObject"
    FunctionValueType => "NapiFunction"
    ArrayValueType => "NapiArray"
    ExternalValueType => "NapiExternal"
    IntType => "Int"
    UIntType => "UInt"
    FloatType => "Float"
    DateType => "NapiDate"
    SymbolType => "NapiSymbol"
    SetType(inner) => "NapiSet[" + inner.runtime_name() + "]"
    IteratorType(inner) => "NapiIterator[" + inner.runtime_name() + "]"
    EitherType(a, b) =>
      "NapiEither[" + a.runtime_name() + "," + b.runtime_name() + "]"
    JsonType => "Json"
    JsPromiseType(inner) => "NapiJsPromise[" + inner.runtime_name() + "]"
    AsyncIteratorType(inner) =>
      "NapiAsyncIterator[" + inner.runtime_name() + "]"
    OwnedBinaryType(kind) => "Napi" + kind.javascript()
    Int64Type => "Int64"
    UInt64Type => "UInt64"
    DoubleType => "Double"
    BoolType => "Bool"
    StringType => "String"
    BytesType => "Bytes"
    BufferViewType => "NapiBufferView"
    UnitType => "Unit"
    OptionType(inner) => "Option[" + inner.runtime_name() + "]"
    ArrayType(inner) => "Array[" + inner.runtime_name() + "]"
    MapType(inner) => "Map[String," + inner.runtime_name() + "]"
    TupleType(items) => "(" + items.map(t => t.runtime_name()).join(",") + ")"
    NamedType(name) => name
    ClassType(name, _, _) => name
    CallbackType(params, ret, throws) =>
      "((" +
      params.map(p => p.runtime_name()).join(", ") +
      ") -> " +
      ret.runtime_name() +
      (if throws { " raise" } else { "" }) +
      ")"
  }
}

///|
fn ValueType::moonbit_with(self : ValueType, rt : String) -> String {
  match self {
    EnvType => rt + "NapiEnv"
    RawValueType => rt + "NapiValue"
    ObjectValueType => rt + "NapiObject"
    FunctionValueType => rt + "NapiFunction"
    ArrayValueType => rt + "NapiArray"
    ExternalValueType => rt + "NapiExternal"
    IntType => "Int32"
    DateType => rt + "NapiDate"
    SymbolType => rt + "NapiSymbol"
    BufferViewType => rt + "NapiBufferView"
    OwnedBinaryType(kind) => rt + "Napi" + kind.javascript()
    SetType(inner) => rt + "NapiSet[" + inner.moonbit_with(rt) + "]"
    IteratorType(inner) => rt + "NapiIterator[" + inner.moonbit_with(rt) + "]"
    EitherType(a, b) =>
      rt + "NapiEither[" + a.moonbit_with(rt) + ", " + b.moonbit_with(rt) + "]"
    JsPromiseType(inner) => "NapiJsPromise[" + inner.moonbit_with(rt) + "]"
    AsyncIteratorType(inner) =>
      "NapiAsyncIterator[" + inner.moonbit_with(rt) + "]"
    OptionType(inner) => "Option[" + inner.moonbit_with(rt) + "]"
    ArrayType(inner) => "Array[" + inner.moonbit_with(rt) + "]"
    MapType(inner) => "Map[String, " + inner.moonbit_with(rt) + "]"
    TupleType(items) =>
      "(" + items.map(t => t.moonbit_with(rt)).join(", ") + ")"
    CallbackType(params, ret, throws) =>
      "((" +
      params.map(p => p.moonbit_with(rt)).join(", ") +
      ") -> " +
      ret.moonbit_with(rt) +
      (if throws { " raise" } else { "" }) +
      ")"
    _ => self.runtime_name()
  }
}

///|
fn ValueType::supports_trait(self : ValueType, read : Bool) -> Bool {
  match self {
    IntType
    | UIntType
    | FloatType
    | DoubleType
    | BoolType
    | StringType
    | BytesType
    | Int64Type
    | UInt64Type
    | JsonType
    | DateType
    | SymbolType
    | ObjectValueType
    | FunctionValueType
    | ArrayValueType
    | ExternalValueType
    | OwnedBinaryType(_)
    | NamedType(_)
    | ClassType(_, _, _)
    | UnitType => true
    BufferViewType => read
    OptionType(inner)
    | ArrayType(inner)
    | MapType(inner)
    | SetType(inner)
    | IteratorType(inner) => inner.supports_trait(read)
    EitherType(a, b) => a.supports_trait(read) && b.supports_trait(read)
    TupleType(items) =>
      items.length() >= 2 &&
      items.length() <= 4 &&
      items.all(item => item.supports_trait(read))
    EnvType
    | RawValueType
    | JsPromiseType(_)
    | AsyncIteratorType(_)
    | CallbackType(_, _, _) => false
  }
}

///|
fn ValueType::typescript(self : ValueType, input~ : Bool = false) -> String {
  match self {
    EnvType => "never"
    RawValueType => "unknown"
    ObjectValueType => "object"
    FunctionValueType => "(...args: unknown[]) => unknown"
    ArrayValueType => "unknown[]"
    ExternalValueType => "unknown"
    IntType | UIntType | FloatType | DoubleType => "number"
    DateType => "Date"
    SymbolType => "symbol"
    SetType(inner) => "Set<" + inner.typescript(input~) + ">"
    IteratorType(inner) =>
      if input {
        "Iterable<" + inner.typescript(input~) + ">"
      } else {
        "(IterableIterator<" +
        inner.typescript() +
        "> & { close(): void; [Symbol.dispose](): void })"
      }
    EitherType(a, b) =>
      "(" + a.typescript(input~) + " | " + b.typescript(input~) + ")"
    JsonType => "$NapiJson"
    JsPromiseType(inner) => "Promise<" + inner.typescript(input~) + ">"
    AsyncIteratorType(inner) =>
      if input {
        "(AsyncIterable<" +
        inner.typescript(input~) +
        "> | ReadableStream<" +
        inner.typescript(input~) +
        ">)"
      } else {
        "(AsyncIterableIterator<" +
        inner.typescript() +
        "> & { toReadableStream(options?: { signal?: AbortSignal }): ReadableStream<" +
        inner.typescript() +
        ">; [Symbol.asyncDispose](): Promise<void> })"
      }
    OwnedBinaryType(kind) => kind.javascript()
    Int64Type | UInt64Type => "bigint"
    BoolType => "boolean"
    StringType => "string"
    BytesType | BufferViewType => "$NapiBuffer"
    UnitType => "void"
    OptionType(inner) =>
      "(" +
      inner.typescript(input~) +
      " | null" +
      (if input { " | undefined" } else { "" }) +
      ")"
    ArrayType(inner) => "Array<" + inner.typescript(input~) + ">"
    MapType(inner) => "Record<string, " + inner.typescript(input~) + ">"
    TupleType(items) =>
      "[" + items.map(t => t.typescript(input~)).join(", ") + "]"
    NamedType(name) => name + (if input { "$Input" } else { "" })
    ClassType(_, name, _) => name
    CallbackType(params, ret, _) => {
      let args = params
        .mapi((i, p) => "arg\{i}: " + p.typescript(input=!input))
        .join(", ")
      "(((" +
      args +
      ") => " +
      ret.typescript(input~) +
      ")" +
      (if input {
        ""
      } else {
        " & { dispose(): void; [Symbol.dispose](): void }"
      }) +
      ")"
    }
  }
}

///|
fn strip_runtime_alias(name : String, runtime_alias : String) -> String {
  let mut text = name.replace_all(old=" ", new="")
  if !runtime_alias.is_empty() {
    let prefix = "@" + runtime_alias + "."
    if text.has_prefix(prefix) {
      text = text[prefix.length():].to_owned()
    }
  }
  if text.has_prefix("@napi.") {
    text = text[6:].to_owned()
  }
  text
}

///|
fn parse_simple_type_name(
  raw : String,
  location : String,
  parameter : Bool,
  runtime_alias : String,
  self_type : String?,
) -> ValueType raise {
  let mut text = strip_runtime_alias(raw, runtime_alias)
  if text == "Self" {
    match self_type {
      Some(resolved) => text = resolved
      None => fail("\{location}: Self type is only valid on class members")
    }
  }
  match text {
    "NapiEnv" if parameter => EnvType
    "NapiValue" => RawValueType
    "NapiObject" => ObjectValueType
    "NapiFunction" => FunctionValueType
    "NapiArray" => ArrayValueType
    "NapiExternal" => ExternalValueType
    "Int" | "Int32" => IntType
    "UInt" | "UInt32" => UIntType
    "Float" => FloatType
    "Date" | "NapiDate" => DateType
    "Symbol" | "NapiSymbol" => SymbolType
    "Json" => JsonType
    "NapiInt8Array" => OwnedBinaryType(Int8)
    "NapiUint8Array" => OwnedBinaryType(Uint8)
    "NapiUint8ClampedArray" => OwnedBinaryType(Uint8Clamped)
    "NapiInt16Array" => OwnedBinaryType(Int16)
    "NapiUint16Array" => OwnedBinaryType(Uint16)
    "NapiInt32Array" => OwnedBinaryType(Int32)
    "NapiUint32Array" => OwnedBinaryType(Uint32)
    "NapiFloat32Array" => OwnedBinaryType(Float32)
    "NapiFloat64Array" => OwnedBinaryType(Float64)
    "NapiBigInt64Array" => OwnedBinaryType(BigInt64)
    "NapiBigUint64Array" => OwnedBinaryType(BigUint64)
    "NapiDataView" => OwnedBinaryType(DataView)
    "NapiArrayBuffer" => OwnedBinaryType(ArrayBuffer)
    "Int64" => Int64Type
    "UInt64" => UInt64Type
    "Double" => DoubleType
    "Bool" => BoolType
    "String" => StringType
    "Bytes" => BytesType
    "Unit" if !parameter => UnitType
    "NapiBufferView" if parameter => BufferViewType
    _ if valid_identifier(text) && text != "Unit" && text != "NapiBufferView" =>
      NamedType(text)
    _ => fail("\{location}: unsupported or unresolved exported type \{text}")
  }
}

///|
fn is_type_cst_node(kind : String) -> Bool {
  match kind {
    "tuple_type"
    | "function_type"
    | "parenthesized_type"
    | "apply_type"
    | "option_type"
    | "qualified_type_identifier"
    | "type_name"
    | "type_identifier"
    | "identifier"
    | "trait_object_type" => true
    _ => false
  }
}

///|
fn parse_error_annotation(node : @syntax.Node) -> (Bool, String?) {
  let tokens = node.tokens()
  if tokens.contains("noraise") {
    return (false, None)
  }
  if tokens.contains("raise") || tokens.contains("!") {
    let mut err_name : String? = None
    for item in node.children() {
      let k = item.kind()
      if k == "qualified_type_identifier" ||
        k == "type_identifier" ||
        k == "identifier" ||
        k == "apply_type" ||
        k == "type_name" {
        let name = item.tokens().join("")
        if !name.is_empty() && name != "Error" {
          err_name = Some(name)
        }
        break
      }
    }
    return (true, err_name)
  }
  (false, None)
}

///|
fn parse_return_type_error(ret_node : @syntax.Node) -> (Bool, String?) {
  if child(ret_node, "error_annotation") is Some(err_node) {
    return parse_error_annotation(err_node)
  }
  let type_children = ret_node
    .children()
    .filter(c => is_type_cst_node(c.kind()))
  if type_children.length() >= 2 {
    let err_name = type_children[1].tokens().join("")
    return (
      true,
      if err_name.is_empty() || err_name == "Error" {
        None
      } else {
        Some(err_name)
      },
    )
  }
  if type_children.length() == 1 {
    let ret_tokens = ret_node.tokens()
    let child_tokens = type_children[0].tokens()
    if ret_tokens.length() > child_tokens.length() &&
      ret_tokens[ret_tokens.length() - 1] == "!" {
      return (true, None)
    }
  }
  (false, None)
}

///|
fn parse_type_node(
  node : @syntax.Node,
  location : String,
  parameter : Bool,
  runtime_alias~ : String = "napi",
  self_type~ : String? = None,
) -> ValueType raise {
  let kind = node.kind()
  match kind {
    "type_annotation" | "return_type" => {
      for item in node.children() {
        if is_type_cst_node(item.kind()) {
          return parse_type_node(
            item,
            location,
            parameter,
            runtime_alias~,
            self_type~,
          )
        }
      }
      fail("\{location}: missing type in \{kind}")
    }
    "parenthesized_type" => {
      let type_children = node
        .children()
        .filter(c => is_type_cst_node(c.kind()))
      if type_children.length() == 1 {
        return parse_type_node(
          type_children[0],
          location,
          parameter,
          runtime_alias~,
          self_type~,
        )
      }
      if type_children.length() > 1 {
        return TupleType(
          type_children.map(t => {
            parse_type_node(t, location, true, runtime_alias~, self_type~)
          }),
        )
      }
      fail("\{location}: empty parenthesized type")
    }
    "tuple_type" => {
      let items = node
        .children()
        .filter(c => is_type_cst_node(c.kind()))
        .map(t => parse_type_node(t, location, true, runtime_alias~, self_type~))
      if items.is_empty() {
        fail("\{location}: empty tuple type")
      }
      TupleType(items)
    }
    "option_type" => {
      let type_children = node
        .children()
        .filter(c => is_type_cst_node(c.kind()))
      guard type_children.length() == 1 else {
        fail("\{location}: malformed option type \{node.text()}")
      }
      let inner = parse_type_node(
        type_children[0],
        location,
        true,
        runtime_alias~,
        self_type~,
      )
      if inner is BufferViewType {
        fail("\{location}: borrowed BufferView cannot be nested")
      }
      OptionType(inner)
    }
    "function_type" => {
      if node.tokens() is ["async", ..] {
        fail("\{location}: async callback types are not supported")
      }
      let children = node.children()
      let mut throws = false
      let mut callback_err : String? = None
      let mut ret_node : @syntax.Node? = None
      let param_nodes : Array[@syntax.Node] = []
      for item in children {
        let k = item.kind()
        if k == "error_annotation" {
          let (t, e) = parse_error_annotation(item)
          throws = t
          if e is Some(_) {
            callback_err = e
          }
        } else if k == "return_type" {
          let (t, e) = parse_return_type_error(item)
          if t {
            throws = true
          }
          if e is Some(_) {
            callback_err = e
          }
          ret_node = Some(item)
        } else if k == "parameters" {
          for p in item.children() {
            if p.kind() == "parameter" {
              for sub in p.children() {
                if is_type_cst_node(sub.kind()) ||
                  sub.kind() == "type_annotation" {
                  param_nodes.push(sub)
                  break
                }
              }
            } else if is_type_cst_node(p.kind()) {
              param_nodes.push(p)
            }
          }
        } else if is_type_cst_node(k) {
          param_nodes.push(item)
        }
      }
      if callback_err is Some(en) {
        fail(
          "\{location}: callback types with named error \{en} are not supported; use generic `raise`",
        )
      }
      // If grammar emits flat type children without a return_type wrapper,
      // the last type child is the return type.
      let resolved_ret = match ret_node {
        Some(r) => r
        None => {
          guard !param_nodes.is_empty() else {
            fail("\{location}: malformed function type \{node.text()}")
          }
          param_nodes.pop().unwrap()
        }
      }
      let params = param_nodes.map(p => {
        parse_type_node(p, location, true, runtime_alias~, self_type~)
      })
      let ret = parse_type_node(
        resolved_ret,
        location,
        false,
        runtime_alias~,
        self_type~,
      )
      CallbackType(params, ret, throws)
    }
    "apply_type" => {
      let mut name = ""
      let args : Array[@syntax.Node] = []
      for item in node.children() {
        let k = item.kind()
        if k == "type_arguments" {
          for arg in item.children() {
            if is_type_cst_node(arg.kind()) {
              args.push(arg)
            }
          }
        } else if name.is_empty() &&
          (
            k == "qualified_type_identifier" ||
            k == "type_name" ||
            k == "type_identifier" ||
            k == "identifier"
          ) {
          name = strip_runtime_alias(item.tokens().join(""), runtime_alias)
        }
      }
      if args.is_empty() {
        return parse_simple_type_name(
          if name.is_empty() {
            node.tokens().join("")
          } else {
            name
          },
          location,
          parameter,
          runtime_alias,
          self_type,
        )
      }
      match name {
        "NapiEither" => {
          guard args is [left, right] else {
            fail("\{location}: NapiEither requires two type arguments")
          }
          EitherType(
            parse_type_node(left, location, true, runtime_alias~, self_type~),
            parse_type_node(right, location, true, runtime_alias~, self_type~),
          )
        }
        "Map" => {
          guard args is [key_node, val_node] &&
            key_node.tokens().join("") == "String" else {
            fail("\{location}: exported Map keys must be String")
          }
          MapType(
            parse_type_node(
              val_node,
              location,
              true,
              runtime_alias~,
              self_type~,
            ),
          )
        }
        "Option"
        | "Array"
        | "NapiSet"
        | "NapiIterator"
        | "NapiJsPromise"
        | "NapiAsyncIterator" => {
          guard args is [inner_node] else {
            fail("\{location}: \{name} requires one type argument")
          }
          let inner = parse_type_node(
            inner_node,
            location,
            true,
            runtime_alias~,
            self_type~,
          )
          if inner is BufferViewType {
            fail("\{location}: borrowed BufferView cannot be nested")
          }
          match name {
            "Option" => OptionType(inner)
            "NapiSet" => SetType(inner)
            "NapiIterator" => IteratorType(inner)
            "NapiJsPromise" => JsPromiseType(inner)
            "NapiAsyncIterator" => AsyncIteratorType(inner)
            _ => ArrayType(inner)
          }
        }
        _ => {
          let raw = node.tokens().join("")
          fail("\{location}: unsupported or unresolved exported type \{raw}")
        }
      }
    }
    _ =>
      parse_simple_type_name(
        node.tokens().join(""),
        location,
        parameter,
        runtime_alias,
        self_type,
      )
  }
}

///|
fn parse_value_type(
  text : String,
  location : String,
  parameter : Bool,
  runtime_alias~ : String = "napi",
  self_type~ : String? = None,
) -> ValueType raise {
  let wrapper = "fn _(__x : " + text + ") -> Unit { () }"
  let tree = @syntax.parse(wrapper)
  if !tree.has_error() {
    for def in tree.children() {
      if def.kind() == "function_definition" &&
        child(def, "parameters") is Some(params) {
        for p in params.children() {
          if p.kind() == "parameter" {
            for sub in p.children() {
              if sub.kind() == "type_annotation" || is_type_cst_node(sub.kind()) {
                return parse_type_node(
                  sub,
                  location,
                  parameter,
                  runtime_alias~,
                  self_type~,
                )
              }
            }
          }
        }
      }
    }
  }
  parse_simple_type_name(text, location, parameter, runtime_alias, self_type)
}

///|
pub(all) enum ParameterLabel {
  Positional
  Labeled
  OptionalLabeled
}

///|
pub(all) struct Variant {
  name : String
  parameters : Array[Parameter]
  js_value : String?
}

///|
pub(all) enum TypeShape {
  StructShape(Array[Parameter])
  EnumShape(Array[Variant])
}

///|
pub(all) struct TypeDefinition {
  name : String
  shape : TypeShape
  filename : String
  line : Int32
  documentation : Array[String]
  tag_field : String
  flat_enum : Bool
  number_enum : Bool
  is_error : Bool
  single_constructor : Bool
}

///|
pub(all) struct ParsedConst {
  source_name : String
  export_name : String
  value_type : ValueType
  ns : String?
  ts_type : String?
  skip_typescript : Bool
  filename : String
  line : Int32
  documentation : Array[String]
}
