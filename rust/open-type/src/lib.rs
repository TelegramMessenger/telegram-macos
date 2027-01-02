#![forbid(unsafe_code)]

mod characters;
mod face;
mod font;
mod formula;
mod lookups;
mod outlines;
mod unicode;

pub use characters::CharMap;
pub use face::{Face, Names, Tables, parse_names};
pub use font::{Font, GlyphNames, Shape};
pub use formula::{
    FormulaFont, FormulaOutlineElement, GlyphMetrics, MAXIMUM_FORMULA_FONT_BYTES, MAXIMUM_FORMULA_STEPS, Rect,
};
pub use outlines::{GlyphOutline, Outlines, OwnedOutlines};
pub use unicode::{is_default_ignorable, is_emoji_presentation};
