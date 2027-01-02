#![forbid(unsafe_code)]

mod composer;
mod file;
mod letters;
mod numbers;
mod store;
mod style;
mod subset;
#[cfg(test)]
#[path = "../tests/cases/font.rs"]
mod test_font;
mod typeface;

pub use letters::needs_shaping;
pub use store::stored;
pub use style::{Alignment, Layout, Run, Style};
pub use subset::MAXIMUM_OUTLINE_BYTES;

use std::borrow::Cow;

pub const MAXIMUM_TEXT_UNITS: usize = 4_000_000;

pub trait Host<'a> {
    fn font_file(&mut self, font: usize) -> Option<usize>;

    fn plain_font_file(&mut self, font: usize) -> Option<usize>;

    fn font_file_containing(&mut self, character: char, font: usize) -> Option<usize>;

    fn open(&mut self, file: usize) -> Option<&'a [u8]>;

    fn outline(&mut self, file: usize, start: usize, count: usize) -> Option<Cow<'a, [u8]>> {
        open_type::Face::faces(self.open(file)?).first()?.bytes(b"glyf", start, count).map(Cow::Borrowed)
    }

    fn composed(&mut self, letter: &str) -> String {
        telegram_characters::composed(letter).into_owned()
    }

    fn compressed(&mut self, bytes: &[u8]) -> Option<Vec<u8>> {
        Some(stored(bytes))
    }
}

pub fn document<'a>(text: &str, runs: &[Run], layout: &Layout, host: &mut impl Host<'a>) -> Option<Vec<u8>> {
    if !layout.is_valid() {
        return None;
    }
    if text.is_ascii() {
        if text.len() > MAXIMUM_TEXT_UNITS {
            return None;
        }
    } else if (text.len() > MAXIMUM_TEXT_UNITS && text.encode_utf16().count() > MAXIMUM_TEXT_UNITS)
        || needs_shaping(text)
    {
        return None;
    }
    let mut composer = composer::Composer::new(layout, host);
    composer.add(text, runs)?;
    composer.finish()
}
