///|
let active_buffer_views : Ref[Int32] = Ref(0)

///|
pub struct NapiBufferView {
  env : NapiEnv
  value : NapiValue
  priv data : UnmanagedBuffer
  priv len : Int32
  mut is_alive : Bool
}

///|
fn NapiBufferView::validate(
  self : NapiBufferView,
) -> (UnmanagedBuffer, Int32) raise NapiError {
  if !self.is_alive {
    raise napi_failure(
      1,
      Error,
      "ERR_NAPI_BUFFER_EXPIRED",
      "Buffer view is no longer valid",
    )
  }
  (self.data, self.len)
}

///|
pub fn NapiBufferView::to_bytes(self : NapiBufferView) -> Bytes raise NapiError {
  let (buf, len) = self.validate()
  napi_copy_bytes(buf, len)
}

///|
pub fn NapiBufferView::copy_from_bytes(
  self : NapiBufferView,
  src : Bytes,
  offset~ : Int32 = 0,
) -> Unit raise NapiError {
  let (buf, len) = self.validate()
  let src_len = src.length()
  if offset < 0 || src_len > len - offset {
    raise napi_failure(
      1,
      RangeError,
      "ERR_NAPI_BUFFER_BOUNDS",
      "Buffer view out of bounds",
    )
  }
  buf.copy_from_bytes(offset, src, src_len)
}

///|
pub fn NapiBufferView::length(self : NapiBufferView) -> Int32 raise NapiError {
  self.validate().1
}

///|
pub fn NapiBufferView::load8(
  self : NapiBufferView,
  offset : Int32,
) -> Int32 raise NapiError {
  let (buf, len) = self.validate()
  if offset < 0 || offset >= len {
    raise napi_failure(
      1,
      RangeError,
      "ERR_NAPI_BUFFER_BOUNDS",
      "Buffer view out of bounds",
    )
  }
  buf.load8(offset)
}

///|
pub fn NapiBufferView::store8(
  self : NapiBufferView,
  offset : Int32,
  val : Int32,
) -> Unit raise NapiError {
  let (buf, len) = self.validate()
  if offset < 0 || offset >= len {
    raise napi_failure(
      1,
      RangeError,
      "ERR_NAPI_BUFFER_BOUNDS",
      "Buffer view out of bounds",
    )
  }
  buf.store8(offset, val)
}

///|
fn NapiBufferView::validate_range(
  self : NapiBufferView,
  offset : Int32,
  width : Int32,
) -> UnmanagedBuffer raise NapiError {
  let (buf, len) = self.validate()
  if offset < 0 || width < 0 || width > len - offset {
    raise napi_failure(
      1,
      RangeError,
      "ERR_NAPI_BUFFER_BOUNDS",
      "Buffer view out of bounds",
    )
  }
  buf
}

///|
pub fn NapiBufferView::blit_to_bytes(
  self : NapiBufferView,
  offset~ : Int32 = 0,
  length : Int32,
) -> Bytes raise NapiError {
  let buf = self.validate_range(offset, length)
  buf.slice_to_bytes(offset, length)
}

///|
pub fn NapiBufferView::copy_from_fixed_array(
  self : NapiBufferView,
  src : FixedArray[Byte],
  offset~ : Int32 = 0,
) -> Unit raise NapiError {
  let src_len = src.length()
  let buf = self.validate_range(offset, src_len)
  buf.copy_from_fixed_bytes(offset, src, src_len)
}

///|
pub fn NapiBufferView::load_u16_le(
  self : NapiBufferView,
  offset : Int32,
) -> UInt32 raise NapiError {
  self.validate_range(offset, 2).load_u16_le(offset)
}

///|
pub fn NapiBufferView::load_i16_le(
  self : NapiBufferView,
  offset : Int32,
) -> Int32 raise NapiError {
  self.validate_range(offset, 2).load_i16_le(offset)
}

///|
pub fn NapiBufferView::load_u32_le(
  self : NapiBufferView,
  offset : Int32,
) -> UInt32 raise NapiError {
  self.validate_range(offset, 4).load_u32_le(offset)
}

///|
pub fn NapiBufferView::load_i32_le(
  self : NapiBufferView,
  offset : Int32,
) -> Int32 raise NapiError {
  self.validate_range(offset, 4).load_i32_le(offset)
}

///|
pub fn NapiBufferView::load_u64_le(
  self : NapiBufferView,
  offset : Int32,
) -> UInt64 raise NapiError {
  self.validate_range(offset, 8).load_u64_le(offset)
}

///|
pub fn NapiBufferView::load_i64_le(
  self : NapiBufferView,
  offset : Int32,
) -> Int64 raise NapiError {
  self.validate_range(offset, 8).load_i64_le(offset)
}

///|
pub fn NapiBufferView::load_f32_le(
  self : NapiBufferView,
  offset : Int32,
) -> Float raise NapiError {
  self.validate_range(offset, 4).load_f32_le(offset)
}

///|
pub fn NapiBufferView::load_f64_le(
  self : NapiBufferView,
  offset : Int32,
) -> Double raise NapiError {
  self.validate_range(offset, 8).load_f64_le(offset)
}

///|
pub fn NapiBufferView::store_u16_le(
  self : NapiBufferView,
  offset : Int32,
  val : UInt32,
) -> Unit raise NapiError {
  self.validate_range(offset, 2).store_u16_le(offset, val)
}

///|
pub fn NapiBufferView::store_i16_le(
  self : NapiBufferView,
  offset : Int32,
  val : Int32,
) -> Unit raise NapiError {
  self.validate_range(offset, 2).store_u16_le(offset, val.reinterpret_as_uint())
}

///|
pub fn NapiBufferView::store_u32_le(
  self : NapiBufferView,
  offset : Int32,
  val : UInt32,
) -> Unit raise NapiError {
  self.validate_range(offset, 4).store_u32_le(offset, val)
}

///|
pub fn NapiBufferView::store_i32_le(
  self : NapiBufferView,
  offset : Int32,
  val : Int32,
) -> Unit raise NapiError {
  self.validate_range(offset, 4).store_u32_le(offset, val.reinterpret_as_uint())
}

///|
pub fn NapiBufferView::store_u64_le(
  self : NapiBufferView,
  offset : Int32,
  val : UInt64,
) -> Unit raise NapiError {
  self.validate_range(offset, 8).store_u64_le(offset, val)
}

///|
pub fn NapiBufferView::store_i64_le(
  self : NapiBufferView,
  offset : Int32,
  val : Int64,
) -> Unit raise NapiError {
  self
  .validate_range(offset, 8)
  .store_u64_le(offset, val.reinterpret_as_uint64())
}

///|
pub fn NapiBufferView::store_f32_le(
  self : NapiBufferView,
  offset : Int32,
  val : Float,
) -> Unit raise NapiError {
  self.validate_range(offset, 4).store_f32_le(offset, val)
}

///|
pub fn NapiBufferView::store_f64_le(
  self : NapiBufferView,
  offset : Int32,
  val : Double,
) -> Unit raise NapiError {
  self.validate_range(offset, 8).store_f64_le(offset, val)
}

///|
/// Invalidates a borrowed Buffer view after the callback returns.
pub fn NapiBufferView::invalidate(self : NapiBufferView) -> Unit {
  if self.is_alive {
    self.is_alive = false
    active_buffer_views.val -= 1
  }
}

///|
pub fn get_Int(env : NapiEnv, val : NapiValue) -> Int32 raise NapiError {
  let res = Ref(0.0)
  let status = napi_get_value_double(env, val, res)
  result_from_status(env, status, b"Invalid argument, expected Int")
  let value = res.val
  if !(value >= -2147483648.0 && value <= 2147483647.0) ||
    value != value.to_int().to_double() {
    raise napi_failure(
      1,
      RangeError,
      "ERR_NAPI_INT_RANGE",
      "Int requires a finite integral number in [-2147483648, 2147483647]",
    )
  }
  value.to_int()
}

///|
pub fn set_Int(env : NapiEnv, val : Int32) -> NapiValue raise NapiError {
  let res = Ref(moonbit_dummy_napi_value())
  let status = napi_create_int32(env, val, res)
  result_from_status(env, status, b"Failed to create Int")
  res.val
}

///|
pub fn get_UInt(env : NapiEnv, value : NapiValue) -> UInt32 raise NapiError {
  let number = get_Double(env, value)
  if !(number >= 0.0 && number <= 4294967295.0) ||
    number.to_uint().to_double() != number {
    raise napi_failure(
      1,
      RangeError,
      "ERR_NAPI_UINT_RANGE",
      "UInt requires a finite integer in [0, 4294967295]",
    )
  }
  number.to_uint()
}

///|
pub fn set_UInt(env : NapiEnv, value : UInt32) -> NapiValue raise NapiError {
  set_Double(env, value.to_double())
}

///|
pub fn get_Float(env : NapiEnv, value : NapiValue) -> Float raise NapiError {
  Float::from_double(get_Double(env, value))
}

///|
pub fn set_Float(env : NapiEnv, value : Float) -> NapiValue raise NapiError {
  set_Double(env, value.to_double())
}

///|
pub fn get_Double(env : NapiEnv, val : NapiValue) -> Double raise NapiError {
  let res = Ref(0.0)
  let status = napi_get_value_double(env, val, res)
  result_from_status(env, status, b"Invalid argument, expected Double")
  res.val
}

///|
pub fn set_Double(env : NapiEnv, val : Double) -> NapiValue raise NapiError {
  let res = Ref(moonbit_dummy_napi_value())
  let status = napi_create_double(env, val, res)
  result_from_status(env, status, b"Failed to create Double")
  res.val
}

///|
pub fn get_Bool(env : NapiEnv, val : NapiValue) -> Bool raise NapiError {
  let res = Ref(false)
  let status = napi_get_value_bool(env, val, res)
  result_from_status(env, status, b"Invalid argument, expected Bool")
  res.val
}

///|
pub fn set_Bool(env : NapiEnv, val : Bool) -> NapiValue raise NapiError {
  let res = Ref(moonbit_dummy_napi_value())
  let status = napi_get_boolean(env, val, res)
  result_from_status(env, status, b"Failed to create Bool")
  res.val
}

///|
pub fn get_String(env : NapiEnv, val : NapiValue) -> String raise NapiError {
  let status = Ref(0)
  let result = napi_read_string(env, val, status)
  result_from_status(env, status.val, b"Reading UTF-16 String")
  result
}

///|
pub fn set_String(env : NapiEnv, val : String) -> NapiValue raise NapiError {
  let res = Ref(moonbit_dummy_napi_value())
  let status = napi_write_string(env, val, res)
  result_from_status(env, status, b"Failed to create String")
  res.val
}

///|
pub fn get_Bytes(env : NapiEnv, val : NapiValue) -> Bytes raise NapiError {
  let len = Ref(0)
  let unmanaged = Ref(moonbit_dummy_unmanaged_buffer())
  let status = napi_get_buffer_info(env, val, unmanaged, len)
  result_from_status(env, status, b"Invalid argument, expected Buffer")

  napi_copy_bytes(unmanaged.val, len.val)
}

///|
pub fn set_Bytes(env : NapiEnv, val : Bytes) -> NapiValue raise NapiError {
  let res = Ref(moonbit_dummy_napi_value())
  let data = Ref(moonbit_dummy_unmanaged_buffer())
  let status = napi_create_buffer_copy(env, val.length(), val, data, res)
  result_from_status(env, status, b"Failed to create buffer")
  res.val
}

///|
pub fn get_NapiBufferView(
  env : NapiEnv,
  val : NapiValue,
) -> NapiBufferView raise NapiError {
  let len = Ref(0)
  let unmanaged = Ref(moonbit_dummy_unmanaged_buffer())
  let status = napi_get_buffer_info(env, val, unmanaged, len)
  result_from_status(env, status, b"Invalid argument, expected Buffer")
  active_buffer_views.val += 1
  { env, value: val, data: unmanaged.val, len: len.val, is_alive: true, }
}

///|
pub fn set_Unit(env : NapiEnv, _val : Unit) -> NapiValue raise NapiError {
  let res = Ref(moonbit_dummy_napi_value())
  let status = napi_get_undefined(env, res)
  result_from_status(env, status, b"Failed to create undefined")
  res.val
}
