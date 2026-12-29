#![forbid(unsafe_code)]

mod events;
mod reply;
mod request;
mod samples;
mod wire;

pub use events::{Event, Word, decode_events, encode_events};
pub use reply::{Refusal, Reply};
pub use request::{Call, ModelPart, Operation, Request};
pub use samples::{decode_samples, decode_samples_into_ne, encode_ne_samples_into, encode_samples};

pub const MAXIMUM_MODEL_BYTES: usize = 256 * 1024 * 1024;
pub const MAXIMUM_VOICE_DETECTOR_BYTES: usize = 16 * 1024 * 1024;
pub const MAXIMUM_THREADS: i32 = 8;
pub const MAXIMUM_APPEND_SAMPLES: usize = 16_000;
pub const MAXIMUM_LANGUAGES_LENGTH: usize = 256;
pub const MAXIMUM_PART_BYTES: usize = 4 * 1024 * 1024;
pub const MAXIMUM_LANGUAGES: usize = 256;
pub const MAXIMUM_LANGUAGE_BYTES: usize = 64;
pub const MAXIMUM_REASON_BYTES: usize = 1024;
pub const MAXIMUM_EVENT_BYTES: usize = 1024 * 1024;
pub const MAXIMUM_EVENTS: usize = 1024;
pub const MAXIMUM_WORDS: usize = 16 * 1024;
pub const MAXIMUM_TEXT_BYTES: usize = 4 * 1024;
