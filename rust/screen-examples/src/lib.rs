#![forbid(unsafe_code)]

mod known;
mod lookup;
mod scanner;
mod words;

pub use lookup::{
    Example, File, Found, Index, KeyUses, OwnedExample, OwnedFile, OwnedFound, OwnedIndex, OwnedKeyUses,
};
pub use scanner::prelude_components;

use known::{Known, hash_bytes};
use std::ops::Range;

pub const MAX_SOURCES: usize = 8_192;
pub const MAX_SOURCE_BYTES: usize = 32 << 20;
const MAX_RECORDS: usize = 1_000_000;
const MAX_KEYS: usize = 262_144;

struct FastStrSet<'a> {
    slots: Vec<Option<(&'a str, u64)>>,
    len: usize,
    mask: usize,
}

impl<'a> FastStrSet<'a> {
    fn from_iter(iter: impl IntoIterator<Item = &'a str>) -> Self {
        let iter = iter.into_iter();
        let (lower, _) = iter.size_hint();
        let mut set = Self {
            slots: Vec::new(),
            len: 0,
            mask: 0,
        };
        if lower > 0 {
            let cap = (lower * 2).max(16).next_power_of_two();
            set.slots.resize(cap, None);
            set.mask = cap - 1;
        }
        for item in iter {
            set.insert(item);
        }
        set
    }

    fn grow(&mut self) {
        let new_cap = if self.slots.is_empty() {
            16
        } else {
            self.slots.len() * 2
        };
        let mut next = vec![None; new_cap];
        let mask = new_cap - 1;
        for entry in self.slots.drain(..) {
            if let Some((key, hash)) = entry {
                let mut index = hash as usize & mask;
                while next[index].is_some() {
                    index = (index + 1) & mask;
                }
                next[index] = Some((key, hash));
            }
        }
        self.slots = next;
        self.mask = mask;
    }

    fn insert(&mut self, item: &'a str) {
        if self.slots.is_empty() || (self.len + 1) * 2 > self.slots.len() {
            self.grow();
        }
        let hash = hash_bytes(item.as_bytes());
        let mut index = hash as usize & self.mask;
        while let Some((existing, existing_hash)) = self.slots[index] {
            if existing_hash == hash && existing == item {
                return;
            }
            index = (index + 1) & self.mask;
        }
        self.slots[index] = Some((item, hash));
        self.len += 1;
    }

    #[inline]
    fn contains_hashed(&self, item: &str, hash: u64) -> bool {
        if self.slots.is_empty() {
            return false;
        }
        let mut index = hash as usize & self.mask;
        while let Some((existing, existing_hash)) = self.slots[index] {
            if existing_hash == hash && existing == item {
                return true;
            }
            index = (index + 1) & self.mask;
        }
        false
    }

    #[inline]
    fn contains(&self, item: &str) -> bool {
        if self.slots.is_empty() {
            return false;
        }
        self.contains_hashed(item, hash_bytes(item.as_bytes()))
    }
}

struct NameTable {
    slots: Vec<(u32, u32)>,
    mask: usize,
}

impl NameTable {
    fn new() -> Self {
        Self {
            slots: Vec::new(),
            mask: 0,
        }
    }

    fn grow(&mut self, new_cap: usize) {
        let mut next = vec![(0u32, 0u32); new_cap];
        let mask = new_cap - 1;
        for &(hash, id_plus_1) in &self.slots {
            if id_plus_1 != 0 {
                let mut index = hash as usize & mask;
                while next[index].1 != 0 {
                    index = (index + 1) & mask;
                }
                next[index] = (hash, id_plus_1);
            }
        }
        self.slots = next;
        self.mask = mask;
    }

    #[inline]
    fn get_or_insert(
        &mut self,
        keys: &mut Vec<String>,
        previous: &mut Vec<(usize, u32)>,
        name: &str,
        hash: u64,
        limit: Option<usize>,
    ) -> Option<u32> {
        if self.slots.is_empty() {
            self.grow(64);
        }
        let h = hash as u32;
        let mut index = h as usize & self.mask;
        loop {
            let (slot_hash, id_plus_1) = self.slots[index];
            if id_plus_1 == 0 {
                break;
            }
            let id = id_plus_1 - 1;
            if slot_hash == h && keys[id as usize] == name {
                return Some(id);
            }
            index = (index + 1) & self.mask;
        }
        if limit.is_some_and(|max| keys.len() == max) {
            return None;
        }
        let id = keys.len() as u32;
        keys.push(name.to_owned());
        previous.push((usize::MAX, 0));
        if (keys.len() * 2) >= self.slots.len() {
            self.grow(self.slots.len() * 2);
            index = h as usize & self.mask;
            while self.slots[index].1 != 0 {
                index = (index + 1) & self.mask;
            }
        }
        self.slots[index] = (h, id + 1);
        Some(id)
    }
}

pub struct Vocabulary<'a> {
    components: FastStrSet<'a>,
    libraries: FastStrSet<'a>,
}

impl<'a> Vocabulary<'a> {
    pub fn new(
        components: impl IntoIterator<Item = &'a str>,
        libraries: impl IntoIterator<Item = &'a str>,
    ) -> Self {
        Self {
            components: FastStrSet::from_iter(components),
            libraries: FastStrSet::from_iter(libraries),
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
    names: NameTable,
    previous: Vec<(usize, u32)>,
    scratch: String,
    result: Scan,
}

impl<'a> Collector<'a> {
    fn new(screens: usize, bytes: usize) -> Self {
        Self {
            known: Known::new(bytes),
            names: NameTable::new(),
            previous: Vec::new(),
            scratch: String::new(),
            result: Scan {
                keys: Vec::new(),
                screens: Vec::with_capacity(screens),
                uses: Vec::new(),
                fallback: Vec::new(),
            },
        }
    }

    #[inline(always)]
    fn push_use(&mut self, id: u32, line: &Line, start: usize, limit: Option<usize>) -> Option<()> {
        let prior = &mut self.previous[id as usize];
        let len = self.result.uses.len();
        if prior.0 >= start && prior.0 < len {
            if prior.1 != line.number {
                self.result.uses[prior.0].count += 1;
                prior.1 = line.number;
            }
        } else {
            if limit.is_some_and(|max| len == max) {
                return None;
            }
            *prior = (len, line.number);
            self.result.uses.push(Use {
                key: id,
                first: line.clone(),
                count: 1,
            });
        }
        Some(())
    }

    #[inline(always)]
    fn record_direct(
        &mut self,
        source: &'a str,
        line: &Line,
        start: usize,
        key_limit: Option<usize>,
        rec_limit: Option<usize>,
    ) -> Option<()> {
        let slot = self.known.slot(source);
        let id = match self.known.get_at(slot, source) {
            Some(Some(id)) => id,
            Some(None) => return Some(()),
            None => {
                let hash = hash_bytes(source.as_bytes());
                let id = self.names.get_or_insert(
                    &mut self.result.keys,
                    &mut self.previous,
                    source,
                    hash,
                    key_limit,
                )?;
                self.known.set_at(slot, source, Some(id));
                id
            }
        };
        self.push_use(id, line, start, rec_limit)
    }

    #[inline(always)]
    fn record_checked(
        &mut self,
        source: &'a str,
        line: &Line,
        start: usize,
        key_limit: Option<usize>,
        rec_limit: Option<usize>,
        check: impl FnOnce(u64) -> bool,
    ) -> Option<()> {
        let slot = self.known.slot(source);
        let id = match self.known.get_at(slot, source) {
            Some(Some(id)) => id,
            Some(None) => return Some(()),
            None => {
                let hash = hash_bytes(source.as_bytes());
                if !check(hash) {
                    self.known.set_at(slot, source, None);
                    return Some(());
                }
                let id = self.names.get_or_insert(
                    &mut self.result.keys,
                    &mut self.previous,
                    source,
                    hash,
                    key_limit,
                )?;
                self.known.set_at(slot, source, Some(id));
                id
            }
        };
        self.push_use(id, line, start, rec_limit)
    }

    #[inline(always)]
    fn record_modifier_literal(
        &mut self,
        name: &str,
        literal: scanner::Literal<'a>,
        line: &Line,
        start: usize,
        key_limit: Option<usize>,
        rec_limit: Option<usize>,
    ) -> Option<()> {
        let slot = self.known.slot(literal.source);
        let id = match self.known.get_at(slot, literal.source) {
            Some(Some(id)) => id,
            Some(None) => return Some(()),
            None => {
                self.scratch.clear();
                self.scratch.reserve(name.len() + 1 + literal.content.len());
                self.scratch.push_str(name);
                self.scratch.push(':');
                self.scratch.push_str(literal.content);
                let key_hash = hash_bytes(self.scratch.as_bytes());
                let id = self.names.get_or_insert(
                    &mut self.result.keys,
                    &mut self.previous,
                    &self.scratch,
                    key_hash,
                    key_limit,
                )?;
                self.known.set_at(slot, literal.source, Some(id));
                id
            }
        };
        self.push_use(id, line, start, rec_limit)
    }

    fn line(
        &mut self,
        text: &'a str,
        line: &Line,
        start: usize,
        vocabulary: &Vocabulary<'_>,
    ) -> Option<()> {
        let limit = Some(MAX_KEYS);
        let rec_limit = Some(MAX_RECORDS);
        for item in scanner::Matches::new(text) {
            use scanner::Matched::{Component, Handler, Modifier, Path};
            match item {
                Component(name) => {
                    self.record_checked(name, line, start, limit, rec_limit, |hash| {
                        vocabulary.components.contains_hashed(name, hash)
                    })?;
                }
                Handler(name) => self.record_direct(name, line, start, limit, rec_limit)?,
                Modifier(name, literal) => {
                    self.record_direct(name, line, start, limit, rec_limit)?;
                    if let Some(literal) = literal {
                        self.record_modifier_literal(name, literal, line, start, limit, rec_limit)?;
                    }
                }
                Path(name, library) => {
                    self.record_checked(name, line, start, limit, rec_limit, |_| {
                        vocabulary.libraries.contains(library)
                    })?;
                }
            }
        }
        Some(())
    }

    fn screen(&mut self, source: &'a str, vocabulary: &Vocabulary<'_>) -> Option<()> {
        let start = self.result.uses.len();
        let fallback = self.result.fallback.len();
        let bytes = source.as_bytes();
        let is_plain = words::is_printable(bytes, b'\n');
        let swift_only = !is_plain && words::has_crlf(bytes);
        if !swift_only {
            let (mut number, mut next) = (0, 0);
            while next <= bytes.len() {
                let begin = next;
                let end = words::line_end(bytes, begin);
                (number, next) = (number + 1, end + 1);
                let left = words::spaces_end(&bytes[..end], begin);
                if left == end {
                    continue;
                }
                let mut right_end = end;
                while right_end > left && matches!(bytes[right_end - 1], b' ' | b'\t') {
                    right_end -= 1;
                }
                let trimmed = &source[left..right_end];
                let comment = trimmed
                    .strip_prefix("//")
                    .is_some_and(|rest| rest.bytes().next().is_none_or(|byte| byte.is_ascii()));
                if comment {
                    continue;
                }
                if !is_plain && !words::is_printable(trimmed.as_bytes(), b'\t') {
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
                    bytes: left as u32..right_end as u32,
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

#[inline]
fn is_ascii_ws(byte: u8) -> bool {
    matches!(byte, b' ' | b'\t' | b'\n' | b'\r' | 0x0b | 0x0c)
}

#[inline]
fn trim_swift_line(raw: &str) -> (usize, &str) {
    let bytes = raw.as_bytes();
    let mut left = 0;
    while left < bytes.len() && is_ascii_ws(bytes[left]) {
        left += 1;
    }
    if left < bytes.len() && !bytes[left].is_ascii() {
        let trimmed_start = raw[left..].trim_start_matches(is_whitespace_or_newline);
        left = raw.len() - trimmed_start.len();
    }
    let mut right = bytes.len();
    while right > left && is_ascii_ws(bytes[right - 1]) {
        right -= 1;
    }
    let trimmed = if right > left && !bytes[right - 1].is_ascii() {
        raw[left..right].trim_end_matches(is_whitespace_or_newline)
    } else {
        &raw[left..right]
    };
    (left, trimmed)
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
            let nl = words::line_end(bytes, i);
            if nl >= bytes.len() {
                break;
            }
            if nl == 0 || bytes[nl - 1] != b'\r' {
                let piece = &source[start..nl];
                let at = start;
                start = nl + 1;
                return Some((at, piece));
            }
            i = nl + 1;
        }
        done = true;
        let at = start;
        Some((at, &source[start..]))
    })
}

impl<'a> Collector<'a> {
    fn screen_all(&mut self, source: &'a str, vocabulary: &Vocabulary<'_>) {
        let start = self.result.uses.len();
        let bytes = source.as_bytes();
        let is_plain = words::is_printable(bytes, b'\n');
        if is_plain {
            let (mut number, mut next) = (0u32, 0usize);
            while next <= bytes.len() {
                let begin = next;
                let end = words::line_end(bytes, begin);
                (number, next) = (number + 1, end + 1);
                let left = words::spaces_end(&bytes[..end], begin);
                if left == end {
                    continue;
                }
                let mut right_end = end;
                while right_end > left && matches!(bytes[right_end - 1], b' ' | b'\t') {
                    right_end -= 1;
                }
                let trimmed = &source[left..right_end];
                if trimmed.starts_with("//") {
                    continue;
                }
                let line = Line {
                    number,
                    bytes: left as u32..right_end as u32,
                };
                self.scan_matches(scanner::Matches::new(trimmed), &line, start, vocabulary);
            }
        } else {
            for (index, (offset, raw)) in split_swift_lines(source).enumerate() {
                let number = (index + 1) as u32;
                let (left, trimmed) = trim_swift_line(raw);
                let comment = trimmed.starts_with("//")
                    && (trimmed.len() == 2
                        || trimmed.as_bytes()[2].is_ascii()
                        || telegram_characters::cluster_end(trimmed, 1) == 2);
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
                self.scan_matches(matches, &line, start, vocabulary);
            }
        }
        self.result.screens.push(Screen {
            uses: start..self.result.uses.len(),
            fallback: 0..0,
            swift_only: false,
        });
    }

    #[inline]
    fn scan_matches(
        &mut self,
        matches: scanner::Matches<'a>,
        line: &Line,
        start: usize,
        vocabulary: &Vocabulary<'_>,
    ) {
        for item in matches {
            use scanner::Matched::{Component, Handler, Modifier, Path};
            match item {
                Component(name) => {
                    let _ = self.record_checked(name, line, start, None, None, |hash| {
                        vocabulary.components.contains_hashed(name, hash)
                    });
                }
                Handler(name) => {
                    let _ = self.record_direct(name, line, start, None, None);
                }
                Modifier(name, literal) => {
                    let _ = self.record_direct(name, line, start, None, None);
                    if let Some(literal) = literal {
                        let _ = self.record_modifier_literal(name, literal, line, start, None, None);
                    }
                }
                Path(name, library) => {
                    let _ = self.record_checked(name, line, start, None, None, |_| {
                        vocabulary.libraries.contains(library)
                    });
                }
            }
        }
    }
}

pub fn scan_all(sources: &[&str], vocabulary: &Vocabulary<'_>) -> Scan {
    let bytes = sources
        .iter()
        .fold(0usize, |total, source| total.saturating_add(source.len()));
    let mut collector = Collector::new(sources.len(), bytes);
    for source in sources {
        collector.screen_all(source, vocabulary);
    }
    collector.result
}
