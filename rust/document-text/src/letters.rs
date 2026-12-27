use std::iter::once;

use crate::scan::count;

const HANGUL: u32 = 0xac00;

macro_rules! numbers {
    ($name:literal) => {{
        const TEXT: &[u8] = include_bytes!(concat!("tables/", $name, ".txt"));
        const NUMBERS: [u32; count_numbers(TEXT)] = numbers(TEXT);
        &NUMBERS
    }};
}

static PUNCTUATION: &[u32] = numbers!("punctuation");
static JOINING: &[u32] = numbers!("joining");
static PREPENDING: &[u32] = numbers!("prepending");
static SILENT: &[u32] = numbers!("silent");
static WORD: &[u32] = numbers!("word");
static ATTACHED: &[u32] = numbers!("attached");
static ORDER: &[u32] = numbers!("order");
static FOLD: Mapping<1560, 3> = Mapping::new(include_bytes!("tables/fold.txt"));
static DECOMPOSED: Mapping<2061, 4> = Mapping::new(include_bytes!("tables/decomposed.txt"));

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

struct Mapping<const N: usize, const LENGTH: usize> {
    letters: [u32; N],
    values: [[u32; LENGTH]; N],
}

impl<const N: usize, const LENGTH: usize> Mapping<N, LENGTH> {
    const fn new(text: &[u8]) -> Self {
        let mut letters = [0; N];
        let mut values = [[0; LENGTH]; N];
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
                digit if place == 0 => letters[row] = letters[row] << 4 | digit_value(digit),
                digit => {
                    let value = &mut values[row][place - 1];
                    *value = *value << 4 | digit_value(digit);
                }
            }
            index += 1;
        }
        assert!(row == N);
        Self { letters, values }
    }

    fn append(&self, letter: u32, output: &mut Vec<u32>) {
        match self.letters.binary_search(&letter) {
            Ok(row) => output.extend(self.values[row].iter().filter(|&&value| value > 0)),
            Err(_) => output.push(letter),
        }
    }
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

pub(crate) fn joins_previous(letter: char) -> bool {
    !letter.is_ascii() && is_within(JOINING, letter)
}

pub(crate) fn joins_next(letter: char) -> bool {
    !letter.is_ascii() && is_within(PREPENDING, letter)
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
    (is_plain(index + 1) || !letter_at(text, index + 1).is_some_and(joins_previous))
        && (index == 0 || text[index - 1].is_ascii() || !letter_before(text, index).is_some_and(joins_next))
}

fn count_letters(text: &[u8]) -> usize {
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
    first == second
        || !(first.is_ascii() && second.is_ascii())
            && decomposed(letters(first).map(u32::from)) == decomposed(letters(second).map(u32::from))
}

pub(crate) fn folded(text: &[u8]) -> Vec<u8> {
    if text.is_ascii() {
        return text.to_ascii_lowercase();
    }
    let mut folded = Vec::with_capacity(text.len());
    for letter in letters(text) {
        match u8::try_from(letter) {
            Ok(byte) if byte.is_ascii() => folded.push(byte.to_ascii_lowercase().into()),
            _ => FOLD.append(letter.into(), &mut folded),
        }
    }
    let letters = decomposed(folded.into_iter());
    letters.into_iter().filter_map(char::from_u32).collect::<String>().into_bytes()
}

fn decomposed(letters: impl Iterator<Item = u32>) -> Vec<u32> {
    let mut output = Vec::new();
    for letter in letters {
        match letter {
            0..0xc0 => output.push(letter),
            HANGUL..0xd7a4 => {
                let place = letter - HANGUL;
                let last = Some(place % 28).filter(|&last| last > 0);
                output.extend(
                    once(0x1100 + place / 588)
                        .chain(once(0x1161 + place % 588 / 28))
                        .chain(last.map(|last| 0x11a7 + last)),
                );
            }
            _ => DECOMPOSED.append(letter, &mut output),
        }
    }
    output.chunk_by_mut(|_, &next| order(next) > 0).for_each(|part| {
        let first = usize::from(order(part[0]) == 0);
        part[first..].sort_by_key(|&letter| order(letter));
    });
    output
}

fn order(letter: u32) -> u32 {
    let (rows, _) = ORDER.as_chunks::<3>();
    let next = rows.partition_point(|&[first, ..]| first <= letter);
    match next.checked_sub(1).map(|row| rows[row]) {
        Some([_, end, order]) if letter < end => order,
        _ => 0,
    }
}

pub(crate) fn turns_direction(letter: char) -> bool {
    matches!(letter, '\u{61c}' | '\u{200e}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}')
}
