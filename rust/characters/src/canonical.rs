use crate::clusters::combining_class;
use crate::decompositions::DECOMPOSITIONS;
use crate::properties::RANGES;
use std::borrow::Cow;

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

pub fn is_same(left: &str, right: &str) -> bool {
    left == right || canonical(left) == canonical(right)
}
