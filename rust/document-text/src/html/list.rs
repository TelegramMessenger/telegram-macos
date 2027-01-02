use std::collections::BTreeMap;

use super::{Element, HIDDEN, MOST_TAGS, Tags, VOID};
use crate::scan::find_byte;

pub(super) fn reversed_counts(bytes: &[u8], mut cursor: usize) -> BTreeMap<usize, i32> {
    let mut tags = Tags::new(bytes, false, |_| false);
    let mut counts = BTreeMap::new();
    let mut lists = Vec::new();
    let mut links = Vec::new();
    let mut remaining = MOST_TAGS;
    while tags.can_close && remaining > 0 {
        let Some(start) = find_byte(bytes, cursor, b'<') else { break };
        if let Some(end) = tags.markup_end(start) {
            cursor = end;
            continue;
        }
        links.clear();
        let Some(found) = tags.read(start, &mut links) else {
            cursor = start + 1;
            continue;
        };
        remaining -= 1;
        cursor = found.end;
        let tag = found.tag;
        if tag.has(HIDDEN) && !found.is_closing && !tag.has(VOID) {
            cursor = tags.hidden_end(&tag, cursor, &mut links);
            continue;
        }
        match tag.name.element {
            Element::Ol | Element::Ul if found.is_closing => {
                lists.pop();
            }
            Element::Ol | Element::Ul => {
                let reversed = tag.reversed && tag.ordinal.is_none();
                if reversed {
                    counts.insert(start, 0);
                }
                lists.push(reversed.then_some(start));
            }
            Element::Li if !found.is_closing && tag.makes_marker && !tag.is_hidden => {
                if let Some(Some(owner)) = lists.last() {
                    *counts.entry(*owner).or_default() += 1;
                }
            }
            _ => {}
        }
    }
    counts
}

#[derive(Clone, Copy)]
pub(super) enum Marker {
    Disc,
    Circle,
    Square,
    Checked,
    Unchecked,
    Decimal,
    DecimalLeadingZero,
    Numerals(u32),
    Alpha(bool),
    LowerGreek,
    Roman(bool),
    None,
}

impl Marker {
    pub fn from_type(value: &[u8]) -> Option<Self> {
        match value {
            b"1" => Some(Self::Decimal),
            b"a" => Some(Self::Alpha(false)),
            b"A" => Some(Self::Alpha(true)),
            b"i" => Some(Self::Roman(false)),
            b"I" => Some(Self::Roman(true)),
            _ => Self::from_css(value),
        }
    }

    pub fn from_css(value: &[u8]) -> Option<Self> {
        Some(match value {
            b"disc" => Self::Disc,
            b"circle" => Self::Circle,
            b"square" => Self::Square,
            b"decimal" => Self::Decimal,
            b"decimal-leading-zero" => Self::DecimalLeadingZero,
            b"arabic-indic" => Self::Numerals(0x660),
            b"persian" | b"urdu" => Self::Numerals(0x6F0),
            b"devanagari" => Self::Numerals(0x966),
            b"bengali" => Self::Numerals(0x9E6),
            b"gurmukhi" => Self::Numerals(0xA66),
            b"gujarati" => Self::Numerals(0xAE6),
            b"oriya" => Self::Numerals(0xB66),
            b"tamil" => Self::Numerals(0xBE6),
            b"telugu" => Self::Numerals(0xC66),
            b"kannada" => Self::Numerals(0xCE6),
            b"malayalam" => Self::Numerals(0xD66),
            b"thai" => Self::Numerals(0xE50),
            b"lao" => Self::Numerals(0xED0),
            b"tibetan" => Self::Numerals(0xF20),
            b"myanmar" => Self::Numerals(0x1040),
            b"khmer" | b"cambodian" => Self::Numerals(0x17E0),
            b"mongolian" => Self::Numerals(0x1810),
            b"lower-alpha" | b"lower-latin" => Self::Alpha(false),
            b"upper-alpha" | b"upper-latin" => Self::Alpha(true),
            b"lower-greek" => Self::LowerGreek,
            b"lower-roman" => Self::Roman(false),
            b"upper-roman" => Self::Roman(true),
            b"none" => Self::None,
            _ => return None,
        })
    }

    pub fn label(self, number: Option<i32>, indent: usize) -> Option<String> {
        let symbol = match self {
            Self::Disc => '•',
            Self::Circle => '◦',
            Self::Square => '▪',
            Self::Checked => '☑',
            Self::Unchecked => '☐',
            Self::Decimal
            | Self::DecimalLeadingZero
            | Self::Numerals(_)
            | Self::Alpha(_)
            | Self::LowerGreek
            | Self::Roman(_) => {
                let number = number?;
                let label = match self {
                    Self::DecimalLeadingZero => format!("{number:02}"),
                    Self::Numerals(zero) => number
                        .to_string()
                        .chars()
                        .map(|digit| digit.to_digit(10).and_then(|digit| char::from_u32(zero + digit)).unwrap_or(digit))
                        .collect(),
                    Self::Alpha(upper) if number > 0 => {
                        let base = if upper { b'A' } else { b'a' };
                        alpha(number, 26, |index| char::from(base + index as u8))
                    }
                    Self::LowerGreek if number > 0 => {
                        const GREEK: [char; 24] = [
                            'α', 'β', 'γ', 'δ', 'ε', 'ζ', 'η', 'θ', 'ι', 'κ', 'λ', 'μ',
                            'ν', 'ξ', 'ο', 'π', 'ρ', 'σ', 'τ', 'υ', 'φ', 'χ', 'ψ', 'ω',
                        ];
                        alpha(number, GREEK.len() as i32, |index| GREEK[index])
                    }
                    Self::Roman(upper) if (1..=3999).contains(&number) => roman(number, upper),
                    _ => number.to_string(),
                };
                return Some(format!("{:indent$}{label}.", ""));
            }
            Self::None => return None,
        };
        Some(format!("{:indent$}{symbol}", ""))
    }
}

fn alpha(mut number: i32, radix: i32, letter: impl Fn(usize) -> char) -> String {
    let mut letters = Vec::new();
    while number > 0 {
        number -= 1;
        letters.push(letter((number % radix) as usize));
        number /= radix;
    }
    letters.into_iter().rev().collect()
}

fn roman(mut number: i32, upper: bool) -> String {
    let mut letters = String::new();
    for (value, symbols) in [
        (1000, "m"),
        (900, "cm"),
        (500, "d"),
        (400, "cd"),
        (100, "c"),
        (90, "xc"),
        (50, "l"),
        (40, "xl"),
        (10, "x"),
        (9, "ix"),
        (5, "v"),
        (4, "iv"),
        (1, "i"),
    ] {
        while number >= value {
            letters.push_str(symbols);
            number -= value;
        }
    }
    if upper {
        letters.make_ascii_uppercase();
    }
    letters
}
