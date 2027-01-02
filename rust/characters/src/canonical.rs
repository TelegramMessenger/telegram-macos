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
const DECOMP_FAST_AFTER: usize = 0x2000;
static CHANGED: [u64; PLAIN_AFTER / 64] = changed();
static NEEDS_COMPOSE: [u64; PLAIN_AFTER / 64] = needs_compose_table();
static DECOMP_INDEX: [u16; DECOMP_FAST_AFTER] = decomp_index();

const fn is_never_composed_code(value: u32) -> bool {
    matches!(
        value,
        0x344
            | 0x958..=0x95F
            | 0x9DC..=0x9DF
            | 0xA33
            | 0xA36
            | 0xA59..=0xA5E
            | 0xB5C..=0xB5D
            | 0xF43..=0xFB9
            | 0x2ADC
            | 0xFB1D..=0xFB4E
            | 0x1D15E..=0x1D164
            | 0x1D1BB..=0x1D1C0
    )
}

const fn is_plain_code(value: u32) -> bool {
    let index = value as usize;
    if index >= PLAIN_AFTER {
        true
    } else {
        (CHANGED[index / 64] >> (index % 64)) & 1 == 0
    }
}

const fn combining_class_code(value: u32) -> u8 {
    let mut lo = 0;
    let mut hi = RANGES.len();
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        if RANGES[mid].1 < value {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    if lo < RANGES.len() && RANGES[lo].0 <= value { RANGES[lo].3 } else { 0 }
}

const fn follows_a_part_code(value: u32) -> bool {
    use crate::clusters::Property;
    if value == 0x200D || (value >= 0x1161 && value <= 0x11C2) || value == 0x16D67 {
        return true;
    }
    if (value >= 0x1100 && value <= 0x11FF)
        || (value >= 0x3400 && value <= 0xD7FF)
        || (value >= 0x1F1E6 && value <= 0x1F1FF)
    {
        return false;
    }
    let mut lo = 0;
    let mut hi = RANGES.len();
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        if RANGES[mid].1 < value {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    lo < RANGES.len()
        && RANGES[lo].0 <= value
        && matches!(RANGES[lo].2, Property::Extend | Property::Joiner | Property::Spacing)
}

const fn hash_bytes(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    let mut i = 0;
    while i < bytes.len() {
        hash = (hash ^ bytes[i] as u64).wrapping_mul(0x100_0000_01b3);
        i += 1;
    }
    hash
}

const fn same_bytes(a: &[u8], b: &[u8]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut i = 0;
    while i < a.len() {
        if a[i] != b[i] {
            return false;
        }
        i += 1;
    }
    true
}

const fn lookup_composite(table: &[u16; 4096], prefix: &[u8]) -> u32 {
    let mut slot = (hash_bytes(prefix) as usize) & 4095;
    while table[slot] != 0 {
        let entry = DECOMPOSITIONS[table[slot] as usize - 1];
        if same_bytes(entry.1.as_bytes(), prefix) {
            return entry.0;
        }
        slot = (slot + 1) & 4095;
    }
    0
}

const fn is_nfc_self_entry(table: &[u16; 4096], whole: u32, bytes: &[u8]) -> bool {
    if whole as usize >= PLAIN_AFTER || is_never_composed_code(whole) || combining_class_code(whole) != 0 {
        return false;
    }
    if follows_a_part_code(whole) {
        return false;
    }
    let mut i = 0;
    let mut count = 0usize;
    let mut last_cc = 0u8;
    while i < bytes.len() {
        let b0 = bytes[i];
        let (code, len) = if b0 < 0x80 {
            (b0 as u32, 1)
        } else if b0 < 0xE0 {
            (((b0 & 0x1F) as u32) << 6 | (bytes[i + 1] & 0x3F) as u32, 2)
        } else if b0 < 0xF0 {
            (
                ((b0 & 0x0F) as u32) << 12
                    | ((bytes[i + 1] & 0x3F) as u32) << 6
                    | (bytes[i + 2] & 0x3F) as u32,
                3,
            )
        } else {
            (
                ((b0 & 0x07) as u32) << 18
                    | ((bytes[i + 1] & 0x3F) as u32) << 12
                    | ((bytes[i + 2] & 0x3F) as u32) << 6
                    | (bytes[i + 3] & 0x3F) as u32,
                4,
            )
        };
        let end = i + len;
        if count == 0 {
            if !is_plain_code(code)
                || follows_a_part_code(code)
                || (code >= 0x1100 && code <= 0x1112)
                || (code >= 0xAC00 && code <= 0xD7A3)
            {
                return false;
            }
        } else {
            let cc = combining_class_code(code);
            if cc == 0 || cc < last_cc || !follows_a_part_code(code) {
                return false;
            }
            last_cc = cc;
            let found = lookup_composite(table, bytes.split_at(end).0);
            if found == 0 || (end == bytes.len() && found != whole) {
                return false;
            }
        }
        count += 1;
        i = end;
    }
    count >= 2
}

const fn needs_compose_table() -> [u64; PLAIN_AFTER / 64] {
    use crate::clusters::Property;
    let mut needs = [0u64; PLAIN_AFTER / 64];
    let mut table = [0u16; 4096];
    let mut index = 0;
    while index < DECOMPOSITIONS.len() {
        let (whole, parts) = DECOMPOSITIONS[index];
        if (whole as usize) < PLAIN_AFTER {
            let v = whole as usize;
            needs[v / 64] |= 1 << (v % 64);
        }
        if !is_never_composed_code(whole) {
            let bytes = parts.as_bytes();
            let mut slot = (hash_bytes(bytes) as usize) & 4095;
            while table[slot] != 0 {
                if same_bytes(DECOMPOSITIONS[table[slot] as usize - 1].1.as_bytes(), bytes) {
                    break;
                }
                slot = (slot + 1) & 4095;
            }
            if table[slot] == 0 {
                table[slot] = (index + 1) as u16;
            }
        }
        index += 1;
    }
    index = 0;
    while index < RANGES.len() {
        let (first, last, property, class) = RANGES[index];
        if class != 0 || matches!(property, Property::Extend | Property::Joiner | Property::Spacing) {
            let mut value = first as usize;
            while value <= last as usize && value < PLAIN_AFTER {
                needs[value / 64] |= 1 << (value % 64);
                value += 1;
            }
        }
        index += 1;
    }
    needs[0x200D / 64] |= 1 << (0x200D % 64);
    let mut value = 0x1161usize;
    while value <= 0x11C2 {
        needs[value / 64] |= 1 << (value % 64);
        value += 1;
    }
    needs[0x16D67 / 64] |= 1 << (0x16D67 % 64);
    index = 0;
    while index < DECOMPOSITIONS.len() {
        let (whole, parts) = DECOMPOSITIONS[index];
        if is_nfc_self_entry(&table, whole, parts.as_bytes()) {
            let v = whole as usize;
            needs[v / 64] &= !(1 << (v % 64));
        }
        index += 1;
    }
    needs
}

const fn decomp_index() -> [u16; DECOMP_FAST_AFTER] {
    let mut table = [0u16; DECOMP_FAST_AFTER];
    let mut index = 0;
    while index < DECOMPOSITIONS.len() {
        let value = DECOMPOSITIONS[index].0 as usize;
        if value < DECOMP_FAST_AFTER {
            table[value] = (index + 1) as u16;
        }
        index += 1;
    }
    table
}

#[inline]
fn decomposition(value: u32) -> Option<&'static str> {
    if (value as usize) < DECOMP_FAST_AFTER {
        let slot = DECOMP_INDEX[value as usize];
        (slot != 0).then(|| DECOMPOSITIONS[slot as usize - 1].1)
    } else {
        DECOMPOSITIONS.binary_search_by_key(&value, |entry| entry.0).ok().map(|index| DECOMPOSITIONS[index].1)
    }
}

#[inline]
fn needs_compose(character: char) -> bool {
    let value = character as usize;
    if value < PLAIN_AFTER {
        (NEEDS_COMPOSE[value / 64] >> (value % 64)) & 1 != 0
    } else {
        follows_a_part(character)
    }
}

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
    #[inline]
    fn push_decomposed(&mut self, character: char) {
        let value = u32::from(character);
        if let Some(parts) = syllable(value) {
            self.sort_marks();
            let parts = parts.into_iter().filter(|&part| part != TRAILING);
            self.text.extend(parts.filter_map(char::from_u32));
        } else if let Some(parts) = decomposition(value) {
            parts.chars().for_each(|part| self.push(part));
        } else {
            self.push(character);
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
        letters.push_decomposed(character);
    }
    letters.sort_marks();
    letters.text.push_str(&text[copied..]);
    letters.text.into()
}

fn is_never_composed(character: char) -> bool {
    is_never_composed_code(u32::from(character))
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
    let mut rest = text;
    while let Some(start) = rest.as_bytes().iter().position(|byte| !byte.is_ascii()) {
        let end = rest.as_bytes()[start..].iter().position(u8::is_ascii).map_or(rest.len(), |n| start + n);
        if rest[start..end].chars().any(needs_compose) {
            let mut result = String::with_capacity(text.len());
            let from = start.saturating_sub(1);
            let prefix = text.len() - rest.len();
            result.push_str(&text[..prefix + from]);
            compose(&rest[from..end], &mut result);
            compose_rest(&rest[end..], &mut result);
            return result.into();
        }
        rest = &rest[end..];
    }
    text.into()
}

fn compose_rest(mut rest: &str, result: &mut String) {
    while let Some(start) = rest.as_bytes().iter().position(|byte| !byte.is_ascii()) {
        let end = rest.as_bytes()[start..].iter().position(u8::is_ascii).map_or(rest.len(), |n| start + n);
        let from = start.saturating_sub(1);
        result.push_str(&rest[..from]);
        compose(&rest[from..end], result);
        rest = &rest[end..];
    }
    result.push_str(rest);
}

fn compose(text: &str, result: &mut String) {
    if !text.chars().any(needs_compose) {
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
    } else if let Some(parts) = decomposition(value) {
        parts.chars().next()?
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
