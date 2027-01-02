use crate::PhoneNumber;
use telegram_characters::cluster_end;

pub fn shown(text: &str) -> Option<String> {
    let number = PhoneNumber::new(text)?;
    let international = number.international();
    if text.is_ascii() && international.is_ascii() {
        let intl_bytes = international.as_bytes().iter().copied().filter(u8::is_ascii_digit);
        let text_bytes = text.as_bytes().iter().copied().filter(u8::is_ascii_digit);
        if intl_bytes.eq(text_bytes) {
            return Some(international);
        }
        let mut code_buf = [0u8; 3];
        let code_bytes = format_code(number.calling_code(), &mut code_buf);
        let mut matched = 0usize;
        let mut split_at = None;
        for (index, &byte) in text.as_bytes().iter().enumerate() {
            if byte.is_ascii_digit() {
                if byte != code_bytes[matched] {
                    return None;
                }
                matched += 1;
                if matched == code_bytes.len() {
                    split_at = Some(index + 1);
                    break;
                }
            }
        }
        let end = split_at?;
        let code = std::str::from_utf8(code_bytes).ok()?;
        let national = text[end..].trim_matches(is_ascii_space);
        return Some(if national.is_empty() { format!("+{code}") } else { format!("+{code} {national}") });
    }
    if digits(&international).map(|digit| digit.1).eq(digits(text).map(|digit| digit.1)) {
        return Some(international);
    }
    let mut code_buf = [0u8; 3];
    let code_bytes = format_code(number.calling_code(), &mut code_buf);
    let code = std::str::from_utf8(code_bytes).ok()?;
    let mut typed = digits(text);
    let mut last_end = 0;
    for place in 0..code.len() {
        let (start, digit) = typed.next()?;
        if digit != &code[place..=place] {
            return None;
        }
        last_end = start + digit.len();
    }
    let national = text[last_end..].trim_matches(is_space);
    Some(if national.is_empty() { format!("+{code}") } else { format!("+{code} {national}") })
}

#[inline]
fn format_code(code: u16, buf: &mut [u8; 3]) -> &[u8] {
    if code >= 100 {
        buf[0] = b'0' + (code / 100) as u8;
        buf[1] = b'0' + ((code / 10) % 10) as u8;
        buf[2] = b'0' + (code % 10) as u8;
        &buf[..3]
    } else if code >= 10 {
        buf[0] = b'0' + (code / 10) as u8;
        buf[1] = b'0' + (code % 10) as u8;
        &buf[..2]
    } else {
        buf[0] = b'0' + code as u8;
        &buf[..1]
    }
}

fn digits(text: &str) -> impl Iterator<Item = (usize, &str)> {
    let mut start = 0;
    std::iter::from_fn(move || {
        let end = cluster_end(text, start);
        let found = (start < end).then(|| (start, &text[start..end]));
        start = end;
        found
    })
    .filter(|(_, character)| character.starts_with(|first: char| matches!(first, '0'..='8')) || *character == "9")
}

#[inline]
fn is_ascii_space(character: char) -> bool {
    matches!(character, '\t' | ' ')
}

fn is_space(character: char) -> bool {
    matches!(
        character,
        '\t' | ' ' | '\u{A0}' | '\u{1680}' | '\u{2000}'..='\u{200B}' | '\u{202F}' | '\u{205F}' | '\u{3000}'
    )
}
