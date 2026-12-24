use std::{
    ffi::{c_int, c_void},
    ptr::{NonNull, null},
    slice,
};

#[repr(C)]
struct Shown {
    planes: [*const u8; 3],
    strides: [u32; 2],
    width: u32,
    height: u32,
}

const EMPTY: Shown = Shown { planes: [null(); 3], strides: [0; 2], width: 0, height: 0 };

unsafe extern "C" {
    fn client_h264_open(is_plain: c_int) -> Option<NonNull<c_void>>;
    fn client_h264_close(decoder: NonNull<c_void>);
    fn client_h264_decode(decoder: NonNull<c_void>, data: *const u8, size: i32, picture: *mut Shown) -> c_int;
    fn client_h264_waiting(decoder: NonNull<c_void>) -> c_int;
    fn client_h264_flush(decoder: NonNull<c_void>, picture: *mut Shown) -> c_int;
}

#[derive(Debug)]
pub struct Error;

pub struct Picture<'a> {
    pub planes: [&'a [u8]; 3],
    pub strides: [usize; 3],
    pub size: (usize, usize),
}

impl Picture<'_> {
    fn new(result: c_int, shown: &Shown) -> Result<Option<Self>, Error> {
        match result {
            0 => return Ok(None),
            1 => {}
            _ => return Err(Error),
        }
        let size = (shown.width as usize, shown.height as usize);
        let [luma, chroma] = shown.strides.map(|stride| stride as usize);
        let half = (size.0.div_ceil(2), size.1.div_ceil(2));
        let plane = |index: usize, stride: usize, (columns, rows): (usize, usize)| match rows {
            0 => &[][..],
            _ => unsafe { slice::from_raw_parts(shown.planes[index], stride * (rows - 1) + columns) },
        };
        Ok(Some(Self { planes: [plane(0, luma, size), plane(1, chroma, half), plane(2, chroma, half)], strides: [luma, chroma, chroma], size }))
    }
}

pub struct Decoder {
    raw: NonNull<c_void>,
}

unsafe impl Send for Decoder {}

impl Decoder {
    pub fn new() -> Option<Self> {
        unsafe { client_h264_open(0) }.map(|raw| Self { raw })
    }

    pub fn with_plain_code() -> Option<Self> {
        unsafe { client_h264_open(1) }.map(|raw| Self { raw })
    }

    pub fn decode(&mut self, packet: &[u8]) -> Result<Option<Picture<'_>>, Error> {
        let size = i32::try_from(packet.len()).map_err(|_| Error)?;
        let mut shown = EMPTY;
        Picture::new(unsafe { client_h264_decode(self.raw, packet.as_ptr(), size, &mut shown) }, &shown)
    }

    pub fn flush_remaining(&mut self) -> Result<Vec<Picture<'_>>, Error> {
        let count = unsafe { client_h264_waiting(self.raw) };
        let mut pictures = Vec::new();
        for _ in 0..count {
            let mut shown = EMPTY;
            pictures.extend(Picture::new(unsafe { client_h264_flush(self.raw, &mut shown) }, &shown)?);
        }
        Ok(pictures)
    }
}

impl Drop for Decoder {
    fn drop(&mut self) {
        unsafe { client_h264_close(self.raw) }
    }
}
