use crate::clusters::{combining_class, joins_the_last};
use crate::decompositions::DECOMPOSITIONS;
use std::borrow::Cow;
use std::sync::LazyLock;

const SYLLABLES: u32 = 0xAC00;
const LEADING: u32 = 0x1100;
const VOWELS: u32 = 0x1161;
const TRAILING: u32 = 0x11A7;

fn syllable(value: u32) -> Option<[u32; 3]> {
    let index = value.checked_sub(SYLLABLES).filter(|&index| index < 11_172)?;
    Some([LEADING + index / 588, VOWELS + index % 588 / 28, TRAILING + index % 28])
}

fn push(character: char, result: &mut Vec<char>) {
    let value = u32::from(character);
    if value < 0xC0 {
        return result.push(character);
    }
    if let Some(parts) = syllable(value) {
        let parts = parts.into_iter().filter(|&part| part != TRAILING);
        return result.extend(parts.filter_map(char::from_u32));
    }
    match DECOMPOSITIONS.binary_search_by_key(&value, |entry| entry.0) {
        Ok(index) => result.extend(DECOMPOSITIONS[index].1.chars()),
        Err(_) => result.push(character),
    }
}

pub fn canonical(text: &str) -> Cow<'_, str> {
    if text.is_ascii() {
        return text.into();
    }
    let mut result = Vec::with_capacity(text.len());
    text.chars().for_each(|character| push(character, &mut result));
    let is_a_mark = |character: &char| combining_class(*character) != 0;
    let mut start = 0;
    while let Some(first) = result[start..].iter().position(is_a_mark) {
        let marks = &mut result[start + first..];
        let count = marks.iter().position(|character| !is_a_mark(character)).unwrap_or(marks.len());
        marks[..count].sort_by_key(|&mark| combining_class(mark));
        start += first + count;
    }
    result.into_iter().collect()
}

fn is_never_composed(character: char) -> bool {
    matches!(
        character,
        '\u{344}'
            | '\u{958}'..='\u{95F}'
            | '\u{9DC}'..='\u{9DF}'
            | '\u{A33}'
            | '\u{A36}'
            | '\u{A59}'..='\u{A5E}'
            | '\u{B5C}'..='\u{B5D}'
            | '\u{F43}'..='\u{FB9}'
            | '\u{2ADC}'
            | '\u{FB1D}'..='\u{FB4E}'
            | '\u{1D15E}'..='\u{1D164}'
            | '\u{1D1BB}'..='\u{1D1C0}'
    )
}

fn parts_of(index: u16) -> &'static str {
    DECOMPOSITIONS[usize::from(index)].1
}

fn composite(parts: &str) -> Option<char> {
    static BY_PARTS: LazyLock<Vec<u16>> = LazyLock::new(|| {
        let may_be_composed =
            |entry: &(u32, &str)| char::from_u32(entry.0).is_some_and(|whole| !is_never_composed(whole));
        let entries = (0..).zip(&DECOMPOSITIONS).filter(|(_, entry)| may_be_composed(entry));
        let mut indices: Vec<_> = entries.map(|(index, _)| index).collect();
        indices.sort_by_key(|&index| parts_of(index));
        indices.dedup_by_key(|&mut index| parts_of(index));
        indices
    });
    let index = BY_PARTS[BY_PARTS.binary_search_by_key(&parts, |&index| parts_of(index)).ok()?];
    char::from_u32(DECOMPOSITIONS[usize::from(index)].0)
}

fn composed_syllable(first: char, second: char) -> Option<char> {
    let (first, second) = (u32::from(first), u32::from(second));
    if let (Some(leading @ ..19), Some(vowel @ ..21)) = (first.checked_sub(LEADING), second.checked_sub(VOWELS)) {
        return char::from_u32(SYLLABLES + (leading * 21 + vowel) * 28);
    }
    let has_no_trailing = first.checked_sub(SYLLABLES).is_some_and(|index| index < 11_172 && index % 28 == 0);
    let trailing = second.checked_sub(TRAILING).filter(|index| (1..28).contains(index) && has_no_trailing)?;
    char::from_u32(first + trailing)
}

pub fn follows_a_part(character: char) -> bool {
    joins_the_last(character) || matches!(character, '\u{1161}'..='\u{11C2}' | '\u{16D67}')
}

pub fn composed(text: &str) -> Cow<'_, str> {
    if text.is_ascii() {
        return text.into();
    }
    let mut result = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(start) = rest.as_bytes().iter().position(|byte| !byte.is_ascii()) {
        let end = rest.as_bytes()[start..].iter().position(u8::is_ascii).map_or(rest.len(), |n| start + n);
        let from = start.saturating_sub(1);
        result.push_str(&rest[..from]);
        compose(&rest[from..end], &mut result);
        rest = &rest[end..];
    }
    result.push_str(rest);
    result.into()
}

fn compose(text: &str, result: &mut String) {
    let (mut parts, mut marks) = (String::new(), String::new());
    let (mut starter, mut last_class) = (None, 0);
    for character in canonical(text).chars() {
        let class = if character.is_ascii() { 0 } else { combining_class(character) };
        if let Some(first) = starter.filter(|_| marks.is_empty() || last_class < class)
            && follows_a_part(character)
        {
            if parts.is_empty() {
                parts.push(first);
            }
            let count = parts.len();
            parts.push(character);
            let whole = composed_syllable(first, character).or_else(|| composite(&parts));
            if whole.is_some() {
                starter = whole;
                continue;
            }
            parts.truncate(count);
        }
        if class == 0 {
            result.extend(starter.replace(character));
            if !marks.is_empty() {
                result.push_str(&marks);
                marks.clear();
            }
            parts.clear();
        } else {
            marks.push(character);
        }
        last_class = class;
    }
    result.extend(starter);
    result.push_str(&marks);
}

pub fn is_same(left: &str, right: &str) -> bool {
    if left == right {
        return true;
    }
    if let Some((a, b)) = left.bytes().zip(right.bytes()).find(|(a, b)| a != b)
        && a.is_ascii()
        && b.is_ascii()
    {
        return false;
    }
    canonical(left) == canonical(right)
}
