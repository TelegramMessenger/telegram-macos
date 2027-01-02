#![forbid(unsafe_code)]

mod bounds;
pub mod color;
mod data_uri;
mod document;
mod entities;
mod line;
mod markup;
mod matrix;
mod memory;
mod number;
mod outline;
mod pen;
mod picture;
mod playback;
mod preflight;
mod raster;
mod scan;
mod styles;

pub use data_uri::decode_data_uri;
pub use document::Document;
pub use memory::Error;
pub use picture::{Layout, Path, Picture, Shape, Slot, layout_of_slots, neat_slot, prepare};
pub use playback::{Command, Playback, prepared_size};
pub use preflight::is_acceptable;
pub use raster::{
    DEFAULT_MOST_WORK, MOST_PREPARED_BYTES, MonochromeImage, MonochromeOptions, PreparedOptions, SlotImage,
    render_monochrome, render_prepared,
};
