#![forbid(unsafe_code)]

mod inventory;
mod panel;

pub use inventory::{BUNDLED_VERSION, bundled, shortcuts, spellings, structural};
pub use panel::{
    CATEGORIES, MAXIMUM_EXCLUDED, MAXIMUM_PER_CATEGORY, MAXIMUM_SCALARS, MAXIMUM_TOTAL,
    OrderingError, category, fingerprint, is_emoji_sequence, is_panel_candidate, key, panel, split,
    validate,
};

const JOIN: char = '\u{200d}';
const SELECTOR: char = '\u{fe0f}';

#[derive(Debug, PartialEq, Eq)]
pub struct Sequences {
    pub text: String,
    pub ends: Vec<usize>,
}

pub fn sequences(names: &[&str], skip_skin_tones: bool) -> Sequences {
    let mut text = String::new();
    let mut ends = Vec::with_capacity(names.len());
    let mut scalars = Vec::new();
    for name in names {
        let start = text.len();
        if append(name, skip_skin_tones, &mut scalars, &mut text).is_none() {
            text.truncate(start);
        }
        ends.push(text.len());
    }
    Sequences { text, ends }
}

const HEX: [u8; 256] = {
    let mut digits = [u8::MAX; 256];
    let mut i = 0;
    while i < 16 {
        digits[b"0123456789abcdef"[i] as usize] = i as u8;
        digits[b"0123456789ABCDEF"[i] as usize] = i as u8;
        i += 1;
    }
    digits
};

fn scalar(part: &[u8]) -> Option<char> {
    let digits = part.strip_prefix(b"u")?;
    if !(4..=6).contains(&digits.len()) {
        return None;
    }
    let mut scalar = 0;
    for &byte in digits {
        let digit = HEX[byte as usize];
        if digit == u8::MAX {
            return None;
        }
        scalar = (scalar << 4) | u32::from(digit);
    }
    char::from_u32(scalar)
}

fn append(name: &str, skip: bool, scratch: &mut Vec<char>, text: &mut String) -> Option<()> {
    if !name.starts_with('u') {
        return None;
    }
    let mut fields = name.as_bytes().split(|&b| b == b'.');
    let head = fields.next()?;
    let tones = match fields.clone().next() {
        Some([a @ b'0'..=b'5']) => Some((*a - b'0', 0)),
        Some([a @ b'0'..=b'6', b @ b'0'..=b'6']) if head.contains(&b'_') => {
            Some(((*a - b'0') % 6, (*b - b'0') % 6))
        }
        _ => None,
    };
    if tones.is_some() {
        fields.next();
    }
    let tones = tones.unwrap_or_default();
    if skip && tones != (0, 0) {
        return None;
    }
    let single;
    let scalars = if head.len() <= 7 {
        single = [scalar(head)?];
        single.as_slice()
    } else {
        scratch.clear();
        for part in head.split(|&b| b == b'_') {
            scratch.push(scalar(part)?);
        }
        scratch.as_slice()
    };
    let (&first, rest) = scalars.split_first()?;
    if rest.is_empty()
        && matches!(first as u32, 0..=127 | 0x20e3 | 0x1f1e6..=0x1f1ff | 0x1f3fb..=0x1f3ff | 0xe0020..=0xe007f | 0x1f9b0..=0x1f9b3)
    {
        return None;
    }
    let flag = !rest.is_empty()
        && (scalars
            .iter()
            .all(|&c| matches!(c as u32, 0x1f1e6..=0x1f1ff))
            || rest.iter().all(|&c| matches!(c as u32, 0xe0020..=0xe007f)));
    let keycap = rest == ['\u{20e3}'];
    if flag {
        text.extend(scalars.iter());
    } else if keycap {
        text.extend([first, SELECTOR, '\u{20e3}']);
    } else {
        for (i, &c) in scalars.iter().enumerate() {
            if i != 0 {
                text.push(JOIN);
            }
            text.push(c);
            let tone = if i == 0 {
                tones.0
            } else if i == rest.len() {
                tones.1
            } else {
                0
            };
            if tone != 0 {
                text.push(char::from_u32(0x1f3fa + u32::from(tone))?);
            } else if !emoji_presentation(c as u32) {
                text.push(SELECTOR);
            }
        }
    }
    for field in fields {
        let suffix = match field {
            b"M" => '♂',
            b"W" => '♀',
            b"u27A1" => '➡',
            _ => return None,
        };
        if !flag && !keycap {
            text.extend([JOIN, suffix, SELECTOR]);
        }
    }
    Some(())
}

#[rustfmt::skip]
fn emoji_presentation(value: u32) -> bool {
    matches!(value,
        0x231a..=0x231b | 0x23e9..=0x23ec | 0x23f0 | 0x23f3 |
        0x25fd..=0x25fe | 0x2614..=0x2615 | 0x2648..=0x2653 | 0x267f |
        0x2693 | 0x26a1 | 0x26aa..=0x26ab | 0x26bd..=0x26be |
        0x26c4..=0x26c5 | 0x26ce | 0x26d4 | 0x26ea |
        0x26f2..=0x26f3 | 0x26f5 | 0x26fa | 0x26fd |
        0x2705 | 0x270a..=0x270b | 0x2728 | 0x274c |
        0x274e | 0x2753..=0x2755 | 0x2757 | 0x2795..=0x2797 |
        0x27b0 | 0x27bf | 0x2b1b..=0x2b1c | 0x2b50 |
        0x2b55 | 0x1f004 | 0x1f0cf | 0x1f18e |
        0x1f191..=0x1f19a | 0x1f1e6..=0x1f1ff | 0x1f201 | 0x1f21a |
        0x1f22f | 0x1f232..=0x1f236 | 0x1f238..=0x1f23a | 0x1f250..=0x1f251 |
        0x1f300..=0x1f320 | 0x1f32d..=0x1f335 | 0x1f337..=0x1f37c | 0x1f37e..=0x1f393 |
        0x1f3a0..=0x1f3ca | 0x1f3cf..=0x1f3d3 | 0x1f3e0..=0x1f3f0 | 0x1f3f4 |
        0x1f3f8..=0x1f43e | 0x1f440 | 0x1f442..=0x1f4fc | 0x1f4ff..=0x1f53d |
        0x1f54b..=0x1f54e | 0x1f550..=0x1f567 | 0x1f57a | 0x1f595..=0x1f596 |
        0x1f5a4 | 0x1f5fb..=0x1f64f | 0x1f680..=0x1f6c5 | 0x1f6cc |
        0x1f6d0..=0x1f6d2 | 0x1f6d5..=0x1f6d8 | 0x1f6dc..=0x1f6df | 0x1f6eb..=0x1f6ec |
        0x1f6f4..=0x1f6fc | 0x1f7e0..=0x1f7eb | 0x1f7f0 | 0x1f90c..=0x1f93a |
        0x1f93c..=0x1f945 | 0x1f947..=0x1f9ff | 0x1fa70..=0x1fa7c | 0x1fa80..=0x1fa8a |
        0x1fa8e..=0x1fac6 | 0x1fac8 | 0x1facd..=0x1fadc | 0x1fadf..=0x1faea | 0x1faef..=0x1faf8)
}
