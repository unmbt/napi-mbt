///|
/// Owned data copied from/to JavaScript. No JavaScript handles or borrowed storage.
pub struct NapiUint8Array {
  priv data : FixedArray[Byte]
}

///|
pub fn NapiUint8Array::new(values : Array[Byte]) -> NapiUint8Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiUint8Array::length(self : NapiUint8Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiUint8Array::to_array(self : NapiUint8Array) -> Array[Byte] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiUint8Array::from_fixed_array(
  data : FixedArray[Byte],
) -> NapiUint8Array {
  { data, }
}

///|
pub fn NapiUint8Array::as_fixed_array(
  self : NapiUint8Array,
) -> FixedArray[Byte] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiUint8Array::at(self : NapiUint8Array, index : Int32) -> Byte {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiUint8Array::set(
  self : NapiUint8Array,
  index : Int32,
  value : Byte,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiUint8Array::iter(self : NapiUint8Array) -> Iter[Byte] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Uint8Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Byte] = "moonbit_napi_read_Uint8Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Uint8Array(
  env : NapiEnv,
  data : FixedArray[Byte],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Uint8Array"

///|
pub fn get_NapiUint8Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiUint8Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Uint8Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Uint8Array")
  { data, }
}

///|
pub fn set_NapiUint8Array(
  env : NapiEnv,
  value : NapiUint8Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Uint8Array(env, value.data, result),
    b"Writing owned Uint8Array",
  )
  result.val
}

///|
/// Owned data copied from/to JavaScript. No JavaScript handles or borrowed storage.
pub struct NapiInt32Array {
  priv data : FixedArray[Int32]
}

///|
pub fn NapiInt32Array::new(values : Array[Int32]) -> NapiInt32Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiInt32Array::length(self : NapiInt32Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiInt32Array::to_array(self : NapiInt32Array) -> Array[Int32] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiInt32Array::from_fixed_array(
  data : FixedArray[Int32],
) -> NapiInt32Array {
  { data, }
}

///|
pub fn NapiInt32Array::as_fixed_array(
  self : NapiInt32Array,
) -> FixedArray[Int32] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiInt32Array::at(self : NapiInt32Array, index : Int32) -> Int32 {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiInt32Array::set(
  self : NapiInt32Array,
  index : Int32,
  value : Int32,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiInt32Array::iter(self : NapiInt32Array) -> Iter[Int32] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Int32Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Int32] = "moonbit_napi_read_Int32Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Int32Array(
  env : NapiEnv,
  data : FixedArray[Int32],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Int32Array"

///|
pub fn get_NapiInt32Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiInt32Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Int32Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Int32Array")
  { data, }
}

///|
pub fn set_NapiInt32Array(
  env : NapiEnv,
  value : NapiInt32Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Int32Array(env, value.data, result),
    b"Writing owned Int32Array",
  )
  result.val
}

///|
/// Owned data copied from/to JavaScript. No JavaScript handles or borrowed storage.
pub struct NapiUint32Array {
  priv data : FixedArray[UInt32]
}

///|
pub fn NapiUint32Array::new(values : Array[UInt32]) -> NapiUint32Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiUint32Array::length(self : NapiUint32Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiUint32Array::to_array(self : NapiUint32Array) -> Array[UInt32] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiUint32Array::from_fixed_array(
  data : FixedArray[UInt32],
) -> NapiUint32Array {
  { data, }
}

///|
pub fn NapiUint32Array::as_fixed_array(
  self : NapiUint32Array,
) -> FixedArray[UInt32] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiUint32Array::at(self : NapiUint32Array, index : Int32) -> UInt32 {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiUint32Array::set(
  self : NapiUint32Array,
  index : Int32,
  value : UInt32,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiUint32Array::iter(self : NapiUint32Array) -> Iter[UInt32] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Uint32Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[UInt32] = "moonbit_napi_read_Uint32Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Uint32Array(
  env : NapiEnv,
  data : FixedArray[UInt32],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Uint32Array"

///|
pub fn get_NapiUint32Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiUint32Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Uint32Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Uint32Array")
  { data, }
}

///|
pub fn set_NapiUint32Array(
  env : NapiEnv,
  value : NapiUint32Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Uint32Array(env, value.data, result),
    b"Writing owned Uint32Array",
  )
  result.val
}

///|
/// Owned data copied from/to JavaScript. No JavaScript handles or borrowed storage.
pub struct NapiFloat32Array {
  priv data : FixedArray[Float]
}

///|
pub fn NapiFloat32Array::new(values : Array[Float]) -> NapiFloat32Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiFloat32Array::length(self : NapiFloat32Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiFloat32Array::to_array(self : NapiFloat32Array) -> Array[Float] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiFloat32Array::from_fixed_array(
  data : FixedArray[Float],
) -> NapiFloat32Array {
  { data, }
}

///|
pub fn NapiFloat32Array::as_fixed_array(
  self : NapiFloat32Array,
) -> FixedArray[Float] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiFloat32Array::at(self : NapiFloat32Array, index : Int32) -> Float {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiFloat32Array::set(
  self : NapiFloat32Array,
  index : Int32,
  value : Float,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiFloat32Array::iter(self : NapiFloat32Array) -> Iter[Float] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Float32Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Float] = "moonbit_napi_read_Float32Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Float32Array(
  env : NapiEnv,
  data : FixedArray[Float],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Float32Array"

///|
pub fn get_NapiFloat32Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiFloat32Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Float32Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Float32Array")
  { data, }
}

///|
pub fn set_NapiFloat32Array(
  env : NapiEnv,
  value : NapiFloat32Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Float32Array(env, value.data, result),
    b"Writing owned Float32Array",
  )
  result.val
}

///|
/// Owned data copied from/to JavaScript. No JavaScript handles or borrowed storage.
pub struct NapiFloat64Array {
  priv data : FixedArray[Double]
}

///|
pub fn NapiFloat64Array::new(values : Array[Double]) -> NapiFloat64Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiFloat64Array::length(self : NapiFloat64Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiFloat64Array::to_array(self : NapiFloat64Array) -> Array[Double] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiFloat64Array::from_fixed_array(
  data : FixedArray[Double],
) -> NapiFloat64Array {
  { data, }
}

///|
pub fn NapiFloat64Array::as_fixed_array(
  self : NapiFloat64Array,
) -> FixedArray[Double] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiFloat64Array::at(self : NapiFloat64Array, index : Int32) -> Double {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiFloat64Array::set(
  self : NapiFloat64Array,
  index : Int32,
  value : Double,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiFloat64Array::iter(self : NapiFloat64Array) -> Iter[Double] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Float64Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Double] = "moonbit_napi_read_Float64Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Float64Array(
  env : NapiEnv,
  data : FixedArray[Double],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Float64Array"

///|
pub fn get_NapiFloat64Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiFloat64Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Float64Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Float64Array")
  { data, }
}

///|
pub fn set_NapiFloat64Array(
  env : NapiEnv,
  value : NapiFloat64Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Float64Array(env, value.data, result),
    b"Writing owned Float64Array",
  )
  result.val
}

///|
/// Owned signed 8-bit elements copied from/to JavaScript.
pub struct NapiInt8Array {
  priv data : FixedArray[Int32]
}

///|
pub fn NapiInt8Array::new(values : Array[Int32]) -> NapiInt8Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiInt8Array::length(self : NapiInt8Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiInt8Array::to_array(self : NapiInt8Array) -> Array[Int32] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiInt8Array::from_fixed_array(
  data : FixedArray[Int32],
) -> NapiInt8Array {
  { data, }
}

///|
pub fn NapiInt8Array::as_fixed_array(self : NapiInt8Array) -> FixedArray[Int32] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiInt8Array::at(self : NapiInt8Array, index : Int32) -> Int32 {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiInt8Array::set(
  self : NapiInt8Array,
  index : Int32,
  value : Int32,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiInt8Array::iter(self : NapiInt8Array) -> Iter[Int32] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Int8Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Int32] = "moonbit_napi_read_Int8Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Int8Array(
  env : NapiEnv,
  data : FixedArray[Int32],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Int8Array"

///|
pub fn get_NapiInt8Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiInt8Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Int8Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Int8Array")
  { data, }
}

///|
pub fn set_NapiInt8Array(
  env : NapiEnv,
  value : NapiInt8Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Int8Array(env, value.data, result),
    b"Writing owned Int8Array",
  )
  result.val
}

///|
/// Owned unsigned 8-bit clamped elements copied from/to JavaScript.
pub struct NapiUint8ClampedArray {
  priv data : FixedArray[Byte]
}

///|
pub fn NapiUint8ClampedArray::new(
  values : Array[Byte],
) -> NapiUint8ClampedArray {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiUint8ClampedArray::length(self : NapiUint8ClampedArray) -> Int32 {
  self.data.length()
}

///|
pub fn NapiUint8ClampedArray::to_array(
  self : NapiUint8ClampedArray,
) -> Array[Byte] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiUint8ClampedArray::from_fixed_array(
  data : FixedArray[Byte],
) -> NapiUint8ClampedArray {
  { data, }
}

///|
pub fn NapiUint8ClampedArray::as_fixed_array(
  self : NapiUint8ClampedArray,
) -> FixedArray[Byte] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiUint8ClampedArray::at(
  self : NapiUint8ClampedArray,
  index : Int32,
) -> Byte {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiUint8ClampedArray::set(
  self : NapiUint8ClampedArray,
  index : Int32,
  value : Byte,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiUint8ClampedArray::iter(self : NapiUint8ClampedArray) -> Iter[Byte] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Uint8ClampedArray(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Byte] = "moonbit_napi_read_Uint8ClampedArray"

///|
#borrow(data, result)
extern "c" fn napi_write_Uint8ClampedArray(
  env : NapiEnv,
  data : FixedArray[Byte],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Uint8ClampedArray"

///|
pub fn get_NapiUint8ClampedArray(
  env : NapiEnv,
  value : NapiValue,
) -> NapiUint8ClampedArray raise NapiError {
  let status = Ref(0)
  let data = napi_read_Uint8ClampedArray(env, value, status)
  result_from_status(env, status.val, b"Reading owned Uint8ClampedArray")
  { data, }
}

///|
pub fn set_NapiUint8ClampedArray(
  env : NapiEnv,
  value : NapiUint8ClampedArray,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Uint8ClampedArray(env, value.data, result),
    b"Writing owned Uint8ClampedArray",
  )
  result.val
}

///|
/// Owned signed 16-bit elements copied from/to JavaScript.
pub struct NapiInt16Array {
  priv data : FixedArray[Int32]
}

///|
pub fn NapiInt16Array::new(values : Array[Int32]) -> NapiInt16Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiInt16Array::length(self : NapiInt16Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiInt16Array::to_array(self : NapiInt16Array) -> Array[Int32] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiInt16Array::from_fixed_array(
  data : FixedArray[Int32],
) -> NapiInt16Array {
  { data, }
}

///|
pub fn NapiInt16Array::as_fixed_array(
  self : NapiInt16Array,
) -> FixedArray[Int32] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiInt16Array::at(self : NapiInt16Array, index : Int32) -> Int32 {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiInt16Array::set(
  self : NapiInt16Array,
  index : Int32,
  value : Int32,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiInt16Array::iter(self : NapiInt16Array) -> Iter[Int32] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Int16Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Int32] = "moonbit_napi_read_Int16Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Int16Array(
  env : NapiEnv,
  data : FixedArray[Int32],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Int16Array"

///|
pub fn get_NapiInt16Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiInt16Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Int16Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Int16Array")
  { data, }
}

///|
pub fn set_NapiInt16Array(
  env : NapiEnv,
  value : NapiInt16Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Int16Array(env, value.data, result),
    b"Writing owned Int16Array",
  )
  result.val
}

///|
/// Owned unsigned 16-bit elements copied from/to JavaScript.
pub struct NapiUint16Array {
  priv data : FixedArray[UInt32]
}

///|
pub fn NapiUint16Array::new(values : Array[UInt32]) -> NapiUint16Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiUint16Array::length(self : NapiUint16Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiUint16Array::to_array(self : NapiUint16Array) -> Array[UInt32] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiUint16Array::from_fixed_array(
  data : FixedArray[UInt32],
) -> NapiUint16Array {
  { data, }
}

///|
pub fn NapiUint16Array::as_fixed_array(
  self : NapiUint16Array,
) -> FixedArray[UInt32] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiUint16Array::at(self : NapiUint16Array, index : Int32) -> UInt32 {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiUint16Array::set(
  self : NapiUint16Array,
  index : Int32,
  value : UInt32,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiUint16Array::iter(self : NapiUint16Array) -> Iter[UInt32] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_Uint16Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[UInt32] = "moonbit_napi_read_Uint16Array"

///|
#borrow(data, result)
extern "c" fn napi_write_Uint16Array(
  env : NapiEnv,
  data : FixedArray[UInt32],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_Uint16Array"

///|
pub fn get_NapiUint16Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiUint16Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_Uint16Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned Uint16Array")
  { data, }
}

///|
pub fn set_NapiUint16Array(
  env : NapiEnv,
  value : NapiUint16Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_Uint16Array(env, value.data, result),
    b"Writing owned Uint16Array",
  )
  result.val
}

///|
/// Owned signed 64-bit BigInt elements copied from/to JavaScript.
pub struct NapiBigInt64Array {
  priv data : FixedArray[Int64]
}

///|
pub fn NapiBigInt64Array::new(values : Array[Int64]) -> NapiBigInt64Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiBigInt64Array::length(self : NapiBigInt64Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiBigInt64Array::to_array(self : NapiBigInt64Array) -> Array[Int64] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiBigInt64Array::from_fixed_array(
  data : FixedArray[Int64],
) -> NapiBigInt64Array {
  { data, }
}

///|
pub fn NapiBigInt64Array::as_fixed_array(
  self : NapiBigInt64Array,
) -> FixedArray[Int64] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiBigInt64Array::at(self : NapiBigInt64Array, index : Int32) -> Int64 {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiBigInt64Array::set(
  self : NapiBigInt64Array,
  index : Int32,
  value : Int64,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiBigInt64Array::iter(self : NapiBigInt64Array) -> Iter[Int64] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_BigInt64Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[Int64] = "moonbit_napi_read_BigInt64Array"

///|
#borrow(data, result)
extern "c" fn napi_write_BigInt64Array(
  env : NapiEnv,
  data : FixedArray[Int64],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_BigInt64Array"

///|
pub fn get_NapiBigInt64Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiBigInt64Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_BigInt64Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned BigInt64Array")
  { data, }
}

///|
pub fn set_NapiBigInt64Array(
  env : NapiEnv,
  value : NapiBigInt64Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_BigInt64Array(env, value.data, result),
    b"Writing owned BigInt64Array",
  )
  result.val
}

///|
/// Owned unsigned 64-bit BigInt elements copied from/to JavaScript.
pub struct NapiBigUint64Array {
  priv data : FixedArray[UInt64]
}

///|
pub fn NapiBigUint64Array::new(values : Array[UInt64]) -> NapiBigUint64Array {
  { data: FixedArray::makei(values.length(), i => values[i]), }
}

///|
pub fn NapiBigUint64Array::length(self : NapiBigUint64Array) -> Int32 {
  self.data.length()
}

///|
pub fn NapiBigUint64Array::to_array(self : NapiBigUint64Array) -> Array[UInt64] {
  Array::makei(self.data.length(), i => self.data[i])
}

///|
pub fn NapiBigUint64Array::from_fixed_array(
  data : FixedArray[UInt64],
) -> NapiBigUint64Array {
  { data, }
}

///|
pub fn NapiBigUint64Array::as_fixed_array(
  self : NapiBigUint64Array,
) -> FixedArray[UInt64] {
  self.data
}

///|
#alias("_[_]")
pub fn NapiBigUint64Array::at(
  self : NapiBigUint64Array,
  index : Int32,
) -> UInt64 {
  self.data[index]
}

///|
#alias("_[_]=_")
pub fn NapiBigUint64Array::set(
  self : NapiBigUint64Array,
  index : Int32,
  value : UInt64,
) -> Unit {
  self.data[index] = value
}

///|
pub fn NapiBigUint64Array::iter(self : NapiBigUint64Array) -> Iter[UInt64] {
  self.data.iter()
}

///|
#borrow(status)
extern "c" fn napi_read_BigUint64Array(
  env : NapiEnv,
  value : NapiValue,
  status : Ref[Int32],
) -> FixedArray[UInt64] = "moonbit_napi_read_BigUint64Array"

///|
#borrow(data, result)
extern "c" fn napi_write_BigUint64Array(
  env : NapiEnv,
  data : FixedArray[UInt64],
  result : Ref[NapiValue],
) -> Int32 = "moonbit_napi_write_BigUint64Array"

///|
pub fn get_NapiBigUint64Array(
  env : NapiEnv,
  value : NapiValue,
) -> NapiBigUint64Array raise NapiError {
  let status = Ref(0)
  let data = napi_read_BigUint64Array(env, value, status)
  result_from_status(env, status.val, b"Reading owned BigUint64Array")
  { data, }
}

///|
pub fn set_NapiBigUint64Array(
  env : NapiEnv,
  value : NapiBigUint64Array,
) -> NapiValue raise NapiError {
  let result = Ref(moonbit_dummy_napi_value())
  result_from_status(
    env,
    napi_write_BigUint64Array(env, value.data, result),
    b"Writing owned BigUint64Array",
  )
  result.val
}
