use crate::clusters::{combining_class, joins_the_last};
use crate::decompositions::DECOMPOSITIONS;
use crate::properties::RANGES;
use std::borrow::Cow;

const SYLLABLES: u32 = 0xAC00;
const LEADING: u32 = 0x1100;
const VOWELS: u32 = 0x1161;
const TRAILING: u32 = 0x11A7;

#[inline]
fn syllable(value: u32) -> Option<[u32; 3]> {
    let index = value.checked_sub(SYLLABLES).filter(|&index| index < 11_172)?;
    Some([LEADING + index / 588, VOWELS + index % 588 / 28, TRAILING + index % 28])
}

const PLAIN_AFTER: usize = 0x3_0000;
const DECOMP_FAST_AFTER: usize = 0x2000;
static CHANGED: [u64; PLAIN_AFTER / 64] = changed();
static NEEDS_COMPOSE: [u64; PLAIN_AFTER / 64] = needs_compose_table();
static DECOMP_INDEX: [u16; DECOMP_FAST_AFTER] = decomp_index();
static COMPOSITE_TABLE: [u16; 4096] = composite_table();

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

#[inline]
const fn hash_bytes(bytes: &[u8]) -> u64 {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    let mut i = 0;
    while i < bytes.len() {
        hash = (hash ^ bytes[i] as u64).wrapping_mul(0x100_0000_01b3);
        i += 1;
    }
    hash
}

#[inline]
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

const fn composite_table() -> [u16; 4096] {
    let mut table = [0u16; 4096];
    let mut index = 0;
    while index < DECOMPOSITIONS.len() {
        let (whole, parts) = DECOMPOSITIONS[index];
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
    table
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
    let table = composite_table();
    let mut index = 0;
    while index < DECOMPOSITIONS.len() {
        let whole = DECOMPOSITIONS[index].0;
        if (whole as usize) < PLAIN_AFTER {
            let v = whole as usize;
            needs[v / 64] |= 1 << (v % 64);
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

#[inline(always)]
fn needs_compose_code(value: u32) -> bool {
    let index = value as usize;
    if index < PLAIN_AFTER {
        (NEEDS_COMPOSE[index / 64] >> (index % 64)) & 1 != 0
    } else {
        char::from_u32(value).is_some_and(follows_a_part)
    }
}

#[inline]
fn skip_ascii(bytes: &[u8], mut i: usize) -> usize {
    while let Some(chunk) = bytes[i..].first_chunk::<8>() {
        if u64::from_ne_bytes(*chunk) & 0x8080_8080_8080_8080 != 0 {
            break;
        }
        i += 8;
    }
    while i < bytes.len() && bytes[i] < 0x80 {
        i += 1;
    }
    i
}

#[inline]
fn first_non_plain(bytes: &[u8]) -> Option<(usize, u32, usize)> {
    let mut i = 0;
    while let Some(rest) = bytes.get(i..) {
        let (code, len) = match *rest {
            [..0x80, ..] => {
                i += 1;
                if bytes.get(i).is_some_and(|&b| b < 0x80) {
                    i = skip_ascii(bytes, i);
                }
                continue;
            }
            [b0 @ ..=0xDF, b1, ..] => ((((b0 & 0x1F) as u32) << 6) | (b1 & 0x3F) as u32, 2),
            [b0 @ ..=0xEF, b1, b2, ..] => {
                (((b0 & 0x0F) as u32) << 12 | ((b1 & 0x3F) as u32) << 6 | (b2 & 0x3F) as u32, 3)
            }
            [b0, b1, b2, b3, ..] => (
                ((b0 & 0x07) as u32) << 18
                    | ((b1 & 0x3F) as u32) << 12
                    | ((b2 & 0x3F) as u32) << 6
                    | (b3 & 0x3F) as u32,
                4,
            ),
            _ => return None,
        };
        if (code as usize) < PLAIN_AFTER && (CHANGED[code as usize / 64] >> (code as usize % 64)) & 1 != 0 {
            return Some((i, code, len));
        }
        i += len;
    }
    None
}

#[inline]
fn first_needs_compose(bytes: &[u8]) -> Option<(usize, usize)> {
    let mut i = 0;
    let mut prev = 0;
    while let Some(rest) = bytes.get(i..) {
        let (code, len) = match *rest {
            [..0x80, ..] => {
                prev = i;
                i += 1;
                if bytes.get(i).is_some_and(|&b| b < 0x80) {
                    i = skip_ascii(bytes, i);
                    prev = i - 1;
                }
                continue;
            }
            [b0 @ ..=0xDF, b1, ..] => ((((b0 & 0x1F) as u32) << 6) | (b1 & 0x3F) as u32, 2),
            [b0 @ ..=0xEF, b1, b2, ..] => {
                (((b0 & 0x0F) as u32) << 12 | ((b1 & 0x3F) as u32) << 6 | (b2 & 0x3F) as u32, 3)
            }
            [b0, b1, b2, b3, ..] => (
                ((b0 & 0x07) as u32) << 18
                    | ((b1 & 0x3F) as u32) << 12
                    | ((b2 & 0x3F) as u32) << 6
                    | (b3 & 0x3F) as u32,
                4,
            ),
            _ => return None,
        };
        if needs_compose_code(code) {
            return Some((prev, i));
        }
        prev = i;
        i += len;
    }
    None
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

#[inline]
fn sort_marks(text: &mut String, marks: &mut Vec<(u8, char)>) {
    if !marks.is_empty() {
        if marks.len() > 1 {
            marks.sort_by_key(|mark| mark.0);
        }
        text.extend(marks.drain(..).map(|mark| mark.1));
    }
}

#[inline]
fn push_mark_or_char(text: &mut String, marks: &mut Vec<(u8, char)>, character: char) {
    let class = combining_class(character);
    if class == 0 {
        sort_marks(text, marks);
        text.push(character);
    } else {
        marks.push((class, character));
    }
}

#[inline]
fn push_decomposed(text: &mut String, marks: &mut Vec<(u8, char)>, value: u32) {
    if let Some(parts) = syllable(value) {
        sort_marks(text, marks);
        for part in parts {
            if part != TRAILING
                && let Some(ch) = char::from_u32(part)
            {
                text.push(ch);
            }
        }
    } else if let Some(parts) = decomposition(value) {
        for part in parts.chars() {
            push_mark_or_char(text, marks, part);
        }
    } else if let Some(character) = char::from_u32(value) {
        push_mark_or_char(text, marks, character);
    }
}

fn canonical_from(
    text: &str,
    out: &mut String,
    marks: &mut Vec<(u8, char)>,
    first_hit: usize,
    first_code: u32,
    first_len: usize,
) {
    out.clear();
    out.push_str(&text[..first_hit]);
    marks.clear();
    push_decomposed(out, marks, first_code);
    let bytes = text.as_bytes();
    let mut i = first_hit + first_len;
    let mut copied = i;
    while let Some(rest) = bytes.get(i..) {
        let (code, len) = match *rest {
            [..0x80, ..] => {
                let mut next = i + 1;
                if bytes.get(next).is_some_and(|&b| b < 0x80) {
                    next = skip_ascii(bytes, next);
                }
                sort_marks(out, marks);
                out.push_str(&text[copied..next]);
                i = next;
                copied = next;
                continue;
            }
            [b0 @ ..=0xDF, b1, ..] => ((((b0 & 0x1F) as u32) << 6) | (b1 & 0x3F) as u32, 2),
            [b0 @ ..=0xEF, b1, b2, ..] => {
                (((b0 & 0x0F) as u32) << 12 | ((b1 & 0x3F) as u32) << 6 | (b2 & 0x3F) as u32, 3)
            }
            [b0, b1, b2, b3, ..] => (
                ((b0 & 0x07) as u32) << 18
                    | ((b1 & 0x3F) as u32) << 12
                    | ((b2 & 0x3F) as u32) << 6
                    | (b3 & 0x3F) as u32,
                4,
            ),
            _ => break,
        };
        if (code as usize) < PLAIN_AFTER && (CHANGED[code as usize / 64] >> (code as usize % 64)) & 1 != 0 {
            if copied < i {
                sort_marks(out, marks);
                out.push_str(&text[copied..i]);
            }
            push_decomposed(out, marks, code);
            copied = i + len;
        }
        i += len;
    }
    sort_marks(out, marks);
    out.push_str(&text[copied..]);
}

pub fn canonical(text: &str) -> Cow<'_, str> {
    let Some((hit, code, len)) = first_non_plain(text.as_bytes()) else {
        return text.into();
    };
    let mut out = String::with_capacity(text.len());
    let mut marks = Vec::new();
    canonical_from(text, &mut out, &mut marks, hit, code, len);
    out.into()
}

#[inline]
fn composite_bytes(parts: &[u8]) -> Option<char> {
    let mut slot = (hash_bytes(parts) as usize) & 4095;
    loop {
        let entry_idx = COMPOSITE_TABLE[slot];
        if entry_idx == 0 {
            return None;
        }
        let entry = DECOMPOSITIONS[entry_idx as usize - 1];
        if entry.1.as_bytes() == parts {
            return char::from_u32(entry.0);
        }
        slot = (slot + 1) & 4095;
    }
}

#[inline]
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
    let bytes = text.as_bytes();
    let Some((first_from, first_hit)) = first_needs_compose(bytes) else {
        return text.into();
    };
    let mut result = String::with_capacity(text.len());
    let mut scratch = String::new();
    let mut decomp_marks = Vec::new();
    let mut marks = String::new();
    let mut parts_heap = String::new();
    result.push_str(&text[..first_from]);
    let mut from = first_from;
    let mut cursor = first_hit;
    loop {
        let mut end = cursor;
        while end < bytes.len() && bytes[end] >= 0x80 {
            end += 1;
        }
        compose_segment(&text[from..end], &mut result, &mut scratch, &mut decomp_marks, &mut marks, &mut parts_heap);
        let Some((rel_from, rel_hit)) = first_needs_compose(&bytes[end..]) else {
            result.push_str(&text[end..]);
            return result.into();
        };
        result.push_str(&text[end..end + rel_from]);
        from = end + rel_from;
        cursor = end + rel_hit;
    }
}

#[inline]
fn compose_segment(
    text: &str,
    result: &mut String,
    scratch: &mut String,
    decomp_marks: &mut Vec<(u8, char)>,
    marks: &mut String,
    parts_heap: &mut String,
) {
    let source = if let Some((hit, code, len)) = first_non_plain(text.as_bytes()) {
        canonical_from(text, scratch, decomp_marks, hit, code, len);
        scratch.as_str()
    } else {
        text
    };
    marks.clear();
    let mut parts_buf = [0u8; 16];
    let mut parts_len = 0usize;
    let mut using_heap = false;
    let mut starter = None;
    let mut last_class = 0u8;
    for character in source.chars() {
        let class = if character.is_ascii() { 0 } else { combining_class(character) };
        if let Some(first) = starter.filter(|_| marks.is_empty() || last_class < class)
            && follows_a_part(character)
        {
            if let Some(whole) = composed_syllable(first, character) {
                starter = Some(whole);
                continue;
            }
            let whole = if !using_heap {
                let mut saved_len = parts_len;
                let mut ok = true;
                if saved_len == 0 {
                    let fl = first.len_utf8();
                    if fl <= parts_buf.len() {
                        first.encode_utf8(&mut parts_buf[..fl]);
                        saved_len = fl;
                    } else {
                        ok = false;
                    }
                }
                let cl = character.len_utf8();
                if ok && saved_len + cl <= parts_buf.len() {
                    character.encode_utf8(&mut parts_buf[saved_len..saved_len + cl]);
                    let new_len = saved_len + cl;
                    let found = composite_bytes(&parts_buf[..new_len]);
                    if found.is_some() {
                        parts_len = new_len;
                    }
                    found
                } else {
                    parts_heap.clear();
                    if parts_len == 0 {
                        parts_heap.push(first);
                    } else if let Ok(existing) = std::str::from_utf8(&parts_buf[..parts_len]) {
                        parts_heap.push_str(existing);
                    }
                    let count = parts_heap.len();
                    parts_heap.push(character);
                    using_heap = true;
                    let found = composite_bytes(parts_heap.as_bytes());
                    if found.is_none() {
                        parts_heap.truncate(count);
                    }
                    found
                }
            } else {
                let count = parts_heap.len();
                parts_heap.push(character);
                let found = composite_bytes(parts_heap.as_bytes());
                if found.is_none() {
                    parts_heap.truncate(count);
                }
                found
            };
            if whole.is_some() {
                starter = whole;
                continue;
            }
        }
        if class == 0 {
            result.extend(starter.replace(character));
            if !marks.is_empty() {
                result.push_str(marks);
                marks.clear();
            }
            parts_len = 0;
            using_heap = false;
        } else {
            marks.push(character);
        }
        last_class = class;
    }
    result.extend(starter);
    result.push_str(marks);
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
