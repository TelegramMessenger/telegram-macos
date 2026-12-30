#![forbid(unsafe_code)]

mod bands;
mod channel;
mod palette;
mod reader;
mod writer;

pub use reader::Bitmap;
pub use writer::{bitmap_bytes, write_bitmap};

pub const MAXIMUM_BYTES: usize = 64 << 20;
pub const MAXIMUM_PASTED_BITMAP_BYTES: usize = 2 * MAXIMUM_BYTES;
pub const MAXIMUM_SIDE: usize = 32_768;
pub const MAXIMUM_PIXELS: usize = 16 << 20;

const HEADER_BYTES: usize = 40;
