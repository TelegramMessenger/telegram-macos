#![forbid(unsafe_code)]

mod checksum;
mod deflate;
mod reader;
mod store;
mod writer;

pub use checksum::crc32;
pub use reader::{Entry, Limits, directory, payload, payload_range_from_header, read};
pub use store::store;
pub use writer::Writer;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Error {
    Malformed,
    Unsupported,
    UnexpectedEntry(String),
    SizeLimit,
    Output,
}

const LOCAL_HEADER: u32 = 0x0403_4b50;
const DIRECTORY_HEADER: u32 = 0x0201_4b50;
const END_OF_DIRECTORY: u32 = 0x0605_4b50;

fn put<const COUNT: usize>(target: &mut Vec<u8>, bytes: [u8; COUNT]) {
    target.extend_from_slice(&bytes);
}

fn put_end(target: &mut Vec<u8>, entries: u16, size: u32, start: u32) {
    put(target, END_OF_DIRECTORY.to_le_bytes());
    put(target, [0; 4]);
    put(target, entries.to_le_bytes());
    put(target, entries.to_le_bytes());
    put(target, size.to_le_bytes());
    put(target, start.to_le_bytes());
    put(target, [0; 2]);
}
