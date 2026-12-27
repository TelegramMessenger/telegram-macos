#![forbid(unsafe_code)]

mod boxes;
mod fragment;
mod numbers;
mod playlist;
mod sound;

pub use fragment::{Codec, MAXIMUM_SAMPLES, PartTiming, Span, Timing, part_timing};
pub use playlist::{Playlist, PlaylistError, Segment, Tag, read_playlist};
