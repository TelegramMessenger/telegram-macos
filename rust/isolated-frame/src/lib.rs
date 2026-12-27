#![forbid(unsafe_code)]

mod decoder;
mod header;

pub use decoder::{Decoder, Refusal};
pub use header::{Frame, FrameError, Header, Kind, encoded_head, milliseconds};

pub const VERSION: u16 = 1;
pub const MAXIMUM_PAYLOAD_BYTES: usize = 64 << 20;
pub const MAXIMUM_BYTES: usize = LENGTH_BYTES + HEADER_BYTES + MAXIMUM_PAYLOAD_BYTES;

const MAGIC: u32 = 0x5447_4953;
const LENGTH_BYTES: usize = 4;
const HEADER_BYTES: usize = 32;
const PROGRESS_SCALE: u32 = 1_000_000;
