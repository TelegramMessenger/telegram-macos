#![forbid(unsafe_code)]

use std::ops::Range;

use telegram_characters::is_same;

#[derive(Debug, PartialEq, Eq)]
pub struct Inserted {
    pub argument: Option<usize>,
    pub utf16: Range<usize>,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Formatted {
    pub text: String,
    pub inserted: Vec<Inserted>,
}

struct Slot {
    range: Range<usize>,
    position: Option<i64>,
}

impl Slot {
    fn argument(&self, count: usize) -> Option<usize> {
        let index = usize::try_from(self.position?).ok()?.checked_sub(1)?;
        (index < count).then_some(index)
    }

    fn order(&self, index: usize) -> i64 {
        self.position.unwrap_or(index as i64)
    }
}

const DIGIT_ZEROS: [u32; 76] = [
    0x0030, 0x0660, 0x06F0, 0x07C0, 0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66, 0x0CE6, 0x0D66, 0x0DE6,
    0x0E50, 0x0ED0, 0x0F20, 0x1040, 0x1090, 0x17E0, 0x1810, 0x1946, 0x19D0, 0x1A80, 0x1A90, 0x1B50, 0x1BB0, 0x1C40,
    0x1C50, 0xA620, 0xA8D0, 0xA900, 0xA9D0, 0xA9F0, 0xAA50, 0xABF0, 0xFF10, 0x104A0, 0x10D30, 0x10D40, 0x11066,
    0x110F0, 0x11136, 0x111D0, 0x112F0, 0x11450, 0x114D0, 0x11650, 0x116C0, 0x116D0, 0x116DA, 0x11730, 0x118E0,
    0x11950, 0x11BF0, 0x11C50, 0x11D50, 0x11DA0, 0x11F50, 0x16130, 0x16A60, 0x16AC0, 0x16B50, 0x16D70, 0x1CCF0,
    0x1D7CE, 0x1D7D8, 0x1D7E2, 0x1D7EC, 0x1D7F6, 0x1E140, 0x1E2F0, 0x1E4F0, 0x1E5F1, 0x1E950, 0x1FBF0,
];

/// Tolong Siki digits, added in Unicode 17: digits for Foundation on a current Mac, not yet on Linux.
const NEWER_ZERO: u32 = 0x11DE0;

fn is_digit(letter: char) -> bool {
    if letter.is_ascii() {
        return letter.is_ascii_digit();
    }
    let code = u32::from(letter);
    if cfg!(target_vendor = "apple") && code.wrapping_sub(NEWER_ZERO) < 10 {
        return true;
    }
    let before = DIGIT_ZEROS.partition_point(|zero| *zero <= code);
    before > 0 && code - DIGIT_ZEROS[before - 1] < 10
}

impl Formatted {
    /// The UTF-16 range of the first inserted argument that equals `wanted` as two Swift strings do, that is
    /// canonically. An empty `wanted` has no range.
    pub fn range_of(&self, arguments: &[&str], wanted: &str) -> Option<Range<usize>> {
        let is_wanted = |argument: usize| arguments.get(argument).is_some_and(|value| is_same(value, wanted));
        let part = self.inserted.iter().find(|part| !wanted.is_empty() && part.argument.is_some_and(is_wanted));
        part.map(|part| part.utf16.clone())
    }
}

fn skip_position(format: &str, start: usize) -> usize {
    let rest = &format[start..];
    let end = rest.find(|letter| !is_digit(letter)).unwrap_or(0);
    if end > 0 && rest.as_bytes()[end] == b'$' { start + end + 1 } else { start }
}

fn placeholder_end(format: &str, start: usize) -> Option<usize> {
    let bytes = format.as_bytes();
    let mut place = skip_position(format, start + 1);
    if bytes.get(place).is_some_and(u8::is_ascii_digit) && bytes.get(place + 1) == Some(&b'%') {
        place = skip_position(format, place + 2);
    }
    matches!(bytes.get(place), Some(b'@' | b'd' | b'f')).then_some(place + 1)
}

fn slots(format: &str) -> impl Iterator<Item = Slot> {
    let mut from = 0;
    std::iter::from_fn(move || {
        while let Some(found) = format[from..].find('%') {
            let start = from + found;
            let Some(end) = placeholder_end(format, start) else {
                from = start + 1;
                continue;
            };
            let written = (end - start >= 4).then(|| &format[start + 1..end - 2]);
            let position = written.and_then(|digits| digits.parse().ok());
            from = end;
            return Some(Slot { range: start..end, position });
        }
        None
    })
}

fn chosen(slots: &[Slot], count: usize) -> Vec<Option<usize>> {
    let mut chosen = vec![None; slots.len()];
    if count == 0 {
        return chosen;
    }
    let mut order: Vec<usize> = (0..slots.len()).collect();
    order.sort_by_key(|&i| slots[i].order(i));
    if count >= slots.len() {
        for (rank, i) in order.into_iter().enumerate() {
            chosen[i] = Some(count - slots.len() + rank);
        }
    } else {
        let same = |&a: &usize, &b: &usize| slots[a].order(a) == slots[b].order(b);
        let groups = order.chunk_by(same).count();
        if groups <= count {
            for (rank, group) in order.chunk_by(same).enumerate() {
                for &i in group {
                    chosen[i] = Some(count - groups + rank);
                }
            }
        }
    }
    chosen
}

fn utf16_length(text: &str) -> usize {
    if text.is_ascii() {
        return text.len();
    }
    text.bytes().map(|byte| usize::from(byte & 0xC0 != 0x80) + usize::from(byte >= 0xF0)).sum()
}

pub fn format(format: &str, arguments: &[&str]) -> Formatted {
    let mut remaining = slots(format);
    let Some(first) = remaining.next() else {
        return Formatted { text: format.to_owned(), inserted: Vec::new() };
    };
    let many;
    let (slots, capacity) = if let Some(second) = remaining.next() {
        many = [first, second].into_iter().chain(remaining).collect::<Vec<_>>();
        (many.as_slice(), format.len())
    } else {
        let value = first.argument(arguments.len()).map(|i| arguments[i]).or_else(|| arguments.last().copied());
        let size = format.len() - first.range.len() + value.map_or(0, str::len);
        (std::slice::from_ref(&first), size)
    };
    let mut text = String::with_capacity(capacity);
    let mut inserted = Vec::with_capacity(slots.len());
    let (mut cursor, mut length) = (0, 0);
    let numbered = slots.iter().all(|slot| slot.argument(arguments.len()).is_some());
    let ordered =
        || arguments.len() >= slots.len() && slots.iter().enumerate().map(|(i, slot)| slot.order(i)).is_sorted();
    let choices = (!numbered && !ordered()).then(|| chosen(slots, arguments.len()));
    for (index, slot) in slots.iter().enumerate() {
        let argument = if numbered {
            slot.argument(arguments.len())
        } else if let Some(choices) = &choices {
            choices[index]
        } else {
            Some(arguments.len() - slots.len() + index)
        };
        let literal = &format[cursor..slot.range.start];
        let value = argument.map_or("", |argument| arguments[argument]);
        text.push_str(literal);
        text.push_str(value);
        let start = length + utf16_length(literal);
        length = start + utf16_length(value);
        inserted.push(Inserted { argument, utf16: start..length });
        cursor = slot.range.end;
    }
    text.push_str(&format[cursor..]);
    Formatted { text, inserted }
}
