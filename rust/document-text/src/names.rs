use crate::markdown::entities::{self, HASH_SEED, hash_step};

pub(crate) const LONGEST: usize = 8;
const TABLE_SIZE: usize = 1024;
const TABLE_MASK: usize = TABLE_SIZE - 1;
const TABLE_SHIFT: u32 = 54;
const TABLE_PRIME: u64 = 0x9e37_79b9_7f4a_7c15;

static NAMES: [(u64, u32); TABLE_SIZE] = names(include_bytes!("tables/names.txt"));

#[inline]
const fn name_slot(key: u64) -> usize {
    (key.wrapping_mul(TABLE_PRIME) >> TABLE_SHIFT) as usize
}

const fn names(text: &[u8]) -> [(u64, u32); TABLE_SIZE] {
    let mut table = [(0, 0); TABLE_SIZE];
    let mut filled = 0;
    let mut index = 0;
    while index < text.len() {
        let mut name = (0u64, 0u32);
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
        assert!(name.0 != 0);
        let mut slot = name_slot(name.0);
        while table[slot].0 != 0 {
            slot = (slot + 1) & TABLE_MASK;
        }
        table[slot] = name;
        filled += 1;
    }
    assert!(filled == 259);
    table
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
    let mut key = 0u64;
    let mut length = 0;
    let limit = rest.len().min(LONGEST);
    while length < limit && rest[length].is_ascii_alphanumeric() {
        key = key << 8 | u64::from(rest[length]);
        length += 1;
    }
    if length < 2 {
        return None;
    }
    if rest.get(length) == Some(&b';') {
        return letter_with(key).map(|letter| (letter, start + length + 2));
    }
    let mut prefix_key = 0u64;
    let mut unfinished = None;
    for (index, &byte) in rest[..length].iter().enumerate() {
        prefix_key = prefix_key << 8 | u64::from(byte);
        if index == 0 {
            continue;
        }
        let Some(letter) = letter_with(prefix_key) else {
            continue;
        };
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
    let limit = rest.len().min(LONGEST_NAME);
    let mut length = 0;
    let mut hash = HASH_SEED;
    while length < limit {
        let byte = rest[length];
        if !byte.is_ascii_alphanumeric() {
            break;
        }
        hash = hash_step(hash, byte);
        length += 1;
    }
    if length < 2 || rest.get(length) != Some(&b';') {
        return None;
    }
    let value = entities::lookup_with_hash(&rest[..length], hash)?;
    Some((value, start + length + 2))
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

#[inline]
pub(crate) fn letter(name: &[u8]) -> Option<char> {
    if name.len() < 2 || name.len() > LONGEST {
        return None;
    }
    let key = name.iter().fold(0u64, |key, &byte| key << 8 | u64::from(byte));
    letter_with(key)
}

#[inline]
fn letter_with(key: u64) -> Option<char> {
    let mut slot = name_slot(key);
    loop {
        let (entry_key, value) = NAMES[slot];
        if entry_key == 0 {
            return None;
        }
        if entry_key == key {
            return char::from_u32(value);
        }
        slot = (slot + 1) & TABLE_MASK;
    }
}
