#![forbid(unsafe_code)]

mod charsets;
mod encoding;

pub use charsets::Charset;
pub use encoding::{CodePage, Order, utf8, utf16};
