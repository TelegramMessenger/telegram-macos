use std::{
    ffi::{c_int, c_void},
    ptr::{NonNull, null},
    slice,
    sync::Once,
};

#[repr(C)]
struct Shown {
    planes: [*const u8; 3],
    strides: [u32; 3],
    width: u32,
    height: u32,
    is_bt709: u8,
    is_full_range: u8,
}

unsafe extern "C" {
    fn client_vp9_select(level: c_int);
    fn client_vp9_open() -> Option<NonNull<c_void>>;
    fn client_vp9_close(decoder: NonNull<c_void>);
    fn client_vp9_decode(decoder: NonNull<c_void>, data: *const u8, size: u32, picture: *mut Shown) -> c_int;
}

const ONE_FRAME: u8 = 0b110_11_000;

#[derive(Default)]
pub struct Picture {
    pub planes: [Vec<u8>; 3],
    pub strides: [usize; 3],
    pub width: usize,
    pub height: usize,
    pub is_bt709: bool,
    pub is_full_range: bool,
}

/// How many of the levels in build.rs this processor and its system can run.
fn processor_level() -> c_int {
    #[cfg(target_arch = "x86_64")]
    return x86_level(std::arch::is_x86_feature_detected!("ssse3"), std::arch::is_x86_feature_detected!("avx2"));
    #[cfg(not(target_arch = "x86_64"))]
    return cfg!(target_arch = "aarch64") as c_int;
}

#[cfg(any(target_arch = "x86_64", test))]
fn x86_level(has_ssse3: bool, has_avx2: bool) -> c_int {
    match (has_ssse3, has_avx2) {
        (true, true) => 3,
        (true, false) => 2,
        (false, _) => 1,
    }
}

pub struct Decoder {
    raw: NonNull<c_void>,
    packet: Vec<u8>,
}

unsafe impl Send for Decoder {}

impl Decoder {
    pub fn new() -> Option<Self> {
        // SAFETY: the function pointers are written once, before the first decoder exists, and only for instructions that this processor has.
        static SELECT: Once = Once::new();
        SELECT.call_once(|| unsafe { client_vp9_select(processor_level()) });
        unsafe { client_vp9_open() }.map(|raw| Self { raw, packet: Vec::new() })
    }

    pub fn decode_frame_into(&mut self, data: &[u8], picture: &mut Picture) -> Result<bool, ()> {
        let size = u32::try_from(data.len()).ok().filter(|size| *size > 0).ok_or(())?;
        self.packet.clear();
        self.packet.reserve(data.len() + 6);
        self.packet.extend_from_slice(data);
        self.packet.push(ONE_FRAME);
        self.packet.extend_from_slice(&size.to_le_bytes());
        self.packet.push(ONE_FRAME);
        let mut shown = Shown { planes: [null(); 3], strides: [0; 3], width: 0, height: 0, is_bt709: 0, is_full_range: 0 };
        match unsafe { client_vp9_decode(self.raw, self.packet.as_ptr(), self.packet.len() as u32, &mut shown) } {
            0 => return Ok(false),
            1 if shown.width > 0 && shown.height > 0 => {}
            _ => return Err(()),
        }
        let (width, height) = (shown.width as usize, shown.height as usize);
        let strides = shown.strides.map(|stride| stride as usize);
        let sizes = [(width, height), (width.div_ceil(2), height.div_ceil(2)), (width.div_ceil(2), height.div_ceil(2))];
        for index in 0..3 {
            let (columns, rows) = sizes[index];
            let source = unsafe { slice::from_raw_parts(shown.planes[index], strides[index] * (rows - 1) + columns) };
            picture.planes[index].clear();
            picture.planes[index].extend_from_slice(source);
        }
        picture.strides = strides;
        picture.width = width;
        picture.height = height;
        picture.is_bt709 = shown.is_bt709 != 0;
        picture.is_full_range = shown.is_full_range != 0;
        Ok(true)
    }

    pub fn decode_frame(&mut self, data: &[u8]) -> Result<Option<Picture>, ()> {
        let mut picture = Picture::default();
        self.decode_frame_into(data, &mut picture).map(|shown| shown.then_some(picture))
    }
}

impl Drop for Decoder {
    fn drop(&mut self) {
        unsafe { client_vp9_close(self.raw) }
    }
}

#[cfg(test)]
mod tests {
    use super::x86_level;

    #[test]
    fn avx2_needs_ssse3() {
        assert_eq!([(false, false), (false, true), (true, false), (true, true)].map(|(ssse3, avx2)| x86_level(ssse3, avx2)), [1, 1, 2, 3]);
    }
}
