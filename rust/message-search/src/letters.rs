use crate::marks::{ALONE, STEADY, WORD, is_word};

use telegram_characters::joins_the_last;

include!(concat!(env!("OUT_DIR"), "/letters.rs"));

const LANES: usize = 32;

static ASCII: [(u16, u8); 128] = {
    let mut kinds = [KINDS[0]; 128];
    let mut byte = 0;
    while byte < 128 {
        kinds[byte] = KINDS[PAGES[PLACES[byte / 64] as usize][byte % 64] as usize];
        byte += 1;
    }
    kinds
};

#[derive(Clone, Copy)]
struct Letter {
    change: u16,
    marks: u8,
    size: u8,
}

static ASCII_WORD: [bool; 128] = {
    let mut table = [false; 128];
    let mut byte = 0usize;
    while byte < 128 {
        table[byte] = ASCII[byte].1 & WORD != 0;
        byte += 1;
    }
    table
};

#[inline(always)]
fn is_ascii_word(byte: u8) -> bool {
    ASCII_WORD[usize::from(byte & 127)]
}

#[inline(always)]
fn letter_at(text: &str, place: usize) -> Letter {
    let bytes = text.as_bytes();
    let first = bytes[place];
    if first.is_ascii() {
        let (change, marks) = ASCII[usize::from(first)];
        return Letter { change, marks, size: 1 };
    }
    let byte = |offset: usize| bytes.get(place + offset).copied().unwrap_or(0);
    let low = |offset: usize| usize::from(byte(offset) & 63);
    let (page, last, size) = match first {
        ..0xe0 => (usize::from(first & 31), low(1), 2),
        0xe0..0xf0 => (usize::from(first & 15) << 6 | low(1), low(2), 3),
        _ => (usize::from(first & 7) << 12 | low(1) << 6 | low(2), low(3), 4),
    };
    let (change, marks) = match PLACES.get(page) {
        Some(&place) => KINDS[usize::from(PAGES[usize::from(place)][last])],
        None if text[place..].chars().next().is_some_and(is_word) => (0, WORD),
        None => (0, 0),
    };
    Letter { change, marks, size }
}

pub(crate) struct Lowered<'a> {
    pub text: &'a str,
    pub stand_alone: bool,
}

pub(crate) fn lowered<'a, const FOLD_GREEK: bool>(text: &'a str, buffer: &'a mut String) -> Option<Lowered<'a>> {
    buffer.clear();
    if text.is_ascii() {
        buffer.push_str(text);
        buffer.make_ascii_lowercase();
        return Some(Lowered { text: buffer, stand_alone: !text.contains('\r') });
    }
    let bytes = text.as_bytes();
    let (mut copied, mut place, mut marks) = (0, 0, STEADY | ALONE);
    while place < bytes.len() {
        let first = bytes[place];
        if first.is_ascii() {
            let (change, m) = ASCII[usize::from(first)];
            marks &= m;
            if change != 0 {
                buffer.push_str(&text[copied..place]);
                copied = place + 1;
                buffer.push((first ^ change as u8) as char);
            }
            place += 1;
            continue;
        }
        if first < 0xe0 && let Some(&b1) = bytes.get(place + 1) {
            let page = usize::from(first & 31);
            if let Some(&p) = PLACES.get(page) {
                let (mut change, m) = KINDS[usize::from(PAGES[usize::from(p)][usize::from(b1 & 63)])];
                if FOLD_GREEK {
                    if first == 0xcf && b1 == 0x82 {
                        change = 'ς' as u16 ^ 'σ' as u16;
                    } else if first == 0xc2 && b1 == 0xb5 {
                        change = 'µ' as u16 ^ 'μ' as u16;
                    }
                }
                marks &= m;
                if change != 0 {
                    buffer.push_str(&text[copied..place]);
                    copied = place + 2;
                    let upper = u32::from(text[place..].chars().next()?);
                    buffer.push(char::from_u32(upper ^ u32::from(change))?);
                }
                place += 2;
                continue;
            }
        }
        let letter = letter_at(text, place);
        marks &= letter.marks;
        if letter.change != 0 {
            buffer.push_str(&text[copied..place]);
            copied = place + usize::from(letter.size);
            let upper = u32::from(text[place..].chars().next()?);
            buffer.push(char::from_u32(upper ^ u32::from(letter.change))?);
        }
        place += usize::from(letter.size);
    }
    if marks & STEADY == 0 {
        return None;
    }
    let text = if copied == 0 {
        text
    } else {
        buffer.push_str(&text[copied..]);
        buffer
    };
    Some(Lowered { text, stand_alone: marks & ALONE != 0 })
}

fn holds_a_conjunct(text: &str, place: usize) -> bool {
    let Some(after) = text[place..].strip_prefix('\u{200d}') else { return false };
    let (Some(virama), Some(next)) = (text[..place].chars().next_back(), after.chars().next()) else { return false };
    matches!(virama, '\u{94d}' | '\u{9cd}' | '\u{acd}' | '\u{b4d}' | '\u{c4d}' | '\u{d4d}')
        && next as u32 >> 7 == virama as u32 >> 7
        && next.is_alphabetic()
        && !joins_the_last(next)
}

enum Words<'a> {
    Ascii { text: &'a str, bytes: &'a [u8], place: usize },
    Unicode { text: &'a str, bytes: &'a [u8], place: usize },
}

impl<'a> Iterator for Words<'a> {
    type Item = &'a str;

    #[inline]
    fn next(&mut self) -> Option<&'a str> {
        match self {
            Self::Ascii { text, bytes, place } => {
                let mut i = *place;
                while i < bytes.len() && !is_ascii_word(bytes[i]) {
                    i += 1;
                }
                let start = i;
                while i < bytes.len() && is_ascii_word(bytes[i]) {
                    i += 1;
                }
                *place = i;
                (start < i).then(|| &text[start..i])
            }
            Self::Unicode { text, bytes, place } => {
                let mut i = *place;
                let start = loop {
                    if i >= bytes.len() {
                        *place = i;
                        return None;
                    }
                    let at = i;
                    let b = bytes[at];
                    if b.is_ascii() {
                        i += 1;
                        if is_ascii_word(b) {
                            break at;
                        }
                    } else if b < 0xe0 && let Some(&b1) = bytes.get(at + 1) && let Some(&p) = PLACES.get(usize::from(b & 31)) {
                        i += 2;
                        if KINDS[usize::from(PAGES[usize::from(p)][usize::from(b1 & 63)])].1 & WORD != 0 {
                            break at;
                        }
                    } else {
                        let letter = letter_at(text, at);
                        i += usize::from(letter.size);
                        if letter.marks & WORD != 0 || (b == 0xe2 && holds_a_conjunct(text, at)) {
                            break at;
                        }
                    }
                };
                let end = loop {
                    if i >= bytes.len() {
                        break i;
                    }
                    let at = i;
                    let b = bytes[at];
                    if b.is_ascii() {
                        if !is_ascii_word(b) {
                            break at;
                        }
                        i += 1;
                    } else if b < 0xe0 && let Some(&b1) = bytes.get(at + 1) && let Some(&p) = PLACES.get(usize::from(b & 31)) {
                        if KINDS[usize::from(PAGES[usize::from(p)][usize::from(b1 & 63)])].1 & WORD == 0 {
                            break at;
                        }
                        i += 2;
                    } else {
                        let letter = letter_at(text, at);
                        if letter.marks & WORD == 0 && !(b == 0xe2 && holds_a_conjunct(text, at)) {
                            break at;
                        }
                        i += usize::from(letter.size);
                    }
                };
                *place = i;
                (start < end).then(|| &text[start..end])
            }
        }
    }
}

pub fn words(text: &str) -> impl Iterator<Item = &str> {
    if text.is_ascii() {
        Words::Ascii { text, bytes: text.as_bytes(), place: 0 }
    } else {
        Words::Unicode { text, bytes: text.as_bytes(), place: 0 }
    }
}

pub(crate) struct Needle<'a> {
    text: &'a str,
    places: [usize; 2],
    double_s: bool,
}

impl<'a> Needle<'a> {
    pub fn new(text: &'a str) -> Self {
        let first = text.chars().next().map_or(1, char::len_utf8);
        let places = [first, text.len()].map(|end| end.saturating_sub(1));
        Self { text, places, double_s: text.contains("ss") || text.contains('ß') }
    }

    pub fn text(&self) -> &'a str {
        self.text
    }

    pub fn has_double_s(&self) -> bool {
        self.double_s
    }

    pub fn find(&self, text: &str) -> Option<usize> {
        if self.text.is_empty() {
            return Some(0);
        }
        let (text, needle) = (text.as_bytes(), self.text.as_bytes());
        let starts = text.len().checked_sub(needle.len())? + 1;
        let [first, last] = self.places.map(|place| needle[place]);
        let [fronts, backs] = self.places.map(|place| &text[place..place + starts]);
        let is_match =
            |&start: &usize| fronts[start] == first && backs[start] == last && text[start..].starts_with(needle);
        let mut start = 0;
        while start + LANES <= starts {
            let parts = [fronts, backs].map(|part| part[start..].first_chunk::<LANES>());
            let [Some(front), Some(back)] = parts else { break };
            let mut found = false;
            for lane in 0..LANES {
                found |= (front[lane] == first) & (back[lane] == last);
            }
            if found && let Some(place) = (start..start + LANES).find(is_match) {
                return Some(place);
            }
            start = if start + LANES < starts { (start + LANES).min(starts - LANES) } else { starts };
        }
        (start..starts).find(is_match)
    }
}

#[cfg(test)]
mod tests {
    use super::{LANES, Needle, letter_at, lowered, words};
    use crate::marks::{STEADY, is_word};
    use crate::text::{boundaries, lower, normalized, second_parts};

    fn check(text: &str) {
        let lowercase = lower(text);
        let mut buffer = String::new();
        if let Some(lowered) = lowered::<false>(text, &mut buffer) {
            assert_eq!(lowered.text, lowercase, "{text:?}");
            assert_eq!(normalized(&lowercase), lowercase, "{text:?}");
            if lowered.stand_alone {
                assert_eq!(boundaries(text).count(), text.chars().count(), "{text:?}");
                assert_eq!(boundaries(&lowercase).count(), lowercase.chars().count(), "{text:?}");
            }
        }
        let expected = text.split(|letter| !is_word(letter)).filter(|word| !word.is_empty());
        assert!(words(text).eq(expected), "{text:?}");
    }

    #[test]
    fn letters_like_the_long_way() {
        let marks = second_parts();
        for letter in (0..0x3000).chain((0x3000..0x11_0000).step_by(97)).filter_map(char::from_u32) {
            let known = letter_at(letter.encode_utf8(&mut [0; 4]), 0);
            if known.marks & STEADY != 0 {
                assert!(letter.to_lowercase().all(|lower| !marks.contains(&lower)), "{letter:?}");
            }
            check(&format!("{letter}a{letter}{letter}Я"));
        }
    }

    #[test]
    fn places_like_the_standard_library() {
        let mut state = 7_u32;
        let mut next = |count: usize| {
            state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (state >> 16) as usize % count
        };
        for _ in 0..20_000 {
            let mut letters =
                |count| (0..count).map(|_| ['a', 'b', 'я', 'б', '\u{2014}', '👍'][next(6)]).collect::<String>();
            let text = letters(LANES * 3);
            let needle = letters(1 + text.len() % 4);
            for text in [text.as_str(), &needle, ""] {
                for needle in [needle.as_str(), "", "a"] {
                    assert_eq!(Needle::new(needle).find(text), text.find(needle), "{needle:?} in {text:?}");
                }
            }
        }
    }
}
