extern crate tinyasr;
extern crate tinylid;

#[unsafe(no_mangle)]
pub unsafe extern "C" fn telegram_speech_validate_vad(bytes: *const u8, length: usize) -> bool {
    if bytes.is_null() || length == 0 {
        return false;
    }
    let bytes = unsafe { core::slice::from_raw_parts(bytes, length) };
    tinyasr::Vad::from_onnx(bytes).is_ok()
}
