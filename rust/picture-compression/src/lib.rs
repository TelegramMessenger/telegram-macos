#![forbid(unsafe_code)]

mod fax;
mod lzw;

pub use fax::{FaxReader, Layout, MAXIMUM_OUTPUT as FAX_MAXIMUM_OUTPUT, Scheme};
pub use lzw::{Codes, LzwReader, MAXIMUM_OUTPUT as LZW_MAXIMUM_OUTPUT};
