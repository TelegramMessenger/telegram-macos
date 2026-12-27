#![forbid(unsafe_code)]

mod known;
mod lookup;
mod scanner;
mod words;

pub use lookup::{Example, File, Found, Index, KeyUses, OwnedExample, OwnedFile, OwnedFound, OwnedIndex, OwnedKeyUses};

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
