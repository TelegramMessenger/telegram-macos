use crate::PhoneNumber;
use telegram_characters::cluster_end;

pub fn shown(text: &str) -> Option<String> {
    let number = PhoneNumber::new(text)?;
    let international = number.international();
    if digits(&international).map(|digit| digit.1).eq(digits(text).map(|digit| digit.1)) {
        return Some(international);
    }
    let code = number.calling_code().to_string();
    let mut typed = digits(text);
    if !code.char_indices().all(|(place, _)| typed.next().is_some_and(|(_, digit)| digit == &code[place..=place])) {
        return None;
    }
    let (start, last) = digits(text).nth(code.len() - 1)?;
    let national = text[start + last.len()..].trim_matches(is_space);
    Some(if national.is_empty() { format!("+{code}") } else { format!("+{code} {national}") })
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

fn is_space(character: char) -> bool {
    matches!(
        character,
        '\t' | ' ' | '\u{A0}' | '\u{1680}' | '\u{2000}'..='\u{200B}' | '\u{202F}' | '\u{205F}' | '\u{3000}'
    )
}
