#![forbid(unsafe_code)]

pub mod approval;
pub mod gift;
pub mod hashes;
pub mod recovery;
pub mod send;

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    CharacterBoundary,
    Base64Padding,
    InvalidIndex,
    Capacity,
    InvalidRequestId,
    InvalidDate,
}

fn trim(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}')
}

fn lower(text: &str) -> String {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    text.chars().flat_map(char::to_lowercase).collect()
}
