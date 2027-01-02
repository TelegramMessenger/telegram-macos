#![forbid(unsafe_code)]

mod bytes;
mod corrections;
mod doom;
mod endings;
mod escapes;
mod filter;
mod grammars;
mod kind;
mod languages;
mod level;
mod limits;
mod marks;
mod matcher;
mod node;
mod openings;
mod pattern;
mod pieces;
mod program;
mod recovery;
mod request;
mod spans;
#[cfg(test)]
#[path = "../tests/support/mod.rs"]
mod support;
mod tokenizer;
mod tokens;

#[cfg(test)]
extern crate self as code_highlight;

pub use kind::TokenKind;
pub use languages::SUPPORTED;
pub use limits::{
    MAXIMUM_CODE_BYTES, MAXIMUM_REPLY_BYTES, MAXIMUM_REQUEST_BYTES, MAXIMUM_SPANS, Span, are_valid_ranges, check_counted_reply,
    check_reply, decode, normalized_language,
};
pub use recovery::{MAXIMUM_FAILURES, Recovery};
pub use request::Request;

const MAXIMUM_GRAMMAR_BYTES: usize = 16 * 1024 * 1024;

pub struct Tokenizer(tokenizer::Engine);

impl Tokenizer {
    pub fn new(grammars: Vec<u8>) -> Option<Self> {
        if grammars.len() > MAXIMUM_GRAMMAR_BYTES {
            return None;
        }
        Some(Self(tokenizer::Engine::new(grammars::Grammars::new(grammars)?)))
    }

    pub fn tokenize(&mut self, language: &str, code: &str) -> Option<Vec<u8>> {
        let request = Request::new(code, language)?;
        if code.is_empty() {
            return Some(Vec::new());
        }
        let children = self.0.tokenize(code.as_bytes(), &request.language).ok()?;
        let spans = spans::spans(&self.0.pieces, children, code)?;
        let words = spans.as_flattened();
        let mut reply = vec![0; words.len() * 4];
        for (bytes, word) in reply.as_chunks_mut::<4>().0.iter_mut().zip(words) {
            *bytes = word.to_le_bytes();
        }
        Some(reply)
    }
}
