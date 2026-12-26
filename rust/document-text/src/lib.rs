#![forbid(unsafe_code)]

mod encoding;

pub use encoding::{CodePage, Order, utf8, utf16};
