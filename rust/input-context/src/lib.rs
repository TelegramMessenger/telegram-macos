#![forbid(unsafe_code)]

mod scalars;
mod text;

use scalars::{is_emoji, is_only_emoji};
use std::ops::Range;
use text::{Backwards, cluster_end, is_a_boundary};

pub const HASHTAG: u8 = 1;
pub const MENTION: u8 = 2;
pub const COMMAND: u8 = 4;
pub const CONTEXT_REQUEST: u8 = 8;
pub const STICKERS: u8 = 16;
pub const EMOJI: u8 = 32;
pub const EMOJI_FAST: u8 = 64;
pub const SWAP_EMOJI: u8 = 128;

const LOOK_BACK: usize = 20;
// Reach of "@" and "#", in characters: usernames have up to 32, hashtags are often longer.
const LONGEST_NAME: usize = 64;
const CATALAN_DOT: char = '\u{b7}';

/// What is being typed; the ranges are UTF-8 byte ranges of the text.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Found {
    pub kinds: u8,
    pub range: Range<usize>,
    pub query: Option<Range<usize>>,
}

fn found(kinds: u8, range: Range<usize>) -> Option<Found> {
    Some(Found { kinds, range, query: None })
}

/// What the system and the font know. ASCII is never asked about.
pub trait Platform {
    /// `CharacterSet.letters.contains`
    fn is_letter(&self, character: char) -> bool;
    /// `CharacterSet.alphanumerics.contains`
    fn is_alphanumeric(&self, character: char) -> bool;
    /// `!("_" + String(character)).contains("_")`: a mark that stands on the underscore.
    fn takes_the_underscore(&self, character: char) -> bool;
    /// Whether a selected piece with an emoji in it is drawn as one glyph.
    fn is_one_glyph(&self, piece: &str) -> bool;
}

/// `selection` is in bytes of `text`.
pub fn query_at(text: &str, selection: Range<usize>, include_context: bool, platform: &impl Platform) -> Option<Found> {
    if text.is_empty() {
        return None;
    }
    if include_context && let Some(request) = context_request(text) {
        return Some(request);
    }
    let lower = selection.start.min(text.len());
    if (lower == 0 && selection.is_empty()) || !text.is_char_boundary(lower) || !is_a_boundary(text, lower) {
        return None;
    }
    if let Some(range) = command(text, lower, platform) {
        return found(COMMAND, range);
    }
    let upper = selection.end.min(text.len());
    if upper > lower
        && text.is_char_boundary(upper)
        && is_a_boundary(text, upper)
        && text[lower..upper].chars().any(is_emoji)
        && platform.is_one_glyph(&text[lower..upper])
    {
        return found(SWAP_EMOJI, lower..upper);
    }
    let mut boundaries = Backwards::new(text, lower);
    let mut index = boundaries.previous()?;
    if is_only_emoji(&text[index..lower]) {
        return found(if index == 0 { SWAP_EMOJI | STICKERS } else { SWAP_EMOJI }, index..lower);
    }
    let mut fast = None;
    let mut has_catalan_dot = false;
    for step in 0..=LONGEST_NAME {
        if step == LOOK_BACK {
            fast = Some(index);
        }
        let end = cluster_end(text, index);
        let character = &text[index..end];
        let first = character.chars().next()?;
        has_catalan_dot |= first == CATALAN_DOT;
        if !is_alphanumeric(platform, first) && !matches!(first, '#' | '@' | '/' | ':' | '_' | CATALAN_DOT) {
            return None;
        }
        let trigger = match character {
            "#" => Some(HASHTAG),
            "@" => Some(MENTION),
            "/" if index == 0 => Some(COMMAND),
            ":" => Some(EMOJI),
            _ => None,
        };
        if let Some(kind) = trigger {
            if has_catalan_dot && kind != HASHTAG {
                return None;
            }
            if kind == EMOJI && (step >= LOOK_BACK || has_underscore(&text[end..lower], platform)) {
                return None;
            }
            let is_valid = if index == 0 {
                text[lower..].chars().next().is_none_or(|next| {
                    next.is_whitespace()
                        || matches!(kind, HASHTAG | MENTION)
                            && next != '_'
                            && (kind, next) != (HASHTAG, CATALAN_DOT)
                            && !is_alphanumeric(platform, next)
                            && !telegram_characters::joins_the_next(next)
                })
            } else {
                let before = &text[boundaries.previous().unwrap_or(0)..index];
                let follows_a_word =
                    before != "\n" && before.chars().next().is_some_and(|one| is_alphanumeric(platform, one));
                let starts_an_emoji_name =
                    end == text.len() || text[end..].chars().next().is_some_and(|one| is_alphanumeric(platform, one));
                !follows_a_word && (kind != EMOJI || starts_an_emoji_name)
            };
            return if is_valid { found(kind, end..lower) } else { None };
        }
        if index == 0 {
            break;
        }
        index = boundaries.previous()?;
    }
    if has_non_letter(text, platform) { None } else { found(EMOJI_FAST, fast.unwrap_or(index)..lower) }
}

pub fn has_non_letter(text: &str, platform: &impl Platform) -> bool {
    const BLOCK: usize = 64;
    let is_latin = |block: &[u8]| block.iter().fold(true, |all, byte| all & byte.is_ascii_alphabetic());
    let start = BLOCK * text.as_bytes().as_chunks::<BLOCK>().0.iter().take_while(|block| is_latin(*block)).count();
    match text.as_bytes()[start..].iter().position(|byte| !byte.is_ascii_alphabetic()) {
        None => false,
        Some(at) if text.as_bytes()[start + at].is_ascii() => true,
        Some(at) => !text[start + at..].chars().all(|one| is_letter(platform, one)),
    }
}

/// `contains("_")` of Foundation, which passes over an underscore that a mark stands on.
fn has_underscore(text: &str, platform: &impl Platform) -> bool {
    let mut characters = text.chars().peekable();
    while let Some(character) = characters.next() {
        if character == '_'
            && characters.peek().is_none_or(|&next| next.is_ascii() || !platform.takes_the_underscore(next))
        {
            return true;
        }
    }
    false
}

fn context_request(text: &str) -> Option<Found> {
    let address = text.strip_prefix('@')?;
    let count = address.bytes().take_while(|b| b.is_ascii_alphanumeric() || *b == b'_').count();
    let space = 1 + count;
    if count > 0 && text.as_bytes().get(space) == Some(&b' ') && cluster_end(text, space) == space + 1 {
        return Some(Found { kinds: CONTEXT_REQUEST, range: 1..space, query: Some(space + 1..text.len()) });
    }
    let start = cluster_end(text, 0);
    if &text[..start] != "@" {
        return None;
    }
    let mut index = start;
    while index < text.len() {
        let end = cluster_end(text, index);
        let character = &text[index..end];
        if character == " " {
            return (index != start).then_some(Found {
                kinds: CONTEXT_REQUEST,
                range: start..index,
                query: Some(end..text.len()),
            });
        }
        if !is_address_character(character) {
            return None;
        }
        index = end;
    }
    None
}

fn is_address_character(character: &str) -> bool {
    if let [byte] = *character.as_bytes() {
        return byte.is_ascii_alphanumeric() || byte == b'_';
    }
    if character.is_ascii() {
        return false;
    }
    let composed = telegram_characters::canonical(character);
    let composed = telegram_characters::composed(&composed);
    let composed: &str = &composed;
    [("a", "z"), ("A", "Z"), ("0", "9")].iter().any(|&(low, high)| composed >= low && composed <= high)
        || composed == "_"
}

fn command(text: &str, cursor: usize, platform: &impl Platform) -> Option<Range<usize>> {
    let start = cluster_end(text, 0);
    if &text[..start] != "/" || text[cursor..].chars().next().is_some_and(|next| !next.is_whitespace()) {
        return None;
    }
    if text.as_bytes()[start..cursor].iter().all(|b| b.is_ascii_alphanumeric() || *b == b'_') {
        return Some(start..cursor);
    }
    let mut index = start;
    while index < cursor {
        let end = cluster_end(text, index);
        let mut characters = text[index..end].chars();
        let first = characters.next()?;
        if characters.next().is_some() || !(first == '_' || is_alphanumeric(platform, first)) {
            return None;
        }
        index = end;
    }
    Some(start..cursor)
}

fn is_letter(platform: &impl Platform, character: char) -> bool {
    if character.is_ascii() { character.is_ascii_alphabetic() } else { platform.is_letter(character) }
}

fn is_alphanumeric(platform: &impl Platform, character: char) -> bool {
    if character.is_ascii() { character.is_ascii_alphanumeric() } else { platform.is_alphanumeric(character) }
}
