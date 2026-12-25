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
    fn playback_vp9_select(level: c_int);
    fn playback_vp9_open() -> Option<NonNull<c_void>>;
    fn playback_vp9_close(decoder: NonNull<c_void>);
    fn playback_vp9_decode(decoder: NonNull<c_void>, data: *const u8, size: u32, picture: *mut Shown) -> c_int;
}

const ONE_FRAME: u8 = 0b110_11_000;

#[derive(Clone, Copy)]
pub struct PictureRef<'a> {
    pub planes: [&'a [u8]; 3],
    pub strides: [usize; 3],
    pub width: usize,
    pub height: usize,
    pub is_bt709: bool,
    pub is_full_range: bool,
}

#[derive(Default)]
pub struct Picture {
    pub planes: [Vec<u8>; 3],
    pub strides: [usize; 3],
    pub width: usize,
    pub height: usize,
    pub is_bt709: bool,
    pub is_full_range: bool,
}

impl Picture {
    pub fn as_ref(&self) -> PictureRef<'_> {
        PictureRef {
            planes: [self.planes[0].as_slice(), self.planes[1].as_slice(), self.planes[2].as_slice()],
            strides: self.strides,
            width: self.width,
            height: self.height,
            is_bt709: self.is_bt709,
            is_full_range: self.is_full_range,
        }
    }

    pub fn copy_from(&mut self, shown: PictureRef<'_>) {
        for index in 0..3 {
            self.planes[index].clear();
            self.planes[index].extend_from_slice(shown.planes[index]);
        }
        self.strides = shown.strides;
        self.width = shown.width;
        self.height = shown.height;
        self.is_bt709 = shown.is_bt709;
        self.is_full_range = shown.is_full_range;
    }
}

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
        static SELECT: Once = Once::new();
        SELECT.call_once(|| unsafe { playback_vp9_select(processor_level()) });
        unsafe { playback_vp9_open() }.map(|raw| Self { raw, packet: Vec::new() })
    }

    pub fn decode_frame_ref(&mut self, data: &[u8]) -> Result<Option<PictureRef<'_>>, ()> {
        let size = u32::try_from(data.len()).ok().filter(|size| *size > 0).ok_or(())?;
        self.packet.clear();
        self.packet.reserve(data.len() + 6);
        self.packet.extend_from_slice(data);
        self.packet.push(ONE_FRAME);
        self.packet.extend_from_slice(&size.to_le_bytes());
        self.packet.push(ONE_FRAME);
        let mut shown = Shown { planes: [null(); 3], strides: [0; 3], width: 0, height: 0, is_bt709: 0, is_full_range: 0 };
        match unsafe { playback_vp9_decode(self.raw, self.packet.as_ptr(), self.packet.len() as u32, &mut shown) } {
            0 => return Ok(None),
            1 if shown.width > 0 && shown.height > 0 => {}
            _ => return Err(()),
        }
        let (width, height) = (shown.width as usize, shown.height as usize);
        let strides = shown.strides.map(|stride| stride as usize);
        let sizes = [(width, height), (width.div_ceil(2), height.div_ceil(2)), (width.div_ceil(2), height.div_ceil(2))];
        let planes = std::array::from_fn(|index| {
            let (columns, rows) = sizes[index];
            unsafe { slice::from_raw_parts(shown.planes[index], strides[index] * (rows - 1) + columns) }
        });
        Ok(Some(PictureRef {
            planes,
            strides,
            width,
            height,
            is_bt709: shown.is_bt709 != 0,
            is_full_range: shown.is_full_range != 0,
        }))
    }

    pub fn decode_frame_into(&mut self, data: &[u8], picture: &mut Picture) -> Result<bool, ()> {
        let Some(shown) = self.decode_frame_ref(data)? else {
            return Ok(false);
        };
        picture.copy_from(shown);
        Ok(true)
    }

    pub fn decode_frame(&mut self, data: &[u8]) -> Result<Option<Picture>, ()> {
        let mut picture = Picture::default();
        self.decode_frame_into(data, &mut picture).map(|shown| shown.then_some(picture))
    }
}

impl Drop for Decoder {
    fn drop(&mut self) {
        unsafe { playback_vp9_close(self.raw) }
    }
}

#[cfg(test)]
mod tests {
    use super::{Picture, PictureRef, x86_level};

    #[test]
    fn avx2_needs_ssse3() {
        assert_eq!([(false, false), (false, true), (true, false), (true, true)].map(|(ssse3, avx2)| x86_level(ssse3, avx2)), [1, 1, 2, 3]);
    }

    #[test]
    fn picture_as_ref_and_copy_from_preserve_planes_and_metadata() {
        let source = PictureRef {
            planes: [&[1, 2, 3, 4], &[5, 6], &[7, 8]],
            strides: [4, 2, 2],
            width: 3,
            height: 1,
            is_bt709: true,
            is_full_range: true,
        };
        let mut owned = Picture::default();
        owned.copy_from(source);
        let borrowed = owned.as_ref();
        assert_eq!(borrowed.planes, source.planes);
        assert_eq!(borrowed.strides, source.strides);
        assert_eq!((borrowed.width, borrowed.height), (source.width, source.height));
        assert_eq!((borrowed.is_bt709, borrowed.is_full_range), (source.is_bt709, source.is_full_range));
    }
}
