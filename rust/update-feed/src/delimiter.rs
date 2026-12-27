use telegram_characters::{extends_the_last, joins_the_last, joins_the_next};

#[inline]
pub fn joins_previous(text: &str) -> bool {
    first_non_ascii(text).is_some_and(joins_the_last)
}

fn first_non_ascii(text: &str) -> Option<char> {
    if text.as_bytes().first().is_none_or(u8::is_ascii) {
        None
    } else {
        text.chars().next()
    }
}

pub fn character(text: &str, marker: char) -> Option<usize> {
    let mut buffer = [0; 4];
    find(text, marker.encode_utf8(&mut buffer), true)
}

pub fn find(text: &str, marker: &str, whole_character: bool) -> Option<usize> {
    for (start, _) in text.match_indices(marker) {
        if first_non_ascii(&text[start + marker.len()..]).is_some_and(|next| {
            if whole_character {
                joins_the_last(next)
            } else {
                foundation_extends(next)
            }
        }) {
            continue;
        }
        if whole_character
            && start != 0
            && !text.as_bytes()[start - 1].is_ascii()
            && text[..start]
                .chars()
                .next_back()
                .is_some_and(joins_the_next)
        {
            continue;
        }
        return Some(start);
    }
    None
}

fn foundation_extends(character: char) -> bool {
    character == '\u{1171e}'
        || (extends_the_last(character)
            && !matches!(character,
                '\u{897}' |
                '\u{cc0}' |
                '\u{cc7}'..='\u{cc8}' |
                '\u{cca}'..='\u{ccb}' |
                '\u{1715}' |
                '\u{1734}' |
                '\u{1acf}'..='\u{1add}' |
                '\u{1ae0}'..='\u{1aeb}' |
                '\u{1b3b}' |
                '\u{1b3d}' |
                '\u{1b43}'..='\u{1b44}' |
                '\u{1baa}' |
                '\u{1bf2}'..='\u{1bf3}' |
                '\u{a953}' |
                '\u{a9c0}' |
                '\u{10d69}'..='\u{10d6d}' |
                '\u{10efa}'..='\u{10efc}' |
                '\u{111c0}' |
                '\u{11235}' |
                '\u{1134d}' |
                '\u{113b8}' |
                '\u{113bb}'..='\u{113c0}' |
                '\u{113c2}' |
                '\u{113c5}' |
                '\u{113c7}'..='\u{113c9}' |
                '\u{113ce}'..='\u{113d0}' |
                '\u{113d2}' |
                '\u{113e1}'..='\u{113e2}' |
                '\u{116b6}' |
                '\u{1193d}' |
                '\u{11b60}' |
                '\u{11b62}'..='\u{11b64}' |
                '\u{11b66}' |
                '\u{11f41}' |
                '\u{11f5a}' |
                '\u{1611e}'..='\u{16129}' |
                '\u{1612d}'..='\u{1612f}' |
                '\u{16ff0}'..='\u{16ff1}' |
                '\u{1d166}' |
                '\u{1d16d}' |
                '\u{1e5ee}'..='\u{1e5ef}' |
                '\u{1e6e3}' |
                '\u{1e6e6}' |
                '\u{1e6ee}'..='\u{1e6ef}' |
                '\u{1e6f5}'
            ))
}
