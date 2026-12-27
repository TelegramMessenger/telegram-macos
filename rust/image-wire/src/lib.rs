#![forbid(unsafe_code)]

mod reply;
mod request;
pub mod wire;

pub use reply::{Property, Reply};
pub use request::{Format, Request, SvgSlot};

pub const MAXIMUM_COLOR_SPACE_BYTES: usize = 1024 * 1024;
pub const MAXIMUM_SIDE: i64 = 8192;
