use crate::markdown::entities::ENTITIES;

pub(crate) const LONGEST: usize = 8;

static NAMES: [(u64, u32); 259] = names(include_bytes!("tables/names.txt"));

const fn names<const N: usize>(text: &[u8]) -> [(u64, u32); N] {
    let mut names = [(0, 0); N];
    let mut filled = 0;
    let mut index = 0;
    while index < text.len() {
        let mut name = (0, 0);
        while text[index] != b':' {
            name.0 = name.0 << 8 | text[index] as u64;
            index += 1;
        }
        index += 1;
        while text[index] > b' ' {
            name.1 = name.1 << 4 | (text[index] as char).to_digit(16).unwrap();
            index += 1;
        }
        index += 1;
        let mut place = filled;
        while place > 0 && names[place - 1].0 > name.0 {
            names[place] = names[place - 1];
            place -= 1;
        }
        names[place] = name;
        filled += 1;
    }
    assert!(filled == N);
    names
}

#[derive(Clone, Copy, Eq, PartialEq)]
pub(crate) enum Place {
    Text,
    Attribute,
}

pub(crate) fn reference(html: &[u8], start: usize, place: Place) -> Option<(char, usize)> {
    const LONGEST_STANDARD: usize = 31;
    let rest = &html[start + 1..];
    if rest.starts_with(b"#") {
        return numbered(html, start + 2);
    }
    let mut key = 0;
    let mut unfinished = None;
    for (index, &byte) in rest.iter().take(LONGEST).enumerate() {
        if !byte.is_ascii_alphanumeric() {
            break;
        }
        key = key << 8 | u64::from(byte);
        let Some(letter) = letter_with(key) else {
            continue;
        };
        if rest.get(index + 1) == Some(&b';') {
            return Some((letter, start + index + 3));
        }
        if u8::try_from(letter).is_ok() && letter != '\'' {
            unfinished = Some((letter, start + index + 2));
        }
    }
    let after = &html[unfinished?.1..];
    let ends_name = after.iter().take(LONGEST_STANDARD).find(|byte| !byte.is_ascii_alphanumeric()) == Some(&b';');
    let is_query =
        place == Place::Attribute && after.first().is_some_and(|&byte| byte == b'=' || byte.is_ascii_alphanumeric());
    unfinished.filter(|_| !ends_name && !is_query)
}

pub(crate) fn long_reference(html: &[u8], start: usize) -> Option<(&'static str, usize)> {
    const LONGEST_NAME: usize = 31;
    let rest = &html[start + 1..];
    let length = rest.iter().take(LONGEST_NAME).take_while(|byte| byte.is_ascii_alphanumeric()).count();
    if rest.get(length) != Some(&b';') {
        return None;
    }
    let place = ENTITIES.binary_search_by(|entity| entity.0.as_bytes().cmp(&rest[..length])).ok()?;
    Some((ENTITIES[place].1, start + length + 2))
}

fn numbered(html: &[u8], start: usize) -> Option<(char, usize)> {
    const WINDOWS: [u16; 32] = [
        0x20ac, 0x81, 0x201a, 0x192, 0x201e, 0x2026, 0x2020, 0x2021, 0x2c6, 0x2030, 0x160, 0x2039, 0x152, 0x8d, 0x17d,
        0x8f, 0x90, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014, 0x2dc, 0x2122, 0x161, 0x203a, 0x153, 0x9d,
        0x17e, 0x178,
    ];
    const UNKNOWN: u32 = 0x11_0000;
    let is_hex = matches!(html.get(start), Some(b'x' | b'X'));
    let radix = if is_hex { 16 } else { 10 };
    let digits = start + usize::from(is_hex);
    let mut end = digits;
    let mut code = 0;
    while let Some(digit) = html.get(end).and_then(|&byte| char::from(byte).to_digit(radix)) {
        code = UNKNOWN.min(code * radix + digit);
        end += 1;
    }
    if end == digits {
        return None;
    }
    end += usize::from(html.get(end) == Some(&b';'));
    if let 0x80..0xa0 = code {
        code = WINDOWS[code as usize - 0x80].into();
    }
    let letter = char::from_u32(code).filter(|&letter| letter != '\0');
    Some((letter.unwrap_or(char::REPLACEMENT_CHARACTER), end))
}

pub(crate) fn letter(name: &[u8]) -> Option<char> {
    if name.len() > LONGEST {
        return None;
    }
    let key = name.iter().fold(0, |key, &byte| key << 8 | u64::from(byte));
    letter_with(key)
}

fn letter_with(key: u64) -> Option<char> {
    let place = NAMES.binary_search_by_key(&key, |name| name.0).ok()?;
    char::from_u32(NAMES[place].1)
}
