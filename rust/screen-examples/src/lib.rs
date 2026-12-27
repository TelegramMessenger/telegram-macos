#![forbid(unsafe_code)]

mod lookup;
mod scanner;

pub use lookup::{Example, File, Found, Index, KeyUses};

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

struct Collector {
    names: HashMap<String, u32>,
    previous: Vec<(usize, u32)>,
    result: Scan,
}

impl Collector {
    fn new(screens: usize) -> Self {
        Self {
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

    fn record(&mut self, name: &str, line: &Line, start: usize) -> Option<()> {
        let id = match self.names.get(name) {
            Some(&id) => id,
            None => {
                if self.names.len() == MAX_KEYS {
                    return None;
                }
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

    fn screen(&mut self, source: &str, vocabulary: &Vocabulary<'_>) -> Option<()> {
        let start = self.result.uses.len();
        let fallback = self.result.fallback.len();
        let swift_only = source.contains("\r\n");
        if !swift_only {
            let mut key = String::new();
            let mut offset = 0;
            for (index, raw) in source.split('\n').enumerate() {
                let number = (index + 1) as u32;
                let trimmed = raw.trim_matches([' ', '\t']);
                let comment = trimmed
                    .strip_prefix("//")
                    .is_some_and(|rest| rest.bytes().next().is_none_or(|byte| byte.is_ascii()));
                if trimmed.is_empty() || comment {
                    offset += raw.len() + 1;
                    continue;
                }
                if !trimmed
                    .bytes()
                    .all(|byte| byte == b'\t' || (b' '..=b'~').contains(&byte))
                {
                    if self.result.fallback.len() == MAX_RECORDS {
                        return None;
                    }
                    self.result.fallback.push(Line {
                        number,
                        bytes: offset as u32..(offset + raw.len()) as u32,
                    });
                } else {
                    let left = raw.len() - raw.trim_start_matches([' ', '\t']).len();
                    let begin = offset + left;
                    let line = Line {
                        number,
                        bytes: begin as u32..(begin + trimmed.len()) as u32,
                    };
                    for item in scanner::Matches::new(trimmed) {
                        use scanner::Matched::{Component, Handler, Modifier, Path};
                        match item {
                            Component(name) if vocabulary.components.contains(name) => {
                                self.record(name, &line, start)?
                            }
                            Handler(name) => self.record(name, &line, start)?,
                            Modifier(name, literal) => {
                                self.record(name, &line, start)?;
                                if let Some(literal) = literal {
                                    key.clear();
                                    key.reserve(name.len() + 1 + literal.len());
                                    key.push_str(name);
                                    key.push(':');
                                    key.push_str(literal);
                                    self.record(&key, &line, start)?;
                                }
                            }
                            Path(name, library) if vocabulary.libraries.contains(library) => {
                                self.record(name, &line, start)?
                            }
                            _ => {}
                        }
                    }
                }
                offset += raw.len() + 1;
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
    let mut collector = Collector::new(sources.len());
    for source in sources {
        collector.screen(source, vocabulary)?;
    }
    collector.result.keys = vec![String::new(); collector.names.len()];
    for (name, index) in collector.names {
        collector.result.keys[index as usize] = name;
    }
    Some(collector.result)
}
