use crate::labels::{Letter, checked};
use crate::mappings::{CAPITALS_IN_PAIRS, MAPPINGS, RUNS};
use crate::punycode::{decoded, encoded};
use telegram_characters::{canonical, composed, follows_a_part};

const NAME_UNITS: usize = 2048;
const NAME_BYTES: usize = 253;
const LABEL_BYTES: usize = 63;
const PREFIX: &str = "xn--";

fn is_ignored(character: char) -> bool {
    matches!(
        character,
        '\u{AD}'
            | '\u{34F}'
            | '\u{115F}'..='\u{1160}'
            | '\u{17B4}'..='\u{17B5}'
            | '\u{180B}'..='\u{180F}'
            | '\u{200B}'
            | '\u{2060}'..='\u{2064}'
            | '\u{206A}'..='\u{206F}'
            | '\u{3164}'
            | '\u{FE00}'..='\u{FE0F}'
            | '\u{FEFF}'
            | '\u{FFA0}'
            | '\u{1BCA0}'..='\u{1BCA3}'
            | '\u{1D173}'..='\u{1D17A}'
            | '\u{E0100}'..='\u{E01EF}'
    )
}

pub(crate) fn range_of<T>(table: &[T], character: char, range: impl Fn(&T) -> (u32, u32)) -> Option<(&T, u32)> {
    let value = u32::from(character);
    let entry = table.get(table.partition_point(|entry| range(entry).1 < value))?;
    value.checked_sub(range(entry).0).map(|offset| (entry, offset))
}

fn replaced(character: char) -> Option<char> {
    if let Some((_, offset)) = range_of(&CAPITALS_IN_PAIRS, character, |&range| range) {
        return char::from_u32(u32::from(character) + 1).filter(|_| offset % 2 == 0);
    }
    let (run, offset) = range_of(&RUNS, character, |&(first, last, _)| (first, last))?;
    char::from_u32(run.2 + offset)
}

/// The signs that end or split a host: a letter of another script must not turn into one of them.
fn is_delimiter(character: char) -> bool {
    character.is_ascii_control()
        || matches!(character, ' ' | '#' | '%' | '/' | ':' | '<' | '>' | '?' | '@' | '[' | '\\' | ']' | '^' | '|')
}

fn mapped(name: &str) -> Option<String> {
    if name.is_ascii() {
        return Some(name.to_ascii_lowercase());
    }
    let mut result = String::with_capacity(name.len());
    let mut has_parts = false;
    for character in name.chars() {
        if character.is_ascii() {
            result.push(character.to_ascii_lowercase());
        } else if let Some(replacement) = replaced(character) {
            if is_delimiter(replacement) {
                return None;
            }
            result.push(replacement);
        } else if let Some((mapping, _)) = range_of(&MAPPINGS, character, |&(first, last, _)| (first, last)) {
            if mapping.2.contains(is_delimiter) {
                return None;
            }
            result.push_str(mapping.2);
        } else if !is_ignored(character) {
            let start = result.len();
            result.push(character);
            if Letter::of(character).is_none() {
                has_parts = true;
                if canonical(&result[start..]) == result[start..] {
                    return None;
                }
            }
        }
    }
    if has_parts || result.contains(follows_a_part) { Some(composed(&result).into_owned()) } else { Some(result) }
}

fn text_of(code: &str) -> Option<String> {
    let text = decoded(code).filter(|_| !code.ends_with('-') && !code.is_empty())?;
    mapped(&text).filter(|mapped| *mapped == text)
}

pub fn to_ascii(name: &str) -> Option<String> {
    if name.len() > NAME_UNITS && name.encode_utf16().count() > NAME_UNITS {
        return None;
    }
    let name = mapped(name)?;
    let (start, last) = name.rsplit_once('.').map_or((None, &*name), |(start, last)| (Some(start), last));
    let last_label = Some(last).filter(|last| start.is_none() || !last.is_empty());
    let labels = start.into_iter().flat_map(|start| start.split('.')).chain(last_label);
    let mut host = String::with_capacity(name.len());
    let (mut is_right_to_left, mut follows_directions) = (false, true);
    for label in labels {
        if label.chars().count() > LABEL_BYTES {
            return None;
        }
        let start = host.len();
        let decoded = match label.strip_prefix(PREFIX) {
            Some(code) => Some(text_of(code)?),
            None => None,
        };
        let directions = checked(decoded.as_deref().unwrap_or(label))?;
        is_right_to_left |= directions.is_right_to_left;
        follows_directions &= directions.are_valid;
        if label.is_ascii() {
            host.push_str(label);
        } else {
            host.push_str(PREFIX);
            encoded(label, &mut host)?;
        }
        if host.len() - start > LABEL_BYTES {
            return None;
        }
        host.push('.');
    }
    if !last.is_empty() {
        host.pop();
    }
    let is_short = host.strip_suffix('.').unwrap_or(&host).len() <= NAME_BYTES;
    (!host.is_empty() && is_short && (follows_directions || !is_right_to_left)).then_some(host)
}
