#![forbid(unsafe_code)]

mod capture;
mod captions;
mod checksum;
mod gather;
mod levels;
mod message;
mod pages;
mod period;
mod rate;
mod recode;
mod story;

pub use capture::{Capture, PACKET_BYTES};
pub use captions::Captions;
pub use checksum::checksum;
pub use gather::Gather;
pub use levels::{Levels, Waveform, waveform};
pub use message::Message;
pub use pages::{Pages, Reader, packets, stored_samples, voice_packets};
pub use rate::Rate;
pub use recode::{again, trim};
pub use story::{StoryWaveform, story_waveform_wire};

pub const RATE: usize = 48_000;
pub const FRAME: usize = 960;
pub const LARGEST_PACKET: usize = 1275 * 3 + 7;
pub const LARGEST_SOUND: usize = 5760;

pub trait Encoder {
    fn encode(&mut self, frame: &[i16; FRAME], packet: &mut [u8; LARGEST_PACKET]) -> Option<usize>;
}

pub trait Decoder {
    fn decode(&mut self, packet: &[u8], sound: &mut [i16; LARGEST_SOUND]) -> Option<usize>;
}
