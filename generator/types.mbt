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
        "IterableIterator<" + inner.typescript() + ">"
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
        "> })"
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
      (if input { "" } else { " & { dispose(): void }" }) +
      ")"
    }
  }
}

///|
fn parse_value_type(
  text : String,
  location : String,
  parameter : Bool,
  runtime_alias~ : String = "napi",
) -> ValueType raise {
  let mut text = text.replace_all(old=" ", new="")
  while text.has_prefix("(") && matching_paren(text) == text.length() - 1 {
    let items = split_type_arguments(text[1:text.length() - 1].to_owned())
    if items.length() > 1 {
      return TupleType(
        items.map(t => parse_value_type(t, location, true, runtime_alias~)),
      )
    }
    text = text[1:text.length() - 1].to_owned()
  }
  if !runtime_alias.is_empty() {
    let prefix = "@" + runtime_alias + "."
    if text.has_prefix(prefix) {
      text = text[prefix.length():].to_owned()
    }
  }
  if text.has_prefix("@napi.") {
    text = text[6:].to_owned()
  }
  if text.has_prefix("(") {
    let close = matching_paren(text)
    if close > 0 && text[close + 1:].has_prefix("->") {
      let args = text[1:close].to_owned()
      let mut result = text[close + 3:].to_owned()
      let throws = result.has_suffix("raise")
      if throws {
        result = result[:result.length() - 5].to_owned()
      }
      let params = split_type_arguments(args).map(t => {
        parse_value_type(t, location, true, runtime_alias~)
      })
      return CallbackType(
        params,
        parse_value_type(result, location, false, runtime_alias~),
        throws,
      )
    }
  }
  if text.has_suffix("?") {
    let inner = parse_value_type(
      text[:text.length() - 1].to_owned(),
      location,
      true,
      runtime_alias~,
    )
    if inner is BufferViewType {
      fail("\{location}: borrowed BufferView cannot be nested")
    }
    return OptionType(inner)
  }
  if text.has_prefix("NapiEither[") && text.has_suffix("]") {
    let args = split_type_arguments(text[11:text.length() - 1].to_owned())
    guard args is [left, right] else {
      fail("\{location}: NapiEither requires two type arguments")
    }
    return EitherType(
      parse_value_type(left, location, true, runtime_alias~),
      parse_value_type(right, location, true, runtime_alias~),
    )
  }
  if text.has_prefix("Map[") && text.has_suffix("]") {
    let args = split_type_arguments(text[4:text.length() - 1].to_owned())
    guard args is ["String", value] else {
      fail("\{location}: exported Map keys must be String")
    }
    return MapType(parse_value_type(value, location, true, runtime_alias~))
  }
  for
    prefix in [
      "Option[", "Array[", "NapiSet[", "NapiIterator[", "NapiJsPromise[", "NapiAsyncIterator[",
    ] {
    if text.has_prefix(prefix) && text.has_suffix("]") {
      let inner = parse_value_type(
        text[prefix.length():text.length() - 1].to_owned(),
        location,
        true,
        runtime_alias~,
      )
      if inner is BufferViewType {
        fail("\{location}: borrowed BufferView cannot be nested")
      }
      return if prefix == "Option[" {
        OptionType(inner)
      } else if prefix == "NapiSet[" {
        SetType(inner)
      } else if prefix == "NapiIterator[" {
        IteratorType(inner)
      } else if prefix == "NapiJsPromise[" {
        JsPromiseType(inner)
      } else if prefix == "NapiAsyncIterator[" {
        AsyncIteratorType(inner)
      } else {
        ArrayType(inner)
      }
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
}
