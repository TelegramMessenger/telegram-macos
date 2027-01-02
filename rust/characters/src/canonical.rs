use crate::clusters::{combining_class, joins_the_last};
use crate::decompositions::DECOMPOSITIONS;
use crate::properties::RANGES;
use std::borrow::Cow;
use std::collections::HashMap;
use std::hash::BuildHasherDefault;
use std::sync::LazyLock;

const SYLLABLES: u32 = 0xAC00;
const LEADING: u32 = 0x1100;
const VOWELS: u32 = 0x1161;
const TRAILING: u32 = 0x11A7;

fn syllable(value: u32) -> Option<[u32; 3]> {
    let index = value.checked_sub(SYLLABLES).filter(|&index| index < 11_172)?;
    Some([LEADING + index / 588, VOWELS + index % 588 / 28, TRAILING + index % 28])
}

const PLAIN_AFTER: usize = 0x3_0000;
static CHANGED: [u64; PLAIN_AFTER / 64] = changed();

const fn changed() -> [u64; PLAIN_AFTER / 64] {
    let mut changed = [0; PLAIN_AFTER / 64];
    let mut index = 0;
    while index < DECOMPOSITIONS.len() {
        let value = DECOMPOSITIONS[index].0 as usize;
        changed[value / 64] |= 1 << (value % 64);
        index += 1;
    }
    let mut value = SYLLABLES as usize;
    while value < SYLLABLES as usize + 11_172 {
        changed[value / 64] |= 1 << (value % 64);
        value += 1;
    }
    index = 0;
    while index < RANGES.len() {
        let (first, last, _, class) = RANGES[index];
        value = first as usize;
        while class != 0 && value <= last as usize {
            changed[value / 64] |= 1 << (value % 64);
            value += 1;
        }
        index += 1;
    }
    changed
}

#[inline]
pub(crate) fn is_plain(character: char) -> bool {
    let value = character as usize;
    CHANGED.get(value / 64).is_none_or(|changed| changed >> (value % 64) & 1 == 0)
}

struct Letters {
    text: String,
    marks: Vec<(u8, char)>,
}

impl Letters {
    fn sort_marks(&mut self) {
        if !self.marks.is_empty() {
            self.marks.sort_by_key(|mark| mark.0);
            self.text.extend(self.marks.drain(..).map(|mark| mark.1));
        }
    }

    fn push(&mut self, character: char) {
        let class = combining_class(character);
        if class == 0 {
            self.sort_marks();
            self.text.push(character);
        } else {
            self.marks.push((class, character));
        }
    }
}

pub fn canonical(text: &str) -> Cow<'_, str> {
    if text.is_ascii() || text.chars().all(is_plain) {
        return text.into();
    }
    let mut letters = Letters { text: String::with_capacity(text.len()), marks: Vec::new() };
    let mut copied = 0;
    for (start, character) in text.char_indices().filter(|(_, character)| !is_plain(*character)) {
        if copied < start {
            letters.sort_marks();
            letters.text.push_str(&text[copied..start]);
        }
        copied = start + character.len_utf8();
        let value = u32::from(character);
        if let Some(parts) = syllable(value) {
            letters.sort_marks();
            let parts = parts.into_iter().filter(|&part| part != TRAILING);
            letters.text.extend(parts.filter_map(char::from_u32));
        } else if let Ok(index) = DECOMPOSITIONS.binary_search_by_key(&value, |entry| entry.0) {
            DECOMPOSITIONS[index].1.chars().for_each(|part| letters.push(part));
        } else {
            letters.push(character);
        }
    }
    letters.sort_marks();
    letters.text.push_str(&text[copied..]);
    letters.text.into()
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

#[derive(Default)]
struct PartsHasher(u64);

impl std::hash::Hasher for PartsHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.0 = (self.0.rotate_left(5) ^ u64::from(byte)).wrapping_mul(0x51_7c_c1_b7_27_22_0a_95);
        }
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0 ^ self.0 >> 32
    }
}

fn composite(parts: &str) -> Option<char> {
    static BY_PARTS: LazyLock<HashMap<&'static str, char, BuildHasherDefault<PartsHasher>>> = LazyLock::new(|| {
        let mut wholes = HashMap::with_capacity_and_hasher(DECOMPOSITIONS.len(), BuildHasherDefault::default());
        for &(whole, parts) in &DECOMPOSITIONS {
            if let Some(whole) = char::from_u32(whole).filter(|&whole| !is_never_composed(whole)) {
                wholes.entry(parts).or_insert(whole);
            }
        }
        wholes
    });
    BY_PARTS.get(parts).copied()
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
    if text.chars().all(|character| is_plain(character) && !follows_a_part(character)) {
        result.push_str(text);
        return;
    }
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

fn first_part(character: char) -> Option<char> {
    let value = u32::from(character);
    let first = if is_plain(character) {
        character
    } else if let Some([leading, ..]) = syllable(value) {
        char::from_u32(leading)?
    } else if let Ok(index) = DECOMPOSITIONS.binary_search_by_key(&value, |entry| entry.0) {
        DECOMPOSITIONS[index].1.chars().next()?
    } else {
        character
    };
    (combining_class(first) == 0).then_some(first)
}

pub fn is_same(left: &str, right: &str) -> bool {
    if left == right {
        return true;
    }
    let Some((mut change, (a, b))) = left.bytes().zip(right.bytes()).enumerate().find(|(_, (a, b))| a != b) else {
        return false;
    };
    if a.is_ascii() && b.is_ascii() {
        return false;
    }
    while !left.is_char_boundary(change) {
        change -= 1;
    }
    let first = |text: &str| text[change..].chars().next().and_then(first_part);
    match (first(left), first(right)) {
        (Some(a), Some(b)) => a == b && canonical(&left[change..]) == canonical(&right[change..]),
        _ => canonical(left) == canonical(right),
    }
}
