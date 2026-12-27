#![forbid(unsafe_code)]

mod analytics;
mod letters;
mod marks;
mod search;
mod text;
mod thread;

pub use analytics::{Analytics, MEDIA, Sender};
pub use letters::words;
pub use search::{Hit, Page, Search};
pub use text::lower;
pub use thread::{Answer, Node, Thread, thread};

use std::ops::Range;

#[derive(Clone, Default)]
pub struct Message<'a> {
    pub text: Range<usize>,
    pub timestamp: i64,
    pub sender: Option<&'a str>,
    pub sender_title: &'a str,
    pub kinds: &'a [&'a str],
    pub link: bool,
    pub peer: &'a str,
    pub title: &'a str,
    pub id: &'a str,
}

pub struct Batch<'a> {
    text: &'a str,
    messages: &'a [Message<'a>],
}

impl<'a> Batch<'a> {
    pub fn new(text: &'a str, messages: &'a [Message<'a>]) -> Option<Self> {
        messages.iter().all(|m| text.get(m.text.clone()).is_some()).then_some(Self { text, messages })
    }

    fn body(&self, message: &Message) -> &'a str {
        &self.text[message.text.clone()]
    }
}
