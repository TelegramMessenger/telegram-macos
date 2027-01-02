use crate::properties::{DECIMAL, LETTER, WORD, flags};
use crate::{LATIN, addresses};
use std::ops::Range;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Hash)]
pub enum Script {
    Latin,
    Cyrillic,
    Arabic,
    Devanagari,
    Han,
    Kana,
    Bopomofo,
    Single(&'static str),
}

impl Script {
    pub(crate) fn of(c: char) -> Option<Self> {
        Some(match c as u32 {
            0x41..=0x5A | 0x61..=0x7A | 0xC0..=0x2AF | 0x1E00..=0x1EFF => Self::Latin,
            0x370..=0x3FF | 0x1F00..=0x1FFF => Self::Single("el"),
            0x400..=0x52F | 0xA640..=0xA69F => Self::Cyrillic,
            0x530..=0x58F => Self::Single("hy"),
            0x590..=0x5FF => Self::Single("he"),
            0x600..=0x6FF | 0x750..=0x77F | 0x8A0..=0x8FF => Self::Arabic,
            0x900..=0x97F => Self::Devanagari,
            0x980..=0x9FF => Self::Single("bn"),
            0xA00..=0xA7F => Self::Single("pa"),
            0xA80..=0xAFF => Self::Single("gu"),
            0xB00..=0xB7F => Self::Single("or"),
            0xB80..=0xBFF => Self::Single("ta"),
            0xC00..=0xC7F => Self::Single("te"),
            0xC80..=0xCFF => Self::Single("kn"),
            0xD00..=0xD7F => Self::Single("ml"),
            0xD80..=0xDFF => Self::Single("si"),
            0xE00..=0xE7F => Self::Single("th"),
            0xE80..=0xEFF => Self::Single("lo"),
            0xF00..=0xFFF => Self::Single("bo"),
            0x1000..=0x109F => Self::Single("my"),
            0x10A0..=0x10FF | 0x1C90..=0x1CBF => Self::Single("ka"),
            0x1100..=0x11FF | 0x3130..=0x318F | 0xAC00..=0xD7AF => Self::Single("ko"),
            0x1200..=0x139F => Self::Single("am"),
            0x13A0..=0x13FF | 0xAB70..=0xABBF => Self::Single("chr"),
            0x1780..=0x17FF => Self::Single("km"),
            0x3005 | 0x3400..=0x4DBF | 0x4E00..=0x9FFF | 0xF900..=0xFAFF | 0x20000..=0x3FFFF => Self::Han,
            0x3040..=0x30FF => Self::Kana,
            0x3100..=0x312F => Self::Bopomofo,
            _ => return None,
        })
    }

    pub(crate) fn weight(self) -> usize {
        match self {
            Self::Han => 3,
            Self::Kana | Self::Bopomofo => 2,
            _ => 1,
        }
    }
}

pub(crate) fn word_part(c: char) -> bool {
    flags(c) & WORD != 0
}

pub(crate) fn classify(c: char) -> (Option<Script>, bool) {
    match c as u32 {
        0x41..=0x5A | 0x61..=0x7A => (Some(Script::Latin), false),
        0x30..=0x39 => (None, true),
        0x00..=0x7F => (None, false),
        0x400..=0x45F => (Some(Script::Cyrillic), false),
        0x620..=0x64A => (Some(Script::Arabic), false),
        0x900..=0x963 => (Some(Script::Devanagari), false),
        0x4E00..=0x9FFF => (Some(Script::Han), false),
        0xAC00..=0xD7A3 => (Some(Script::Single("ko")), false),
        _ => {
            let bits = flags(c);
            (Script::of(c).filter(|_| bits & LETTER != 0), bits & DECIMAL != 0)
        }
    }
}

pub enum Sample<'a> {
    Simple(&'a str),
    NormalizedLowercase(&'a str),
}

#[derive(Debug, PartialEq, Eq)]
pub struct Word {
    pub script: Script,
    pub range: Range<usize>,
    pub length: usize,
}

#[derive(Default, Debug)]
pub struct Words {
    pub text: String,
    pub words: Vec<Word>,
}

impl Words {
    pub fn groups(&self) -> Vec<(Script, usize, Vec<&str>)> {
        let mut groups = Vec::<(Script, usize, Vec<&str>)>::new();
        let mut latin = 0;
        let mut other = 0;
        for word in &self.words {
            if word.script == Script::Latin {
                latin += word.length;
            } else {
                other += word.length;
            }
        }
        for word in &self.words {
            let s = &self.text[word.range.clone()];
            if word.script == Script::Latin && other > latin / 2 && !LATIN.lists(s) {
                continue;
            }
            if let Some((_, weight, list)) = groups.iter_mut().find(|g| g.0 == word.script) {
                *weight += word.length * word.script.weight();
                list.push(s);
            } else {
                groups.push((word.script, word.length * word.script.weight(), vec![s]));
            }
        }
        if let Some(han) = groups.iter().position(|g| g.0 == Script::Han)
            && let Some(kana) = groups.iter().position(|g| g.0 == Script::Kana)
        {
            let (keep, take) = if groups[kana].1 / 2 * 8 >= groups[han].1 / 3 { (kana, han) } else { (han, kana) };
            let (_, weight, words) = groups.remove(take);
            let target = &mut groups[keep - usize::from(take < keep)];
            target.1 += weight;
            target.2.extend(words);
        }
        groups
    }
}

pub(crate) fn lower(c: char) -> char {
    let v = c as u32;
    let n = match v {
        0x41..=0x5a | 0xc0..=0xd6 | 0xd8..=0xde | 0x410..=0x42f => v + 32,
        0x400..=0x40f => v + 80,
        0x100..=0x12f | 0x134..=0x137 | 0x14a..=0x177 | 0x1a0 | 0x490..=0x4bf | 0x4d0..=0x52f | 0x1ea0..=0x1ef9 => {
            v | 1
        }
        0x139..=0x13e | 0x141..=0x148 | 0x179..=0x17e | 0x1af => v + (v & 1),
        _ => return c,
    };
    char::from_u32(n).unwrap()
}

fn collect_ascii_words(bytes: &[u8], lowercase: bool) -> Words {
    let mut out = Words { text: String::with_capacity(bytes.len()), words: Vec::with_capacity(bytes.len() / 5) };
    let mut i = 0;
    let len = bytes.len();
    let mut prev_digit = false;
    while i < len {
        let b = bytes[i];
        if b.is_ascii_alphabetic() {
            let start = out.text.len();
            let mut has_digit = prev_digit;
            let mut length = 0usize;
            let mut last = 0u8;
            let mut repeats = 0u8;
            while i < len {
                let raw = bytes[i];
                if raw.is_ascii_alphabetic() {
                    let c = if lowercase { raw.to_ascii_lowercase() } else { raw };
                    repeats = if last == c { repeats.saturating_add(1) } else { 1 };
                    if repeats < 3 {
                        out.text.push(c as char);
                        length += 1;
                        last = c;
                    } else if repeats == 3 {
                        out.text.pop();
                        length -= 1;
                    }
                    i += 1;
                } else if raw.is_ascii_digit() {
                    has_digit = true;
                    i += 1;
                } else {
                    break;
                }
            }
            if has_digit {
                out.text.truncate(start);
            } else {
                out.words.push(Word { script: Script::Latin, range: start..out.text.len(), length });
            }
            prev_digit = false;
        } else {
            prev_digit = b.is_ascii_digit();
            i += 1;
        }
    }
    out
}

fn collect_words(chars: impl Iterator<Item = char>, capacity: usize) -> Words {
    let mut out = Words { text: String::with_capacity(capacity), words: Vec::with_capacity(capacity / 5) };
    let (mut current, mut length, mut start, mut digits) = (None, 0, 0, false);
    let mut last = None;
    let mut repeats = 0;
    for c in chars.chain(['\0']) {
        let v = c as u32;
        if v >= 0xad
            && matches!(v, 0xad | 0x300..=0x36f | 0x640 | 0x64b..=0x65f | 0x670 | 0x200b | 0x200d | 0xfe00..=0xfe0f)
        {
            continue;
        }
        let (script, digit) = classify(c);
        if digit && current == Some(Script::Latin) {
            digits = true;
            continue;
        }
        if script.is_none() || current.is_some() && current != script {
            if let Some(system) = current {
                if system == Script::Latin && digits {
                    out.text.truncate(start);
                } else {
                    out.words.push(Word { script: system, range: start..out.text.len(), length });
                }
            }
            start = out.text.len();
            length = 0;
            last = None;
            digits = digit;
            current = None;
        }
        if let Some(system) = script {
            current = Some(system);
            repeats = if last == Some(c) { repeats + 1 } else { 1 };
            if repeats < 3 {
                out.text.push(c);
                length += 1;
                last = Some(c);
            } else if repeats == 3 {
                out.text.pop();
                length -= 1;
            }
        }
    }
    out
}

pub fn prepare(sample: Sample<'_>) -> Words {
    let raw = match sample {
        Sample::Simple(text) | Sample::NormalizedLowercase(text) => text,
    };
    if !addresses::may_contain_address(raw) {
        return match sample {
            Sample::Simple(text) if text.is_ascii() => collect_ascii_words(text.as_bytes(), true),
            Sample::Simple(text) => collect_words(text.chars().map(lower), text.len()),
            Sample::NormalizedLowercase(text) if text.is_ascii() => collect_ascii_words(text.as_bytes(), false),
            Sample::NormalizedLowercase(text) => collect_words(text.chars(), text.len()),
        };
    }
    if raw.is_ascii() {
        let mut bytes = raw.as_bytes().to_vec();
        if matches!(sample, Sample::Simple(_)) {
            bytes.make_ascii_lowercase();
        }
        addresses::remove_bytes(&mut bytes);
        return collect_ascii_words(&bytes, false);
    }
    let mut chars = Vec::with_capacity(raw.len());
    match sample {
        Sample::Simple(text) => chars.extend(text.chars().map(lower)),
        Sample::NormalizedLowercase(text) => chars.extend(text.chars()),
    };
    addresses::remove(&mut chars);
    collect_words(chars.into_iter(), raw.len())
}
