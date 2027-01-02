#![forbid(unsafe_code)]

mod article;
mod builtin;
mod chemistry;
mod clusters;
mod commands;
mod font;
mod formula;
mod layout;
mod letters;
mod macros;
mod numbers;
mod reader;
mod units;

pub use article::{ArticleFormula, article_formulas};
pub use font::{Font, FontError, MAXIMUM_FONT_BYTES};
pub use formula::*;
pub use layout::*;
pub use numbers::{Bounds, Point};
pub use reader::{
    Error, ErrorCode, MAXIMUM_ATOMS, MAXIMUM_BYTES, MAXIMUM_CELLS, MAXIMUM_DEPTH, read, read_for_authoring,
};
