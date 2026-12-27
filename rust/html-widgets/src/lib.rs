#![forbid(unsafe_code)]

pub mod cache;
pub mod conversation;
pub mod feed;
pub mod files;
pub mod heights;
pub mod links;
pub mod markup;
pub mod multiplayer;
pub mod policy;
pub mod recovery;
pub mod stops;
pub mod values;
pub mod wheel;

#[derive(Debug, PartialEq, Eq)]
pub enum Fallback {
    SwiftText,
    UrlComponents,
    Width,
    Delay,
    LayoutOrder,
}

fn ascii(text: &str) -> Result<&str, Fallback> {
    if text.is_ascii() { Ok(text) } else { Err(Fallback::SwiftText) }
}
