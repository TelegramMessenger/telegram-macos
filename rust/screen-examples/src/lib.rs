#![forbid(unsafe_code)]

mod known;
mod lookup;
mod scanner;
mod words;

pub use lookup::{
    Example, File, Found, Index, KeyUses, OwnedExample, OwnedFile, OwnedFound, OwnedIndex, OwnedKeyUses,
};
pub use scanner::prelude_components;

use known::Known;
use std::borrow::Cow;
use std::collections::{HashMap, HashSet};
use std::ops::Range;

pub const MAX_SOURCES: usize = 8_192;
pub const MAX_SOURCE_BYTES: usize = 32 << 20;
const MAX_RECORDS: usize = 1_000_000;
const MAX_KEYS: usize = 262_144;

pub struct Vocabulary<'a> {
    components: HashSet<&'a str>,
    libraries: HashSet<&'a str>,
}

impl<'a> Vocabulary<'a> {
    pub fn new(
        components: impl IntoIterator<Item = &'a str>,
        libraries: impl IntoIterator<Item = &'a str>,
    ) -> Self {
        Self {
            components: components.into_iter().collect(),
            libraries: libraries.into_iter().collect(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Line {
    pub number: u32,
    pub bytes: Range<u32>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Use {
    pub key: u32,
    pub first: Line,
    pub count: u32,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Screen {
    pub uses: Range<usize>,
    pub fallback: Range<usize>,
    pub swift_only: bool,
}

#[derive(Debug, PartialEq, Eq)]
pub struct Scan {
    pub keys: Vec<String>,
    pub screens: Vec<Screen>,
    pub uses: Vec<Use>,
    pub fallback: Vec<Line>,
}

struct Collector<'a> {
    known: Known<'a>,
    names: HashMap<String, u32>,
    previous: Vec<(usize, u32)>,
    result: Scan,
}

impl<'a> Collector<'a> {
    fn new(screens: usize, bytes: usize) -> Self {
        Self {
            known: Known::new(bytes),
            names: HashMap::new(),
            previous: Vec::new(),
            result: Scan {
                keys: Vec::new(),
                screens: Vec::with_capacity(screens),
                uses: Vec::new(),
                fallback: Vec::new(),
            },
        }
    }

    fn id(&mut self, name: &str) -> Option<u32> {
        if let Some(&id) = self.names.get(name) {
            return Some(id);
        }
        if self.names.len() == MAX_KEYS {
            return None;
        }
        let id = self.names.len() as u32;
        self.names.insert(name.to_owned(), id);
        self.previous.push((usize::MAX, 0));
        Some(id)
    }

    fn record(
        &mut self,
        source: &'a str,
        line: &Line,
        start: usize,
        name: impl FnOnce() -> Option<Cow<'a, str>>,
    ) -> Option<()> {
        let id = match self.known.get(source) {
            Some(id) => id,
            None => {
                let id = match name() {
                    Some(name) => Some(self.id(&name)?),
                    None => None,
                };
                self.known.set(source, id);
                id
            }
        };
        let Some(id) = id else { return Some(()) };
        let prior = &mut self.previous[id as usize];
        if (start..self.result.uses.len()).contains(&prior.0) {
            if prior.1 != line.number {
                self.result.uses[prior.0].count += 1;
                prior.1 = line.number;
            }
        } else {
            if self.result.uses.len() == MAX_RECORDS {
                return None;
            }
            *prior = (self.result.uses.len(), line.number);
            self.result.uses.push(Use {
                key: id,
                first: line.clone(),
                count: 1,
            });
        }
        Some(())
    }

    fn line(
        &mut self,
        text: &'a str,
        line: &Line,
        start: usize,
        vocabulary: &Vocabulary<'_>,
    ) -> Option<()> {
        for item in scanner::Matches::new(text) {
            use scanner::Matched::{Component, Handler, Modifier, Path};
            match item {
                Component(name) => self.record(name, line, start, || {
                    vocabulary.components.contains(name).then_some(name.into())
                })?,
                Handler(name) => self.record(name, line, start, || Some(name.into()))?,
                Modifier(name, literal) => {
                    self.record(name, line, start, || Some(name.into()))?;
                    if let Some(literal) = literal {
                        self.record(literal.source, line, start, || {
                            Some([name, ":", literal.content].concat().into())
                        })?;
                    }
                }
                Path(name, library) => self.record(name, line, start, || {
                    vocabulary
                        .libraries
                        .contains(library)
                        .then_some(name.into())
                })?,
            }
        }
        Some(())
    }

    fn screen(&mut self, source: &'a str, vocabulary: &Vocabulary<'_>) -> Option<()> {
        let start = self.result.uses.len();
        let fallback = self.result.fallback.len();
        let is_plain = is_printable(source, b'\n');
        let swift_only = !is_plain && source.contains("\r\n");
        if !swift_only {
            let bytes = source.as_bytes();
            let (mut number, mut next) = (0, 0);
            while next <= bytes.len() {
                let begin = next;
                let end = words::line_end(bytes, begin);
                (number, next) = (number + 1, end + 1);
                let left = words::spaces_end(&bytes[..end], begin);
                if left == end {
                    continue;
                }
                let is_letter = |byte: &u8| !matches!(byte, b' ' | b'\t');
                let right = bytes[left..end].iter().rposition(is_letter).unwrap_or(0);
                let trimmed = &source[left..=left + right];
                let comment = trimmed
                    .strip_prefix("//")
                    .is_some_and(|rest| rest.bytes().next().is_none_or(|byte| byte.is_ascii()));
                if comment {
                    continue;
                }
                if !is_plain && !is_printable(trimmed, b'\t') {
                    if self.result.fallback.len() == MAX_RECORDS {
                        return None;
                    }
                    self.result.fallback.push(Line {
                        number,
                        bytes: begin as u32..end as u32,
                    });
                    continue;
                }
                let line = Line {
                    number,
                    bytes: left as u32..(left + trimmed.len()) as u32,
                };
                self.line(trimmed, &line, start, vocabulary)?;
            }
        }
        self.result.screens.push(Screen {
            uses: start..self.result.uses.len(),
            fallback: fallback..self.result.fallback.len(),
            swift_only,
        });
        Some(())
    }
}

fn is_printable(text: &str, also: u8) -> bool {
    text.bytes().fold(true, |is_printable, byte| {
        is_printable & (matches!(byte, b' '..=b'~' | b'\t') | (byte == also))
    })
}

pub fn scan(sources: &[&str], vocabulary: &Vocabulary<'_>) -> Option<Scan> {
    if sources.len() > MAX_SOURCES {
        return None;
    }
    let bytes = sources
        .iter()
        .try_fold(0usize, |total, source| total.checked_add(source.len()))?;
    if bytes > MAX_SOURCE_BYTES {
        return None;
    }
    let mut collector = Collector::new(sources.len(), bytes);
    for source in sources {
        collector.screen(source, vocabulary)?;
    }
    collector.result.keys = vec![String::new(); collector.names.len()];
    for (name, index) in collector.names {
        collector.result.keys[index as usize] = name;
    }
    Some(collector.result)
}

fn is_whitespace_or_newline(c: char) -> bool {
    matches!(
        c,
        '\t' | '\n'
            | '\u{000b}'
            | '\u{000c}'
            | '\r'
            | ' '
            | '\u{0085}'
            | '\u{00a0}'
            | '\u{1680}'
            | '\u{2000}'..='\u{200a}'
            | '\u{2028}'
            | '\u{2029}'
            | '\u{202f}'
            | '\u{205f}'
            | '\u{3000}'
    )
}

fn split_swift_lines(source: &str) -> impl Iterator<Item = (usize, &str)> {
    let bytes = source.as_bytes();
    let mut start = 0usize;
    let mut done = false;
    std::iter::from_fn(move || {
        if done {
            return None;
        }
        let mut i = start;
        while i < bytes.len() {
            if bytes[i] == b'\n' && (i == 0 || bytes[i - 1] != b'\r') {
                let piece = &source[start..i];
                let at = start;
                start = i + 1;
                return Some((at, piece));
            }
            i += 1;
        }
        done = true;
        let at = start;
        Some((at, &source[start..]))
    })
}

impl Collector<'_> {
    fn record_unbounded(&mut self, name: &str, line: &Line, start: usize) {
        let id = match self.names.get(name) {
            Some(&id) => id,
            None => {
                let id = self.names.len() as u32;
                self.names.insert(name.to_owned(), id);
                self.previous.push((usize::MAX, 0));
                id
            }
        };
        let prior = &mut self.previous[id as usize];
        if (start..self.result.uses.len()).contains(&prior.0) {
            if prior.1 != line.number {
                self.result.uses[prior.0].count += 1;
                prior.1 = line.number;
            }
        } else {
            *prior = (self.result.uses.len(), line.number);
            self.result.uses.push(Use {
                key: id,
                first: line.clone(),
                count: 1,
            });
        }
    }

    fn screen_all(&mut self, source: &str, vocabulary: &Vocabulary<'_>) {
        let start = self.result.uses.len();
        let mut key = String::new();
        for (index, (offset, raw)) in split_swift_lines(source).enumerate() {
            let number = (index + 1) as u32;
            let trimmed_start = raw.trim_start_matches(is_whitespace_or_newline);
            let left = raw.len() - trimmed_start.len();
            let trimmed = trimmed_start.trim_end_matches(is_whitespace_or_newline);
            let comment = trimmed.starts_with("//")
                && (trimmed.len() == 2 || telegram_characters::cluster_end(trimmed, 1) == 2);
            if trimmed.is_empty() || comment {
                continue;
            }
            let begin = offset + left;
            let line = Line {
                number,
                bytes: begin as u32..(begin + trimmed.len()) as u32,
            };
            let matches = if trimmed.is_ascii() {
                scanner::Matches::new(trimmed)
            } else {
                scanner::Matches::new_utf8(trimmed)
            };
            for item in matches {
                use scanner::Matched::{Component, Handler, Modifier, Path};
                match item {
                    Component(name) if vocabulary.components.contains(name) => {
                        self.record_unbounded(name, &line, start);
                    }
                    Handler(name) => self.record_unbounded(name, &line, start),
                    Modifier(name, literal) => {
                        self.record_unbounded(name, &line, start);
                        if let Some(literal) = literal {
                            key.clear();
                            key.reserve(name.len() + 1 + literal.content.len());
                            key.push_str(name);
                            key.push(':');
                            key.push_str(literal.content);
                            self.record_unbounded(&key, &line, start);
                        }
                    }
                    Path(name, library) if vocabulary.libraries.contains(library) => {
                        self.record_unbounded(name, &line, start);
                    }
                    _ => {}
                }
            }
        }
        self.result.screens.push(Screen {
            uses: start..self.result.uses.len(),
            fallback: 0..0,
            swift_only: false,
        });
    }
}

pub fn scan_all(sources: &[&str], vocabulary: &Vocabulary<'_>) -> Scan {
    let mut collector = Collector::new(sources.len(), 0);
    for source in sources {
        collector.screen_all(source, vocabulary);
    }
    collector.result.keys = vec![String::new(); collector.names.len()];
    for (name, index) in collector.names {
        collector.result.keys[index as usize] = name;
    }
    collector.result
}
