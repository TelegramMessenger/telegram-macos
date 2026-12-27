use crate::clusters::combining_class;
use crate::decompositions::DECOMPOSITIONS;
use std::borrow::Cow;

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

pub fn is_same(left: &str, right: &str) -> bool {
    left == right || canonical(left) == canonical(right)
}
