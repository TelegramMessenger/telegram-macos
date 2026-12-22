use std::io::{Read, Write};

use crate::memory::{input, output};

pub struct Bytes(Vec<u8>);

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_gzip_decompress(data: *const u8, length: usize, limit: usize) -> *mut Bytes {
    let source = unsafe { input(data, length) };
    let mut result = Vec::new();
    let read = if source.starts_with(&[0x1f, 0x8b]) {
        flate2::read::GzDecoder::new(source).take(limit as u64 + 1).read_to_end(&mut result)
    } else {
        flate2::read::ZlibDecoder::new(source).take(limit as u64 + 1).read_to_end(&mut result)
    };
    match read {
        Ok(_) if result.len() <= limit => Box::into_raw(Box::new(Bytes(result))),
        _ => std::ptr::null_mut(),
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn pc_gzip_compress(data: *const u8, length: usize) -> *mut Bytes {
    let mut encoder = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
    if encoder.write_all(unsafe { input(data, length) }).is_err() {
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
