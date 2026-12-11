///|
/// Owned binary inputs and outputs have independent backing stores.
#export_name("int8")
pub fn int8(value : @napi.NapiInt8Array) -> @napi.NapiInt8Array { value }

///|
#export_name("uint8")
pub fn uint8(value : @napi.NapiUint8Array) -> @napi.NapiUint8Array { value }

///|
#export_name("clamped")
pub fn clamped(value : @napi.NapiUint8ClampedArray) -> @napi.NapiUint8ClampedArray { value }

///|
#export_name("int16")
pub fn int16(value : @napi.NapiInt16Array) -> @napi.NapiInt16Array { value }

///|
#export_name("uint16")
pub fn uint16(value : @napi.NapiUint16Array) -> @napi.NapiUint16Array { value }

///|
#export_name("int32")
pub fn int32(value : @napi.NapiInt32Array) -> @napi.NapiInt32Array { value }

///|
#export_name("uint32")
pub fn uint32(value : @napi.NapiUint32Array) -> @napi.NapiUint32Array { value }

///|
#export_name("float32")
pub fn float32(value : @napi.NapiFloat32Array) -> @napi.NapiFloat32Array { value }

///|
#export_name("float64")
pub fn float64(value : @napi.NapiFloat64Array) -> @napi.NapiFloat64Array { value }

///|
#export_name("arrayBuffer")
pub fn array_buffer(value : @napi.NapiArrayBuffer) -> @napi.NapiArrayBuffer { value }
