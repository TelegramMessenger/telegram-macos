use std::borrow::Cow;
use telegram_characters::{canonical, cluster_end, joins_the_last, joins_the_next};

const LONGEST: i64 = 255;
const LONGEST_NUMBER: i64 = "_9223372036854775807".len() as i64;
const WHOLE_IN_FOUNDATION: [char; 2] = ['\u{105C9}', '\u{105E4}'];
const DEVICES: [&str; 6] = ["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"];
const PORTS: [&str; 12] = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "¹", "²", "³"];

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum LengthUnit {
    Bytes,
    DecomposedUtf16,
    Windows,
}

impl LengthUnit {
    fn units(self, text: &str) -> i64 {
        let units = if self == Self::Bytes { text.len() } else { text.encode_utf16().count() };
        units as i64
    }

    fn decompose(self, text: &str) -> Cow<'_, str> {
        if self != Self::DecomposedUtf16 {
            return text.into();
        }
        if !text.contains(WHOLE_IN_FOUNDATION) {
            return canonical(text);
        }
        let mut result = String::with_capacity(text.len());
        for piece in text.split_inclusive(WHOLE_IN_FOUNDATION) {
            let rest = piece.trim_end_matches(WHOLE_IN_FOUNDATION);
            result.push_str(&canonical(rest));
            result.push_str(&piece[rest.len()..]);
        }
        result.into()
    }

    fn length(self, text: &str) -> i64 {
        self.units(&self.decompose(text))
    }

    fn valid(self, name: String) -> String {
        match (self, name.as_str()) {
            (Self::Windows, _) => windows_name(&name),
            (_, "." | "..") => "_".into(),
            _ => name,
        }
    }
}

pub(crate) fn clusters(text: &str) -> impl Iterator<Item = &str> {
    let mut start = 0;
    std::iter::from_fn(move || {
        let end = cluster_end(text, start);
        let cluster = text.get(start..end).filter(|cluster| !cluster.is_empty())?;
        start = end;
        Some(cluster)
    })
}

pub(crate) fn is_bidi_control(character: char) -> bool {
    matches!(character, '\u{61C}' | '\u{200E}' | '\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2066}'..='\u{2069}')
}

fn windows_name(name: &str) -> String {
    let is_refused = |character: char| {
        matches!(character, '\0'..='\x1F' | '\x7F' | '<' | '>' | ':' | '"' | '/' | '\\' | '|' | '?' | '*')
            || is_bidi_control(character)
    };
    let mut result = String::with_capacity(name.len() + 1);
    if name.contains(is_refused) {
        for cluster in clusters(name) {
            result.push_str(if cluster.contains(is_refused) { "_" } else { cluster });
        }
    } else {
        // No cluster has a refused character, so each one is kept as it is.
        result.push_str(name);
    }
    while let Some(rest) = result.strip_suffix([' ', '.'])
        && !rest.ends_with(joins_the_next)
    {
        result.truncate(rest.len());
    }
    if result.is_empty() || is_device(&result) {
        result.insert(0, '_');
    }
    result
}

pub fn is_device(name: &str) -> bool {
    let stem = name.split('.').next().unwrap_or_default().trim_end_matches(' ');
    if stem.chars().nth(7).is_some() {
        return false;
    }
    let stem = stem.to_uppercase();
    let port = stem.strip_prefix("COM").or(stem.strip_prefix("LPT"));
    DEVICES.contains(&stem.as_str()) || port.is_some_and(|port| PORTS.contains(&port))
}

fn is_space(character: char) -> bool {
    matches!(
        character,
        '\t' | ' ' | '\u{A0}' | '\u{1680}' | '\u{2000}'..='\u{200B}' | '\u{202F}' | '\u{205F}' | '\u{3000}'
    )
}

fn clean(name: &str) -> String {
    let safe: String = name
        .chars()
        .map(|character| match character {
            '/' | '\\' | ':' | '*' | '?' | '"' | '<' | '>' | '|' | '\0' | '\n' | '\r' | '\t' => '_',
            character if is_bidi_control(character) => '_',
            _ => character,
        })
        .collect();
    let safe = safe.trim_matches(is_space);
    if safe.is_empty() { "chat" } else { safe }.into()
}

pub(crate) fn last_dot(name: &str) -> Option<usize> {
    name.rmatch_indices('.')
        .map(|(index, _)| index)
        .find(|&index| !name[..index].ends_with(joins_the_next) && !name[index + 1..].starts_with(joins_the_last))
}

#[derive(Clone, Debug)]
pub struct ExportName {
    prefix: String,
    name: String,
    stem: usize,
    is_folder: bool,
}

impl ExportName {
    pub fn file(name: &str, prefix: &str, default_extension: &str) -> Self {
        let mut name = clean(name);
        if last_dot(&name).is_none() && !default_extension.is_empty() {
            name.push('.');
            name.push_str(&clean(default_extension));
        }
        let stem = last_dot(&name).filter(|&dot| dot > 0 && dot + 1 < name.len()).unwrap_or(name.len());
        Self { prefix: prefix.into(), name, stem, is_folder: false }
    }

    pub fn folder(name: &str, prefix: &str) -> Self {
        let name = clean(name);
        Self { prefix: prefix.into(), stem: name.len(), name, is_folder: true }
    }

    pub fn neutral(&self) -> Self {
        if self.is_folder {
            return Self::folder("chat", &self.prefix);
        }
        let extension = &self.name[self.stem..];
        let is_plain =
            extension.len() <= 33 && extension.bytes().skip(1).all(|byte| byte.is_ascii_alphanumeric() || byte == b'-');
        Self::file(&["file", if is_plain { extension } else { "" }].concat(), &self.prefix, "")
    }

    pub fn fits_everywhere(&self) -> bool {
        let limit = LONGEST - LONGEST_NUMBER;
        let bytes = self.prefix.len() + self.name.len();
        bytes as i64 <= limit && LengthUnit::DecomposedUtf16.length(&[&*self.prefix, &self.name].concat()) <= limit
    }

    pub fn component(&self, unit: LengthUnit, suffix: &str) -> String {
        self.names(unit).component(suffix)
    }

    pub fn names(&self, unit: LengthUnit) -> Names<'_> {
        let (stem, extension) = self.name.split_at(self.stem);
        let measured = unit.decompose(stem);
        Names {
            unit,
            prefix: &self.prefix,
            stem,
            extension,
            available: LONGEST - unit.length(&self.prefix),
            stem_length: unit.units(&measured),
            extension_length: unit.length(extension),
            measured,
            shortened: None,
            number: 0,
        }
    }
}

pub struct Names<'a> {
    unit: LengthUnit,
    prefix: &'a str,
    stem: &'a str,
    extension: &'a str,
    available: i64,
    measured: Cow<'a, str>,
    stem_length: i64,
    extension_length: i64,
    shortened: Option<(i64, &'a str)>,
    number: u64,
}

impl<'a> Names<'a> {
    pub fn component(&mut self, suffix: &str) -> String {
        let available = self.available - self.unit.length(suffix);
        let keeps_extension = self.extension_length < available;
        let limit = if keeps_extension { available - self.extension_length } else { available };
        let extension = if keeps_extension { self.extension } else { "" };
        let stem = match self.shortened {
            _ if self.stem_length <= limit => self.stem,
            Some((known, stem)) if known == limit => stem,
            _ => {
                let stem = self.shorten(limit);
                self.shortened = Some((limit, stem));
                stem
            }
        };
        self.unit.valid([self.prefix, stem, suffix, extension].concat())
    }

    fn shorten(&self, limit: i64) -> &'a str {
        let mut remaining = limit;
        let fitting = clusters(&self.measured).take_while(|cluster| {
            remaining -= self.unit.units(cluster);
            remaining >= 0
        });
        let length = clusters(self.stem).take(fitting.count()).map(str::len).sum();
        match self.stem[..length].trim_matches(is_space) {
            "" if limit >= 4 => "chat",
            "" => "_",
            stem => stem,
        }
    }
}

impl Iterator for Names<'_> {
    type Item = String;

    fn next(&mut self) -> Option<String> {
        self.number = self.number.checked_add(1)?;
        Some(if self.number == 1 { self.component("") } else { self.component(&format!("_{}", self.number)) })
    }
}
