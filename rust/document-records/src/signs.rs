use std::borrow::Cow;
use std::ops::Range;
use telegram_characters::{joins_the_last, joins_the_next};

#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Skip {
    Nothing,
    Quoted,
    Escaped,
}

pub(crate) fn is_alone(text: &str, place: Range<usize>) -> bool {
    let (before, after) = (text[..place.start].chars().next_back(), text[place.end..].chars().next());
    !before.is_some_and(joins_the_next) && !after.is_some_and(joins_the_last)
}

pub(crate) fn holds_alone(text: &str, sign: &str) -> bool {
    text.match_indices(sign).any(|(start, sign)| is_alone(text, start..start + sign.len()))
}

pub(crate) fn starts_with(text: &str, start: &str) -> bool {
    text.starts_with(start) && is_alone(text, 0..start.len())
}

pub(crate) fn find(text: &str, sign: u8, from: usize, skip: Skip) -> Option<Range<usize>> {
    let bytes = text.as_bytes();
    let is_a_mark = |&byte: &u8| byte == sign || matches!(byte, b'"' | b'\\' | 0xCD);
    let (mut at, mut is_quoted) = (from, false);
    while let Some(ahead) = bytes.get(at..)?.iter().position(is_a_mark) {
        at += ahead;
        match bytes[at] {
            b'"' if skip == Skip::Quoted && is_alone(text, at..at + 1) => is_quoted = !is_quoted,
            b'\\' if skip == Skip::Escaped && is_alone(text, at..at + 1) => at += 1,
            _ if is_quoted => {}
            byte if byte == sign && is_alone(text, at..at + 1) => return Some(at..at + 1),
            0xCD if sign == b';' && bytes.get(at + 1) == Some(&0xBE) && is_alone(text, at..at + 2) => {
                return Some(at..at + 2);
            }
            _ => {}
        }
        at += 1;
    }
    None
}

pub(crate) fn split_once(text: &str, sign: u8) -> Option<(&str, &str)> {
    find(text, sign, 0, Skip::Nothing).map(|place| (&text[..place.start], &text[place.end..]))
}

pub(crate) fn split(text: &str, sign: u8, skip: Skip) -> impl Iterator<Item = &str> {
    let mut start = Some(0);
    std::iter::from_fn(move || {
        let from = start?;
        let end = find(text, sign, from, skip);
        start = end.as_ref().map(|end| end.end);
        Some(&text[from..end.map_or(text.len(), |end| end.start)])
    })
}

pub(crate) fn trimmed(text: &str) -> &str {
    text.trim_matches(|character| {
        matches!(
            character,
            '\t' | ' ' | '\u{A0}' | '\u{1680}' | '\u{2000}'..='\u{200B}' | '\u{202F}' | '\u{205F}' | '\u{3000}'
        )
    })
}

pub(crate) fn upper(text: &str) -> Cow<'_, str> {
    if text.bytes().all(|byte| byte.is_ascii() && !byte.is_ascii_lowercase()) {
        return text.into();
    }
    let is_kelvin = |character| character == '\u{212A}';
    text.chars().flat_map(char::to_uppercase).map(|sign| if is_kelvin(sign) { 'K' } else { sign }).collect()
}

pub(crate) fn is(text: &str, name: &str) -> bool {
    if text.is_ascii() { text.eq_ignore_ascii_case(name) } else { upper(text) == name }
}

pub(crate) fn lower(text: &str) -> Cow<'_, str> {
    if text.bytes().all(|byte| byte.is_ascii() && !byte.is_ascii_uppercase()) {
        return text.into();
    }
    text.chars().flat_map(char::to_lowercase).collect()
}

pub(crate) fn unescaped(text: &str) -> Cow<'_, str> {
    let Some(mut place) = find(text, b'\\', 0, Skip::Nothing) else { return text.into() };
    let mut result = String::with_capacity(text.len());
    result.push_str(&text[..place.start]);
    while place.end < text.len() {
        let start = place.end;
        let is_a_line_break = matches!(text.as_bytes()[start], b'n' | b'N') && is_alone(text, start..start + 1);
        place = find(text, b'\\', start + 1, Skip::Nothing).unwrap_or(text.len()..text.len());
        let part = &text[start..place.start];
        match part.get(1..).filter(|_| is_a_line_break) {
            Some(rest) => result.extend(["\n", rest]),
            None => result.push_str(part),
        }
    }
    result.into()
}

pub(crate) fn each<'a>(text: Cow<'a, str>, read: impl Fn(&str) -> Cow<'_, str>) -> Cow<'a, str> {
    let [text] = parts(text, |text| [read(text)]);
    text
}

pub(crate) fn parts<'a, const COUNT: usize>(
    text: Cow<'a, str>,
    read: impl Fn(&str) -> [Cow<'_, str>; COUNT],
) -> [Cow<'a, str>; COUNT] {
    match text {
        Cow::Borrowed(text) => read(text),
        Cow::Owned(text) => read(&text).map(|part| Cow::Owned(part.into_owned())),
    }
}
