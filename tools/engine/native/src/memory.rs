pub unsafe fn input<'a>(data: *const u8, length: usize) -> &'a [u8] {
    if data.is_null() || length == 0 { &[] } else { unsafe { std::slice::from_raw_parts(data, length) } }
}

pub unsafe fn output<'a>(data: *mut u8, length: usize) -> &'a mut [u8] {
    if data.is_null() || length == 0 { &mut [] } else { unsafe { std::slice::from_raw_parts_mut(data, length) } }
}

pub unsafe fn emit(bytes: &[u8], out: *mut u8, capacity: usize) -> isize {
    if bytes.len() > capacity {
        return -1;
    }
    unsafe { output(out, bytes.len()) }.copy_from_slice(bytes);
    bytes.len() as isize
}
