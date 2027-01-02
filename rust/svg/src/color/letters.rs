use super::tree::Span;
use super::words::Name;
use crate::number::{Reach, larger, number, pixels, starts_number};
use crate::scan::{byte, find_in_any_case, is_digit, is_space, prefix, starts_in_any_case, words};

const LONGEST: usize = 256;
const LONGEST_BASELINE: usize = 20;
const ROOT_FONT_SIZE: f32 = 16.0;
const BOLD: f64 = 600.0;

const SIZES: [(&[u8], f32); 8] = [
    (b"medium", 16.0),
    (b"small", 13.0),
    (b"large", 18.0),
    (b"x-small", 10.0),
    (b"x-large", 24.0),
    (b"xx-small", 9.0),
    (b"xx-large", 32.0),
    (b"xxx-large", 48.0),
];

const FAMILIES: [(Family, &[&[u8]]); 3] = [
    (Family::Mono, &[b"mono", b"courier", b"consol", b"menlo", b"monaco", b" code"]),
    (Family::Sans, &[b"sans", b"arial", b"helvetica", b"verdana"]),
    (Family::Serif, &[b"serif", b"times", b"georgia", b"roman", b"garamond", b"cambria", b"palatino"]),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Family {
    Sans,
    Serif,
    Mono,
}

impl Family {
    fn parse(value: &[u8]) -> Self {
        let names = prefix(value, LONGEST).split(|&byte| byte == b',');
        let known = |name| {
            FAMILIES.iter().find(|(_, words)| words.iter().any(|word| find_in_any_case(name, 0, word).is_some()))
        };
        names.filter_map(known).next().map_or(Self::Sans, |&(family, _)| family)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Baseline {
    Alphabetic,
    Middle,
    Central,
    Hanging,
    Top,
    Bottom,
    Mathematical,
}

impl Baseline {
    fn parse(value: &[u8]) -> Option<Self> {
        match prefix(value, LONGEST_BASELINE).to_ascii_lowercase().as_slice() {
            b"auto" | b"alphabetic" | b"baseline" => Some(Self::Alphabetic),
            b"middle" => Some(Self::Middle),
            b"central" => Some(Self::Central),
            b"hanging" => Some(Self::Hanging),
            b"text-before-edge" | b"before-edge" => Some(Self::Top),
            b"text-after-edge" | b"after-edge" | b"ideographic" => Some(Self::Bottom),
            b"mathematical" => Some(Self::Mathematical),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct LetterLook {
    pub family: Family,
    pub is_bold: bool,
    pub is_italic: bool,
    pub anchor: f32,
    pub align: f32,
    pub line_height: Option<(f32, bool)>,
    pub spacing: f32,
    pub word_spacing: f32,
    pub baseline: Baseline,
    pub alignment: Option<Baseline>,
    pub shift: Option<Span>,
    pub keeps_spaces: bool,
    pub is_right_to_left: bool,
    pub is_vertical: bool,
    pub lines: u8,
}

impl LetterLook {
    pub const PLAIN: Self = Self {
        family: Family::Serif,
        is_bold: false,
        is_italic: false,
        anchor: 0.0,
        align: 0.0,
        line_height: None,
        spacing: 0.0,
        word_spacing: 0.0,
        baseline: Baseline::Alphabetic,
        alignment: None,
        shift: None,
        keeps_spaces: false,
        is_right_to_left: false,
        is_vertical: false,
        lines: 0,
    };

    pub fn read(&mut self, name: Name, value: &[u8], place: Span, font_size: f32) {
        let is = |word: &[u8]| value.eq_ignore_ascii_case(word);
        let length = || {
            if starts_number(byte(value, 0)) { pixels(value, font_size, Reach::of(font_size)) } else { 0.0 }
        };
        match name {
            Name::FontFamily => self.family = Family::parse(value),
            Name::FontWeight => self.is_bold = is_bold(value),
            Name::FontStyle => self.is_italic = value.starts_with(b"italic") || value.starts_with(b"oblique"),
            Name::Font => {
                if let Some((start, end)) = size_in_a_font(value) {
                    self.is_bold = words(&value[..start]).any(is_bold);
                    self.is_italic = words(&value[..start])
                        .any(|word| word.eq_ignore_ascii_case(b"italic") || word.eq_ignore_ascii_case(b"oblique"));
                    self.family = Family::parse(&value[end..]);
                }
            }
            Name::TextAnchor => {
                self.anchor = if is(b"middle") {
                    0.5
                } else if is(b"end") {
                    1.0
                } else {
                    0.0
                }
            }
            Name::TextAlign => {
                if is(b"center") {
                    self.align = 0.5;
                } else if is(b"right") || is(b"end") {
                    self.align = 1.0;
                } else if is(b"left") || is(b"start") {
                    self.align = 0.0;
                }
            }
            Name::LineHeight => {
                if is(b"normal") {
                    self.line_height = None;
                } else if starts_number(byte(value, 0)) {
                    let is_factor = value.last().is_some_and(|&byte| is_digit(byte) || byte == b'.');
                    let height = if is_factor { number(value) as f32 } else { length() };
                    if height.is_finite() && height >= 0.0 {
                        self.line_height = Some((height, is_factor));
                    }
                }
            }
            Name::LetterSpacing => self.spacing = length(),
            Name::WordSpacing => self.word_spacing = length(),
            Name::DominantBaseline => self.baseline = Baseline::parse(value).unwrap_or(Baseline::Alphabetic),
            Name::AlignmentBaseline => {
                self.alignment = if is(b"baseline") || is(b"auto") { None } else { Baseline::parse(value) }
            }
            Name::BaselineShift => self.shift = Some(place),
            Name::XmlSpace => self.keeps_spaces = is(b"preserve"),
            Name::WhiteSpace => {
                self.keeps_spaces = value.starts_with(b"pre") && !is(b"pre-line") || is(b"break-spaces")
            }
            Name::Direction => self.is_right_to_left = is(b"rtl"),
            Name::WritingMode => {
                self.is_vertical = starts_in_any_case(value, 0, b"vertical") || starts_in_any_case(value, 0, b"tb")
            }
            _ => {}
        }
    }
}

fn is_bold(word: &[u8]) -> bool {
    word.eq_ignore_ascii_case(b"bold") || word.eq_ignore_ascii_case(b"bolder") || number(word) >= BOLD
}

fn known_size(word: &[u8]) -> Option<f32> {
    SIZES.iter().find(|(name, _)| word.eq_ignore_ascii_case(name)).map(|&(_, size)| size)
}

fn size_in_a_font(value: &[u8]) -> Option<(usize, usize)> {
    let mut place = 0;
    for word in prefix(value, LONGEST).split(|&byte| is_space(byte)) {
        let start = place + word.iter().take_while(|&&byte| byte == b'/').count();
        let part = value[start..place + word.len()].split(|&byte| byte == b'/').next().unwrap_or_default();
        let is_length = starts_number(byte(part, 0)) && part.last().is_some_and(|&last| !is_digit(last));
        if is_length || known_size(part).is_some() {
            return Some((start, start + part.len()));
        }
        place += word.len() + 1;
    }
    None
}

pub fn font_size(name: Name, value: &[u8], outer: f32) -> Option<f32> {
    match name {
        Name::Font => {
            size_in_a_font(value).and_then(|(start, end)| font_size(Name::FontSize, &value[start..end], outer))
        }
        Name::FontSize if starts_number(byte(value, 0)) => {
            let is_of_the_root = value.last_chunk::<3>().is_some_and(|unit| unit.eq_ignore_ascii_case(b"rem"));
            let size = if is_of_the_root {
                number(value) as f32 * ROOT_FONT_SIZE
            } else {
                pixels(value, outer, Reach::of(outer))
            };
            size.is_finite().then(|| larger(0.0, size))
        }
        Name::FontSize if value.eq_ignore_ascii_case(b"smaller") => Some(outer / 1.2),
        Name::FontSize if value.eq_ignore_ascii_case(b"larger") => Some(outer * 1.2),
        Name::FontSize => known_size(value),
        _ => None,
    }
}

pub fn lines(value: &[u8]) -> Option<u8> {
    let kinds: [&[u8]; 3] = [b"underline", b"overline", b"line-through"];
    let none: [&[u8]; 3] = [b"none", b"initial", b"unset"];
    let mut lines = None;
    for word in value.split(u8::is_ascii_whitespace) {
        if let Some(kind) = kinds.iter().position(|kind| word.eq_ignore_ascii_case(kind)) {
            lines = Some(lines.unwrap_or(0) | 1 << kind);
        } else if none.iter().any(|none| word.eq_ignore_ascii_case(none)) {
            lines = Some(0);
        }
    }
    lines
}
