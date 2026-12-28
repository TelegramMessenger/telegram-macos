#![forbid(unsafe_code)]
#![doc = include_str!("../README.md")]

mod chunks;
mod pcm;
mod phrases;

pub use chunks::{Chunks, Recognition, cut, cut_ne_bytes, cut_window, kept, recognized, recognized_range};
pub use pcm::{AudioWindow, Pcm, PcmBlock, SAMPLE_RATE};
pub use phrases::{CaptionWord, Phrase, line_phrases};

fn minimum(first: f64, second: f64) -> f64 {
    if second < first { second } else { first }
}

fn maximum(first: f64, second: f64) -> f64 {
    if first < second { second } else { first }
}
