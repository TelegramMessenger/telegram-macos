#![forbid(unsafe_code)]

mod address;
pub mod html;
pub mod inline;
mod letters;
pub mod markdown;
mod names;
pub mod rtf;
mod scan;

use std::ops::Range;

pub use address::{Address, encoded};
pub use telegram_encodings::{CodePage, Order, utf8, utf16};

struct Refused;

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Span {
    pub start: u32,
    pub end: u32,
}

impl Span {
    pub fn range(self) -> Range<usize> {
        self.start as usize..self.end as usize
    }
}

impl From<Range<usize>> for Span {
    fn from(range: Range<usize>) -> Self {
        Self { start: range.start as u32, end: range.end as u32 }
    }
}
