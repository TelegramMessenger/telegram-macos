#![forbid(unsafe_code)]

mod answer;
mod calls;
mod groups;
mod history;
mod live;
mod outbox;
mod queue;

pub use answer::*;
pub use calls::*;
pub use groups::*;
pub use history::*;
pub use live::*;
pub use outbox::*;
pub use queue::*;

#[derive(Debug, PartialEq, Eq)]
pub enum Refusal {
    OrderOverflow,
    InvalidTime,
    NonAsciiName,
}

fn trimmed(text: &str) -> &str {
    text.trim_matches(|c: char| c.is_whitespace() || c == '\u{200b}')
}

fn characters(text: &str) -> impl Iterator<Item = &str> {
    let mut rest = text;
    std::iter::from_fn(move || {
        if rest.is_empty() {
            return None;
        }
        let (first, tail) = rest.split_at(telegram_characters::cluster_end(rest, 0));
        rest = tail;
        Some(first)
    })
}
