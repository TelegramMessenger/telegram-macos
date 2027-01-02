use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasherDefault, Hasher};

use telegram_characters::{canonical, cluster_end};

/// A fast multiplicative hasher for the short keys of the emoji tables (they are never attacker-chosen).
#[derive(Default)]
pub(crate) struct QuickHasher(u64);

const SEED: u64 = 0x51_7c_c1_b7_27_22_0a_95;

impl QuickHasher {
    #[inline]
    fn add(&mut self, word: u64) {
        self.0 = (self.0.rotate_left(5) ^ word).wrapping_mul(SEED);
    }
}

impl Hasher for QuickHasher {
    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let (words, tail) = bytes.as_chunks::<8>();
        for word in words {
            self.add(u64::from_le_bytes(*word));
        }
        if !tail.is_empty() {
            let mut last = [0; 8];
            last[..tail.len()].copy_from_slice(tail);
            self.add(u64::from_le_bytes(last) ^ (tail.len() as u64) << 56);
        }
    }

    #[inline]
    fn write_u8(&mut self, byte: u8) {
        self.add(u64::from(byte));
    }

    #[inline]
    fn write_u32(&mut self, value: u32) {
        self.add(u64::from(value));
    }

    #[inline]
    fn finish(&self) -> u64 {
        self.0 ^ self.0 >> 29
    }
}

pub(crate) type Quick = BuildHasherDefault<QuickHasher>;

pub const CATEGORIES: usize = 8;
pub const MAXIMUM_PER_CATEGORY: usize = 2000;
pub const MAXIMUM_TOTAL: usize = 5000;
pub const MAXIMUM_EXCLUDED: usize = 1000;
pub const MAXIMUM_SCALARS: usize = 16;

const PEOPLE: usize = 0;
const ANIMALS: usize = 1;
const FOOD: usize = 2;
const ACTIVITY: usize = 3;
const TRAVEL: usize = 4;
const OBJECTS: usize = 5;
const SYMBOLS: usize = 6;
const FLAGS: usize = 7;

#[derive(Debug, PartialEq, Eq)]
pub enum OrderingError<'a> {
    CategoryCount,
    TooManyEmoji,
    InvalidEmoji(&'a str),
    Duplicate(&'a str),
}

pub fn panel<'a>(
    categories: &[Vec<&'a str>; CATEGORIES],
    excluded: &[&str],
    inventory: &[(&str, &'a str)],
) -> [Vec<&'a str>; CATEGORIES] {
    let ordered = categories.iter().map(Vec::len).sum::<usize>();
    let mut known = HashMap::with_capacity_and_hasher(ordered + excluded.len(), Quick::default());
    let mut slots = Vec::with_capacity(ordered);
    let mut first_scalar = HashMap::with_capacity_and_hasher(ordered, Quick::default());
    for (index, values) in categories.iter().enumerate() {
        for &value in values {
            let slot = *known.entry(stable(key(value))).or_insert(slots.len());
            slots.push(slot);
            if let Some(first) = value.chars().next() {
                first_scalar.entry(first).or_insert(index);
            }
        }
    }
    let excluded_slot = slots.len();
    for &value in excluded {
        known.entry(stable(key(value))).or_insert(excluded_slot);
    }
    let mut found = vec![false; excluded_slot + 1];
    let mut unknown = Vec::new();
    for &(key, value) in inventory {
        if let Some(&slot) = known.get(&stable(key)) {
            found[slot] = true;
        } else if is_panel_candidate(value) {
            unknown.push(value);
        }
    }
    let mut rows: [Vec<&str>; CATEGORIES] = Default::default();
    let mut slots = slots.into_iter();
    for (values, row) in categories.iter().zip(&mut rows) {
        row.reserve(values.len());
        for (&value, slot) in values.iter().zip(slots.by_ref()) {
            if found[slot] {
                row.push(value);
            }
        }
    }
    unknown.sort_unstable();
    for value in unknown {
        rows[category(value, |first| first_scalar.get(&first).copied())].push(value);
    }
    rows
}

pub fn key(value: &str) -> Cow<'_, str> {
    if value.contains('\u{fe0f}') {
        value.replace('\u{fe0f}', "").into()
    } else {
        value.into()
    }
}

pub fn split(value: &str) -> Vec<&str> {
    let mut parts = Vec::new();
    let (mut start, mut at) = (0, 0);
    while at < value.len() {
        let end = cluster_end(value, at).max(at + 1);
        if &value[at..end] == " " {
            if start < at {
                parts.push(&value[start..at]);
            }
            start = end;
        }
        at = end;
    }
    if start < value.len() {
        parts.push(&value[start..]);
    }
    parts
}

pub fn is_panel_candidate(value: &str) -> bool {
    !value
        .chars()
        .any(|scalar| matches!(scalar, '\u{1f3fb}'..='\u{1f3ff}'))
}

pub fn category(value: &str, ordered: impl Fn(char) -> Option<usize>) -> usize {
    let Some(first) = value.chars().next() else {
        return SYMBOLS;
    };
    if value
        .chars()
        .all(|scalar| matches!(scalar, '\u{1f1e6}'..='\u{1f1ff}'))
        || matches!(first, '\u{1f3f3}' | '\u{1f3f4}')
    {
        return FLAGS;
    }
    if let Some(index) = ordered(first).filter(|&index| index < CATEGORIES) {
        return index;
    }
    match u32::from(first) {
        0x1f600..=0x1f64f
        | 0x1f910..=0x1f92f
        | 0x1f970..=0x1f97f
        | 0x1f9d0..=0x1f9df
        | 0x1fac0..=0x1facf
        | 0x1fae0..=0x1faff => PEOPLE,
        0x1f400..=0x1f43f | 0x1f980..=0x1f9af | 0x1fab0..=0x1fabf => ANIMALS,
        0x1f330..=0x1f37f | 0x1f950..=0x1f96f | 0x1fad0..=0x1fadf => FOOD,
        0x1f380..=0x1f3cf | 0x1f93a..=0x1f94f | 0x1fa80..=0x1fa8f => ACTIVITY,
        0x1f680..=0x1f6ff | 0x1f3d0..=0x1f3f0 => TRAVEL,
        0x1f4a0..=0x1f5ff | 0x1fa70..=0x1fa7f | 0x1fa90..=0x1faaf => OBJECTS,
        _ => SYMBOLS,
    }
}

pub fn is_emoji_sequence(value: &str) -> bool {
    let count = value.chars().take(MAXIMUM_SCALARS + 1).count();
    if count == 0 || count > MAXIMUM_SCALARS {
        return false;
    }
    let is_keycap = count >= 2 && value.ends_with('\u{20e3}');
    let mut pictographs = 0;
    for (index, scalar) in value.chars().enumerate() {
        match u32::from(scalar) {
            0x200d | 0xfe0f | 0xe0020..=0xe007f if index == 0 => return false,
            0x200d | 0xfe0f | 0xe0020..=0xe007f => {}
            0x20e3 if is_keycap && index == count - 1 => {}
            0x23 | 0x2a | 0x30..=0x39 if is_keycap && index == 0 => pictographs += 1,
            0x1f3fb..=0x1f3ff if index != 0 || count == 1 => pictographs += 1,
            0x1f3fb..=0x1f3ff => return false,
            value if is_pictographic(value) => pictographs += 1,
            _ => return false,
        }
    }
    pictographs > 0
}

fn is_pictographic(value: u32) -> bool {
    matches!(
        value,
        0xa9 | 0xae
            | 0x203c
            | 0x2049
            | 0x2122
            | 0x2139
            | 0x2194..=0x2199
            | 0x21a9
            | 0x21aa
            | 0x231a
            | 0x231b
            | 0x2328
            | 0x23cf
            | 0x23e9..=0x23f3
            | 0x23f8..=0x23fa
            | 0x24c2
            | 0x25aa
            | 0x25ab
            | 0x25b6
            | 0x25c0
            | 0x25fb..=0x25fe
            | 0x2600..=0x27bf
            | 0x2934
            | 0x2935
            | 0x2b05..=0x2b07
            | 0x2b1b
            | 0x2b1c
            | 0x2b50
            | 0x2b55
            | 0x3030
            | 0x303d
            | 0x3297
            | 0x3299
            | 0x1f000..=0x1faff
    )
}

pub fn validate<'a>(
    categories: &[Vec<&'a str>],
    excluded: &[&'a str],
) -> Result<(), OrderingError<'a>> {
    if categories.len() != CATEGORIES {
        return Err(OrderingError::CategoryCount);
    }
    let total = categories.iter().map(Vec::len).sum::<usize>();
    if categories
        .iter()
        .any(|values| values.len() > MAXIMUM_PER_CATEGORY)
        || total > MAXIMUM_TOTAL
        || excluded.len() > MAXIMUM_EXCLUDED
    {
        return Err(OrderingError::TooManyEmoji);
    }
    let mut seen = HashSet::with_capacity_and_hasher(total + excluded.len(), Quick::default());
    for &value in categories.iter().flatten().chain(excluded) {
        if !is_emoji_sequence(value) {
            return Err(OrderingError::InvalidEmoji(value));
        }
        if !seen.insert(key(value)) {
            return Err(OrderingError::Duplicate(value));
        }
    }
    Ok(())
}

pub fn fingerprint(categories: &[Vec<&str>], excluded: &[&str]) -> String {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    let mut feed = |bytes: &[u8]| {
        for &byte in bytes {
            hash = (hash ^ u64::from(byte)).wrapping_mul(0x100_0000_01b3);
        }
    };
    let mut row = |values: &[&str]| {
        for (index, value) in values.iter().enumerate() {
            if index > 0 {
                feed(b" ");
            }
            feed(value.as_bytes());
        }
    };
    for values in categories {
        row(values);
        row(&["\n"]);
    }
    row(excluded);
    format!("{hash:016x}")
}

pub(crate) fn stable<'a>(value: impl Into<Cow<'a, str>>) -> Cow<'a, str> {
    let value = value.into();
    let is_stable = value.chars().all(|scalar| {
        matches!(u32::from(scalar), 0..=0x7f | 0x200d | 0x20e3 | 0x2600..=0x27bf | 0xfe0f | 0x1f000..=0x1faff | 0xe0000..=0xe007f)
    });
    if is_stable {
        return value;
    }
    match canonical(&value) {
        Cow::Borrowed(_) => value,
        Cow::Owned(changed) => changed.into(),
    }
}
