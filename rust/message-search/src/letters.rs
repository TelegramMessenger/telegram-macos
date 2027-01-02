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

#[inline(always)]
fn letter_at(text: &str, place: usize) -> Letter {
    let byte = |offset: usize| text.as_bytes().get(place + offset).copied().unwrap_or(0);
    let low = |offset: usize| usize::from(byte(offset) & 63);
    let first = byte(0);
    if first.is_ascii() {
        let (change, marks) = ASCII[usize::from(first & 127)];
        return Letter { change, marks, size: 1 };
    }
    let (page, last, size) = match first {
        ..0xe0 => (usize::from(first & 31), 1, 2),
        0xe0..0xf0 => (usize::from(first & 15) << 6 | low(1), 2, 3),
        _ => (usize::from(first & 7) << 12 | low(1) << 6 | low(2), 3, 4),
    };
    let (change, marks) = match PLACES.get(page) {
        Some(&place) => KINDS[usize::from(PAGES[usize::from(place)][low(last)])],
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
    let (mut copied, mut place, mut marks) = (0, 0, STEADY | ALONE);
    while place < text.len() {
        let mut letter = letter_at(text, place);
        if FOLD_GREEK && text.as_bytes()[place..].starts_with("ς".as_bytes()) {
            letter.change = 'ς' as u16 ^ 'σ' as u16;
        } else if FOLD_GREEK && text.as_bytes()[place..].starts_with("µ".as_bytes()) {
            letter.change = 'µ' as u16 ^ 'μ' as u16;
        }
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

pub fn words(text: &str) -> impl Iterator<Item = &str> {
    let mut place = 0;
    let mut next_boundary = move |has_mark: bool| {
        while place < text.len() {
            let at = place;
            let letter = letter_at(text, at);
            place += usize::from(letter.size);
            if (letter.marks & WORD != 0 || holds_a_conjunct(text, at)) != has_mark {
                return at;
            }
        }
        place
    };
    std::iter::from_fn(move || {
        let start = next_boundary(false);
        let end = next_boundary(true);
        (start < end).then(|| &text[start..end])
    })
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
