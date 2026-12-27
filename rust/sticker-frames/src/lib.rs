#![forbid(unsafe_code)]

mod color;
mod decoder;
mod encoder;
mod index;
mod reuse;

pub use index::{Entry, Index};
pub use reuse::{Frame, Reuse};

pub const FORMAT: &str = "pixels";
const PADDING: usize = 3;
const LARGEST_PACKED_FRAME: usize = i32::MAX as usize;

pub fn encode(frame: &[u8], frame_size: usize) -> Option<Vec<u8>> {
    let frame = frame.get(..frame_size).filter(|frame| frame.len() > 1)?;
    let (pixels, rest) = frame.as_chunks::<4>();
    let packed = rest.is_empty() && frame_size <= LARGEST_PACKED_FRAME;
    packed.then(|| encoder::encode(pixels)).flatten().or_else(|| Some(frame.to_vec()))
}

pub fn decode(stored: &[u8], frame: &mut [u8]) -> bool {
    if frame.len() < 2 || stored.is_empty() || stored.len() > frame.len() {
        return false;
    }
    if stored.len() == frame.len() {
        frame.copy_from_slice(stored);
        return true;
    }
    let (pixels, rest) = frame.as_chunks_mut::<4>();
    rest.is_empty() && decoder::decode(stored, pixels).is_some()
}

pub fn encode_stream(frame: &[u8]) -> Option<Vec<u8>> {
    let (pixels, rest) = frame.as_chunks::<4>();
    if !rest.is_empty() || frame.len() > LARGEST_PACKED_FRAME {
        return None;
    }
    Some(encoder::encode_all(pixels))
}

pub fn decode_stream(stored: &[u8], frame: &mut [u8]) -> bool {
    let (pixels, rest) = frame.as_chunks_mut::<4>();
    !pixels.is_empty() && rest.is_empty() && decoder::decode(stored, pixels).is_some()
}
