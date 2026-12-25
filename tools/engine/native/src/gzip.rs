use std::io::{Read, Write};

use crate::memory::{input, output};

pub struct Bytes(Vec<u8>);

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_gzip_decompress(data: *const u8, length: usize, limit: usize) -> *mut Bytes {
    let source = unsafe { input(data, length) };
    let cap = source.len().saturating_mul(2).min(limit).min(1 << 20);
    let mut result = Vec::with_capacity(cap);
    let max_read = (limit as u64).saturating_add(1);
    let read = if source.starts_with(&[0x1f, 0x8b]) {
        flate2::read::GzDecoder::new(source).take(max_read).read_to_end(&mut result)
    } else {
        flate2::read::ZlibDecoder::new(source).take(max_read).read_to_end(&mut result)
    };
    match read {
        Ok(_) if result.len() <= limit => Box::into_raw(Box::new(Bytes(result))),
        _ => std::ptr::null_mut(),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_gzip_compress(data: *const u8, length: usize) -> *mut Bytes {
    let source = unsafe { input(data, length) };
    let cap = (source.len() / 2).saturating_add(32).min(1 << 20);
    let mut encoder = flate2::write::GzEncoder::new(Vec::with_capacity(cap), flate2::Compression::default());
    if encoder.write_all(source).is_err() {
        return std::ptr::null_mut();
    }
    match encoder.finish() {
        Ok(result) => Box::into_raw(Box::new(Bytes(result))),
        Err(_) => std::ptr::null_mut(),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_bytes_length(bytes: *const Bytes) -> usize {
    unsafe { (*bytes).0.len() }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_bytes_take(bytes: *mut Bytes, out: *mut u8, capacity: usize) {
    let owned = unsafe { Box::from_raw(bytes) };
    let count = owned.0.len().min(capacity);
    unsafe { output(out, count) }.copy_from_slice(&owned.0[..count]);
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_crc32(data: *const u8, length: usize) -> u32 {
    let mut crc = flate2::Crc::new();
    crc.update(unsafe { input(data, length) });
    crc.sum()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_and_handles_max_limit() {
        let payload = b"telegram portable client gzip test payload ".repeat(32);
        let compressed = unsafe { pc_gzip_compress(payload.as_ptr(), payload.len()) };
        assert!(!compressed.is_null());
        let comp_len = unsafe { pc_bytes_length(compressed) };
        let mut comp_buf = vec![0u8; comp_len];
        unsafe { pc_bytes_take(compressed, comp_buf.as_mut_ptr(), comp_buf.len()) };

        let opened = unsafe { pc_gzip_decompress(comp_buf.as_ptr(), comp_buf.len(), usize::MAX) };
        assert!(!opened.is_null());
        let out_len = unsafe { pc_bytes_length(opened) };
        let mut out = vec![0u8; out_len];
        unsafe { pc_bytes_take(opened, out.as_mut_ptr(), out.len()) };
        assert_eq!(out, payload);

        let too_small = unsafe { pc_gzip_decompress(comp_buf.as_ptr(), comp_buf.len(), payload.len() - 1) };
        assert!(too_small.is_null());
    }
}
