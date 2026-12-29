use std::cell::Cell;
use std::sync::OnceLock;
use telegram_input_context::{Platform, query_at};

const CLASSES: &str = include_str!("../../input-context/tests/classes.txt");
const RESULT_BYTES: usize = 40;
const OFFSET_MASK: u64 = 0x3FFF_FFFF;

struct StaticClasses {
    letters: Vec<(u32, u32)>,
    alphanumerics: Vec<(u32, u32)>,
    underscore_marks: Vec<(u32, u32)>,
}

impl StaticClasses {
    fn shared() -> &'static Self {
        static CELL: OnceLock<StaticClasses> = OnceLock::new();
        CELL.get_or_init(|| {
            let parse = |line: &str| -> Vec<(u32, u32)> {
                line.split(',')
                    .filter_map(|word| {
                        let (low, high) = word.split_once('-')?;
                        Some((u32::from_str_radix(low, 16).ok()?, u32::from_str_radix(high, 16).ok()?))
                    })
                    .collect()
            };
            let mut lines = CLASSES.lines();
            Self {
                letters: parse(lines.next().unwrap_or("")),
                alphanumerics: parse(lines.next().unwrap_or("")),
                underscore_marks: parse(lines.next().unwrap_or("")),
            }
        })
    }

    fn contains(ranges: &[(u32, u32)], character: char) -> bool {
        let value = u32::from(character);
        let at = ranges.partition_point(|range| range.1 < value);
        ranges.get(at).is_some_and(|range| range.0 <= value)
    }
}

struct BridgePlatform {
    allow_single_emoji: bool,
    asked_single_emoji: Cell<bool>,
}

impl Platform for BridgePlatform {
    fn is_letter(&self, character: char) -> bool {
        StaticClasses::contains(&StaticClasses::shared().letters, character)
    }

    fn is_alphanumeric(&self, character: char) -> bool {
        StaticClasses::contains(&StaticClasses::shared().alphanumerics, character)
    }

    fn takes_the_underscore(&self, character: char) -> bool {
        StaticClasses::contains(&StaticClasses::shared().underscore_marks, character)
    }

    fn is_one_glyph(&self, _piece: &str) -> bool {
        self.asked_single_emoji.set(true);
        self.allow_single_emoji
    }
}

fn utf16_offset_to_byte(bytes: &[u8], target: usize) -> usize {
    if target == 0 {
        return 0;
    }
    if bytes.is_ascii() {
        return target.min(bytes.len());
    }
    let mut index = 0usize;
    let mut units = 0usize;
    let len = bytes.len();
    const CHUNK: usize = 64;
    while index + CHUNK <= len && target - units >= CHUNK {
        let mut chunk_units = 0usize;
        for &byte in &bytes[index..index + CHUNK] {
            chunk_units += usize::from((byte & 0xC0) != 0x80) + usize::from(byte >= 0xF0);
        }
        if units + chunk_units > target {
            break;
        }
        units += chunk_units;
        index += CHUNK;
        while index < len && (bytes[index] & 0xC0) == 0x80 {
            index += 1;
        }
        if units == target {
            return index;
        }
    }
    while index < len {
        let byte = bytes[index];
        let step_bytes = if byte < 0x80 {
            1
        } else if byte < 0xE0 {
            2
        } else if byte < 0xF0 {
            3
        } else {
            4
        };
        let step_units = if byte >= 0xF0 { 2 } else { 1 };
        let next_units = units + step_units;
        if target == next_units {
            return (index + step_bytes).min(len);
        }
        if target < next_units {
            return (index + 1).min(len);
        }
        units = next_units;
        index += step_bytes;
    }
    len
}

pub fn query(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if output.len() != RESULT_BYTES {
        return false;
    }
    let Ok(text) = std::str::from_utf8(input) else {
        return false;
    };
    let lower_raw = (id & OFFSET_MASK) as usize;
    let upper_raw = ((id >> 30) & OFFSET_MASK) as usize;
    let include_context = (id & (1 << 60)) != 0;
    let allow_single_emoji = (id & (1 << 61)) != 0;
    let offsets_are_bytes = (id & (1 << 62)) != 0;
    let (lower, upper) = if offsets_are_bytes {
        (lower_raw.min(input.len()), upper_raw.min(input.len()))
    } else {
        let lower = utf16_offset_to_byte(input, lower_raw);
        let upper = if upper_raw == lower_raw {
            lower
        } else {
            lower + utf16_offset_to_byte(&input[lower..], upper_raw.saturating_sub(lower_raw))
        };
        (lower, upper)
    };
    let platform = BridgePlatform { allow_single_emoji, asked_single_emoji: Cell::new(false) };
    output.fill(0);
    if let Some(found) = query_at(text, lower..upper, include_context, &platform) {
        output[0..8].copy_from_slice(&(found.range.start as u64).to_ne_bytes());
        output[8..16].copy_from_slice(&(found.range.end as u64).to_ne_bytes());
        if let Some(query_range) = found.query {
            output[16..24].copy_from_slice(&(query_range.start as u64).to_ne_bytes());
            output[24..32].copy_from_slice(&(query_range.end as u64).to_ne_bytes());
            output[34] = 1;
        }
        output[32] = found.kinds;
        output[33] = 1;
        output[35] = u8::from(platform.asked_single_emoji.get());
    }
    true
}

pub fn has_non_letter(id: u64, input: &[u8], output: &mut [u8]) -> bool {
    if id != 0 || output.len() != 1 {
        return false;
    }
    let Ok(text) = std::str::from_utf8(input) else {
        return false;
    };
    let platform = BridgePlatform { allow_single_emoji: false, asked_single_emoji: Cell::new(false) };
    output[0] = u8::from(telegram_input_context::has_non_letter(text, &platform));
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pack(lower: usize, upper: usize, include_context: bool, allow_single_emoji: bool, offsets_are_bytes: bool) -> u64 {
        (lower as u64 & OFFSET_MASK)
            | ((upper as u64 & OFFSET_MASK) << 30)
            | (u64::from(include_context) << 60)
            | (u64::from(allow_single_emoji) << 61)
            | (u64::from(offsets_are_bytes) << 62)
    }

    fn word(output: &[u8], start: usize) -> u64 {
        u64::from_ne_bytes(output[start..start + 8].try_into().unwrap())
    }

    #[test]
    fn handles_ascii_unicode_chunks_selection_and_validation() {
        let mut out = [0u8; RESULT_BYTES];
        assert!(!query(0, b"hi", &mut out[..39]));
        assert!(!query(0, &[0xFF], &mut out));

        let ctx = b"@gif cats";
        assert!(query(pack(9, 9, true, true, false), ctx, &mut out));
        assert_eq!((out[32], out[33], out[34]), (8, 1, 1));
        assert_eq!((word(&out, 0), word(&out, 8), word(&out, 16), word(&out, 24)), (1, 4, 5, 9));

        let prefix = "a".repeat(63) + "😀 #привет";
        let u16_end = prefix.encode_utf16().count();
        assert!(query(pack(u16_end, u16_end, true, true, false), prefix.as_bytes(), &mut out));
        assert_eq!((out[32], out[33]), (1, 1));
        assert_eq!(&prefix[word(&out, 0) as usize..word(&out, 8) as usize], "привет");

        let selected = "hi 😀 there";
        assert!(query(pack(3, 5, true, true, false), selected.as_bytes(), &mut out));
        assert_eq!((out[32], out[33], out[35]), (128, 1, 1));
        assert_eq!(&selected[word(&out, 0) as usize..word(&out, 8) as usize], "😀");

        assert!(query(pack(3, 7, true, false, true), selected.as_bytes(), &mut out));
        assert_eq!(out[33], 0);

        let mut flag = [0u8; 1];
        assert!(has_non_letter(0, "привет".as_bytes(), &mut flag));
        assert_eq!(flag[0], 0);
        assert!(has_non_letter(0, "привет!".as_bytes(), &mut flag));
        assert_eq!(flag[0], 1);
        assert!(!has_non_letter(1, b"a", &mut flag));
        assert!(!has_non_letter(0, &[0xFF], &mut flag));
    }
}
