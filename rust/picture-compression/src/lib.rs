#![forbid(unsafe_code)]

mod fax;
mod lzw;

pub use fax::{FaxReader, Layout, Scheme};
pub use lzw::{Codes, LzwReader};
