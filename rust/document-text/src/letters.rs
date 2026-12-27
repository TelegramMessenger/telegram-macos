use telegram_characters::{canonical, joins_the_last, joins_the_next};

use crate::scan::{count, find_byte};

macro_rules! numbers {
    ($name:literal) => {{
        const TEXT: &[u8] = include_bytes!(concat!("tables/", $name, ".txt"));
        const NUMBERS: [u32; count_numbers(TEXT)] = numbers(TEXT);
        &NUMBERS
    }};
}

static PUNCTUATION: &[u32] = numbers!("punctuation");
static SILENT: &[u32] = numbers!("silent");
static WORD: &[u32] = numbers!("word");
static DECIMAL: &[u32] = numbers!("decimal");
static ATTACHED: &[u32] = numbers!("attached");
static FOLD: [[u32; 4]; 1560] = rows(include_bytes!("tables/fold.txt"));

const fn count_numbers(text: &[u8]) -> usize {
    let mut count = 0;
    let mut index = 0;
    while index < text.len() {
        count += (text[index] <= b' ') as usize;
        index += 1;
    }
    count
}

const fn numbers<const N: usize>(text: &[u8]) -> [u32; N] {
    let mut numbers = [0; N];
    let mut place = 0;
    let mut index = 0;
    while index < text.len() {
        match text[index] {
            b' ' | b'\n' => place += 1,
            digit => numbers[place] = numbers[place] << 4 | digit_value(digit),
        }
        index += 1;
    }
    numbers
}

const fn digit_value(digit: u8) -> u32 {
    match digit {
        b'0'..=b'9' => (digit - b'0') as u32,
        _ => (digit - b'a' + 10) as u32,
    }
}

const fn rows<const N: usize>(text: &[u8]) -> [[u32; 4]; N] {
    let mut rows = [[0; 4]; N];
    let mut row = 0;
    let mut place = 0;
    let mut index = 0;
    while index < text.len() {
        match text[index] {
            b'\n' => {
                row += 1;
                place = 0;
            }
            b' ' => place += 1,
            digit => rows[row][place] = rows[row][place] << 4 | digit_value(digit),
        }
        index += 1;
    }
    assert!(row == N);
    rows
}

fn is_within(borders: &[u32], letter: char) -> bool {
    borders.partition_point(|&border| border <= letter.into()) % 2 == 1
}

pub(crate) fn is_space(letter: char) -> bool {
    matches!(letter, ' ' | '\t' | '\n' | '\x0c' | '\r' | '\u{a0}' | '\u{1680}')
        || matches!(letter, '\u{2000}'..='\u{200a}' | '\u{202f}' | '\u{205f}' | '\u{3000}')
}

pub(crate) fn is_punctuation(letter: char) -> bool {
    match u8::try_from(letter) {
        Ok(byte) if byte.is_ascii() => byte.is_ascii_punctuation(),
        _ => is_within(PUNCTUATION, letter),
    }
}

pub(crate) fn is_blank(letter: char) -> bool {
    letter.is_whitespace() || letter == '\u{200b}'
}

pub(crate) fn attaches(letter: char) -> bool {
    !letter.is_ascii() && is_within(ATTACHED, letter)
}

pub(crate) fn is_silent(letter: char) -> bool {
    is_within(SILENT, letter)
}

pub(crate) fn is_word(letter: char) -> bool {
    is_within(WORD, letter)
}

pub(crate) fn is_decimal(letter: char) -> bool {
    if letter.is_ascii() { letter.is_ascii_digit() } else { is_within(DECIMAL, letter) }
}

pub(crate) fn letter_at(text: &[u8], index: usize) -> Option<char> {
    let &first = text.get(index)?;
    if first.is_ascii() {
        return Some(first.into());
    }
    let length = first.leading_ones() as usize;
    let rest = text.get(index + 1..index + length)?;
    char::from_u32(
        rest.iter().fold(u32::from(first) & (0x7f >> length), |code, &byte| code << 6 | u32::from(byte & 0x3f)),
    )
}

pub(crate) fn letter_before(text: &[u8], end: usize) -> Option<char> {
    let continuing = text[..end].iter().rev().take_while(|&&byte| byte & 0xc0 == 0x80);
    letter_at(text, end.checked_sub(continuing.count() + 1)?)
}

pub(crate) fn is_alone(text: &[u8], index: usize) -> bool {
    let is_plain = |index: usize| text.get(index).is_none_or(u8::is_ascii);
    (is_plain(index + 1) || !letter_at(text, index + 1).is_some_and(joins_the_last))
        && (index == 0 || text[index - 1].is_ascii() || !letter_before(text, index).is_some_and(joins_the_next))
}

pub(crate) fn contains(text: &[u8], part: &[u8]) -> bool {
    let mut start = 0;
    while let Some(place) = find_byte(text, start, part[0]) {
        let end = place + part.len();
        if text[place..].starts_with(part) && !letter_at(text, end).is_some_and(attaches) {
            return true;
        }
        start = place + 1;
    }
    false
}

pub(crate) fn count_letters(text: &[u8]) -> usize {
    count(text, |byte| byte & 0xc0 != 0x80)
}

pub(crate) fn utf16_length(text: &[u8]) -> usize {
    count_letters(text) + count(text, |byte| byte >= 0xf0)
}

pub(crate) fn letters(text: &[u8]) -> impl Iterator<Item = char> {
    let mut index = 0;
    std::iter::from_fn(move || {
        let letter = letter_at(text, index)?;
        index += letter.len_utf8();
        Some(letter)
    })
}

pub(crate) fn is_same(first: &[u8], second: &[u8]) -> bool {
    let text = String::from_utf8_lossy;
    first == second || telegram_characters::is_same(&text(first), &text(second))
}

pub(crate) fn folded(text: &[u8]) -> Vec<u8> {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    let mut folded = String::with_capacity(text.len());
    for letter in letters(text) {
        match FOLD.binary_search_by_key(&letter.into(), |row| row[0]) {
            Ok(row) => {
                folded.extend(FOLD[row][1..].iter().filter(|&&part| part > 0).filter_map(|&part| char::from_u32(part)))
            }
            Err(_) => folded.push(letter.to_ascii_lowercase()),
        }
    }
    canonical(&folded).into_owned().into_bytes()
}

pub(crate) fn turns_direction(letter: char) -> bool {
    matches!(letter, '\u{61c}' | '\u{200e}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
}
