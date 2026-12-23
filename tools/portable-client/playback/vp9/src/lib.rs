use std::{
    ffi::{c_int, c_void},
    ptr::{NonNull, null},
    slice,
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
    fn client_vp9_open() -> Option<NonNull<c_void>>;
    fn client_vp9_close(decoder: NonNull<c_void>);
    fn client_vp9_decode(decoder: NonNull<c_void>, data: *const u8, size: u32, picture: *mut Shown) -> c_int;
}

const ONE_FRAME: u8 = 0b110_11_000;

pub struct Picture {
    pub planes: [Vec<u8>; 3],
    pub strides: [usize; 3],
    pub width: usize,
    pub height: usize,
    pub is_bt709: bool,
    pub is_full_range: bool,
}

pub struct Decoder(NonNull<c_void>);

unsafe impl Send for Decoder {}

impl Decoder {
    pub fn new() -> Option<Self> {
        unsafe { client_vp9_open() }.map(Self)
    }

    pub fn decode_frame(&mut self, data: &[u8]) -> Result<Option<Picture>, ()> {
        let size = u32::try_from(data.len()).ok().filter(|size| *size > 0).ok_or(())?;
        let packet = [data, &[ONE_FRAME], &size.to_le_bytes(), &[ONE_FRAME]].concat();
        let mut shown = Shown { planes: [null(); 3], strides: [0; 3], width: 0, height: 0, is_bt709: 0, is_full_range: 0 };
        match unsafe { client_vp9_decode(self.0, packet.as_ptr(), packet.len() as u32, &mut shown) } {
            0 => return Ok(None),
            1 if shown.width > 0 && shown.height > 0 => {}
            _ => return Err(()),
        }
        let (width, height) = (shown.width as usize, shown.height as usize);
        let strides = shown.strides.map(|stride| stride as usize);
        let sizes = [(width, height), (width.div_ceil(2), height.div_ceil(2)), (width.div_ceil(2), height.div_ceil(2))];
        let planes = std::array::from_fn(|index| {
            let (columns, rows) = sizes[index];
            unsafe { slice::from_raw_parts(shown.planes[index], strides[index] * (rows - 1) + columns) }.to_vec()
        });
        Ok(Some(Picture { planes, strides, width, height, is_bt709: shown.is_bt709 != 0, is_full_range: shown.is_full_range != 0 }))
    }
}

impl Drop for Decoder {
    fn drop(&mut self) {
        unsafe { client_vp9_close(self.0) }
    }
}
