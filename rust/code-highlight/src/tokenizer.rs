use std::ops::Range;

use crate::bytes::ByteSet;
use crate::filter::Filter;
use crate::grammars::{Grammars, Role, Rule};
use crate::level::Sheet;
use crate::matcher::{Exhausted, Match, Matcher};
use crate::pieces::{Children, Piece, Pieces};
use crate::program::{Outline, Program, Tables};
use crate::spans::MOST_VISITED;
use crate::tokens::{Node, Tokens};

const DEEPEST: usize = 32;
const BUDGET: i64 = 20_000_000;
const MOST_NODES: usize = 1 << 18;

pub(crate) struct Refused;

impl From<Exhausted> for Refused {
    fn from(_: Exhausted) -> Self {
        Self
    }
}

#[derive(Clone, Copy)]
struct Rematch {
    name: u32,
    number: u32,
    reach: usize,
}

#[derive(Clone, Copy, Default)]
pub(crate) struct Search {
    pub(crate) text: u64,
    pub(crate) start: usize,
    pub(crate) end: usize,
    pub(crate) found: Option<Match>,
    pub(crate) gap: (usize, usize),
}

impl Search {
    pub(crate) fn is_same(&self, text: u64, start: usize, end: usize) -> bool {
        let next = self.found.map_or(usize::MAX, |found| found.start);
        self.text == text && self.end == end && self.start < next && start < next
    }
}

pub(crate) struct Entry {
    pattern: usize,
    pub(crate) outline: Outline,
    pub(crate) program: Option<Program>,
    pub(crate) greedy: bool,
    pub(crate) inside: Option<usize>,
    pub(crate) kind: Option<crate::kind::TokenKind>,
    pub(crate) searches: [Search; 2],
}

#[derive(Clone, Copy)]
struct Part {
    piece: usize,
    start: usize,
}

#[derive(Clone, Copy)]
struct Cursor {
    list: u32,
    piece: usize,
    position: usize,
}

#[derive(Clone, Copy)]
struct Area<'a> {
    text: &'a [u8],
    start: usize,
    end: usize,
    present: ByteSet,
    list: u32,
}

pub(crate) struct Engine {
    pub(crate) grammars: Grammars,
    pub(crate) tables: Tables,
    places: Vec<Option<u32>>,
    pub(crate) entries: Vec<Entry>,
    pub(crate) filters: Vec<Option<Filter>>,
    pub(crate) texts: u64,
    pub(crate) matcher: Matcher,
    tokens: Tokens,
    pub(crate) sheet: Sheet,
    pub(crate) pieces: Pieces,
    pub(crate) has_embedded: bool,
    pub(crate) has_empty: bool,
    pub(crate) count: usize,
    pub(crate) depth: usize,
}

impl Engine {
    pub(crate) fn new(grammars: Grammars) -> Self {
        Self {
            places: vec![None; grammars.pattern_count()],
            filters: (0..grammars.count()).map(|_| None).collect(),
            grammars,
            tables: Tables::new(),
            entries: Vec::new(),
            texts: 0,
            matcher: Matcher::default(),
            tokens: Tokens::default(),
            sheet: Sheet::default(),
            pieces: Pieces::default(),
            has_embedded: false,
            has_empty: false,
            count: 0,
            depth: 0,
        }
    }

    pub(crate) fn tokenize(&mut self, text: &[u8], language: &str) -> Result<Children, Refused> {
        let Some((grammar, fixed)) = self.resolve(language.as_bytes()) else { return Ok(Children::Plain) };
        self.matcher.is_exact = false;
        self.attempt(text, grammar, fixed).or_else(|_| {
            self.matcher.is_exact = true;
            self.attempt(text, grammar, fixed)
        })
    }

    fn attempt(&mut self, text: &[u8], grammar: usize, fixed: Option<usize>) -> Result<Children, Refused> {
        self.pieces.clear();
        (self.has_embedded, self.has_empty, self.count, self.depth, self.matcher.budget) = (false, false, 0, 0, BUDGET);
        let children = self.tokenize_text(text, grammar)?;
        if let Children::List(list) = children
            && self.has_embedded
        {
            self.highlight_embedded(list, 0, text, fixed, &mut None)?;
        }
        let most = if self.has_empty { MOST_VISITED } else { MOST_NODES };
        if !self.matcher.is_exact && self.count >= most { Err(Refused) } else { Ok(children) }
    }

    fn resolve(&self, language: &[u8]) -> Option<(usize, Option<usize>)> {
        if let Some(grammar) = self.grammars.language(language) {
            return Some((grammar, None));
        }
        let mut host = None;
        for split in (0..language.len()).filter(|&split| language[split] == b'-') {
            let Some(prefix) = self.grammars.language(&language[..split]) else { continue };
            if let Some(suffix) = self.grammars.language(&language[split + 1..]) {
                return Some((prefix, Some(suffix)));
            }
            host = host.or(Some(prefix));
        }
        host.map(|host| (host, None))
    }

    pub(crate) fn descend(&mut self) -> Result<(), Refused> {
        if self.depth >= DEEPEST {
            return Err(Refused);
        }
        self.depth += 1;
        Ok(())
    }

    fn tokenize_text(&mut self, text: &[u8], grammar: usize) -> Result<Children, Refused> {
        self.matcher.forget_text();
        self.texts += 1;
        self.sheet.reset(text.len());
        if !self.matcher.is_exact {
            return self.level(text, 0..text.len(), grammar);
        }
        self.tokens.clear();
        let list = self.tokenize_range(text, 0..text.len(), grammar)?;
        self.count += self.tokens.count();
        Ok(self.settle(list))
    }

    fn settle(&mut self, list: u32) -> Children {
        let (mut node, mark) = (self.tokens.first(list), self.sheet.made.len());
        while node != list {
            let Node { next, length, role, kind, .. } = *self.tokens.node(node);
            let children = self.tokens.node(node).children().map_or(Children::Text, |children| self.settle(children));
            self.sheet.made.push(Piece { length, children, role, kind });
            node = next;
        }
        self.close(mark)
    }

    fn close(&mut self, mark: usize) -> Children {
        let made = self.sheet.made.drain(mark..);
        if let [Piece { children: Children::Text, .. }] = made.as_slice() { Children::Plain } else { self.pieces.add(made) }
    }

    fn tokenize_range(&mut self, text: &[u8], range: Range<usize>, grammar: usize) -> Result<u32, Refused> {
        self.descend()?;
        let list = self.tokens.make_text_list(range.len());
        let present = self.tokens.bytes(self.tokens.first(list), text, range.start);
        self.matcher.budget -= range.len() as i64 >> 4;
        let area = Area { text, start: range.start, end: range.end, present, list };
        self.apply(area, grammar, list, range.start, &mut None)?;
        self.depth -= 1;
        Ok(list)
    }

    pub(crate) fn entry(&mut self, pattern: u32) -> Result<usize, Refused> {
        if let Some(entry) = self.places[pattern as usize] {
            return Ok(entry as usize);
        }
        let pattern_text = self.grammars.pattern(pattern as usize);
        self.entries.push(Entry {
            pattern: pattern as usize,
            outline: Outline::new(&pattern_text).ok_or(Refused)?,
            program: None,
            greedy: pattern_text.greedy,
            inside: pattern_text.inside,
            kind: pattern_text.kind,
            searches: Default::default(),
        });
        self.places[pattern as usize] = Some(self.entries.len() as u32 - 1);
        Ok(self.entries.len() - 1)
    }

    pub(crate) fn program(&mut self, entry: usize) -> &Program {
        let Entry { program, outline, pattern, .. } = &mut self.entries[entry];
        program.get_or_insert_with(|| outline.program(&self.grammars.pattern(*pattern), &mut self.tables))
    }

    fn search(&mut self, entry: usize, text: &[u8], range: Range<usize>) -> Result<Option<Match>, Refused> {
        let Entry { program, searches, .. } = &mut self.entries[entry];
        let Some(program) = program else { return Err(Refused) };
        let search = &mut searches[usize::from(range.end == text.len())];
        let (start, end) = (range.start, range.end);
        let is_same = search.is_same(self.texts, start, end);
        let last = if is_same { search.start.max(start) } else { end };
        let mut found = self.matcher.find(program, &self.tables.rows, text, range, last)?;
        if is_same {
            found = found.or(search.found);
        }
        if !is_same || start < search.start {
            *search = Search { text: self.texts, start, end, found, gap: (0, 0) };
        }
        Ok(found)
    }

    fn find(&mut self, entry: usize, text: &[u8], range: Range<usize>) -> Result<Option<Range<usize>>, Refused> {
        let limit = range.end;
        self.search(entry, text, range)?.map(|found| found.range(limit).ok_or(Refused)).transpose()
    }

    fn apply(&mut self, area: Area, grammar: usize, start: u32, offset: usize, rematch: &mut Option<Rematch>) -> Result<(), Refused> {
        self.descend()?;
        for rule in self.grammars.rules(grammar).ok_or(Refused)? {
            let rule = self.grammars.rule(rule);
            if rematch.is_some_and(|rematch| (rematch.number, rematch.name) == (rule.number, rule.name)) {
                break;
            }
            if self.matcher.budget <= 0 || self.count + self.tokens.count() >= MOST_NODES {
                return Err(Refused);
            }
            let entry = self.entry(rule.pattern)?;
            if !self.entries[entry].outline.can_match(area.present) {
                continue;
            }
            self.program(entry);
            let (earlier, greedy) = (self.tokens.count() as u32, self.entries[entry].greedy);
            let (mut node, mut position) = (self.tokens.first(start), offset);
            while node != area.list {
                self.matcher.budget -= 1;
                if rematch.is_some_and(|rematch| position >= rematch.reach) {
                    break;
                }
                if self.tokens.size(area.list) > (area.end - area.start) as i32 {
                    self.depth -= 1;
                    return Ok(());
                }
                let is_passed = self.tokens.node(node).children().is_some()
                    || !greedy && node < earlier && !self.entries[entry].outline.can_match(self.tokens.bytes(node, area.text, position));
                if !is_passed && !self.replace(area, grammar, rule, entry, &mut node, &mut position, rematch)? {
                    break;
                }
                position += self.tokens.node(node).length as usize;
                node = self.tokens.node(node).next;
            }
        }
        self.depth -= 1;
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn replace(
        &mut self,
        area: Area,
        grammar: usize,
        rule: Rule,
        entry: usize,
        node: &mut u32,
        position: &mut usize,
        rematch: &mut Option<Rematch>,
    ) -> Result<bool, Refused> {
        let Area { text, list, .. } = area;
        let mut count = 1;
        let mut end = self.tokens.range(*node, *position).end;
        let found;
        if self.entries[entry].greedy {
            match self.find(entry, text, *position..area.end)? {
                Some(range) if range.start < area.end => found = range,
                _ => return Ok(false),
            }
            while found.start >= end {
                self.matcher.budget -= 1;
                (*position, *node) = (end, self.tokens.node(*node).next);
                end += self.tokens.node(*node).length as usize;
            }
            if self.tokens.node(*node).children().is_some() {
                return Ok(true);
            }
            let mut last = self.tokens.node(*node).next;
            while last != list && (end < found.end || self.tokens.node(last).children().is_none()) {
                (count, end) = (count + 1, end + self.tokens.node(last).length as usize);
                last = self.tokens.node(last).next;
            }
        } else {
            match self.find(entry, text, *position..end)? {
                Some(range) => found = range,
                None => return Ok(true),
            }
        }
        self.matcher.budget -= 4 * count as i64;
        if let Some(rematch) = rematch {
            rematch.reach = rematch.reach.max(end);
        }
        let mut previous = self.tokens.node(*node).previous;
        if found.start > *position {
            previous = self.tokens.insert(Node::text(found.start - *position), previous, list);
            *position = found.start;
        }
        self.tokens.remove(count, previous, list);
        let Entry { inside, kind, .. } = self.entries[entry];
        let children = match inside {
            Some(inside) => self.tokenize_range(text, found.clone(), inside)?,
            None => self.tokens.make_text_list(found.len()),
        };
        self.has_embedded |= rule.role() == Role::Embedded;
        let token = Node::token(found.len(), rule.role(), kind.or(rule.kind), children);
        *node = self.tokens.insert(token, previous, list);
        if end > found.end {
            self.tokens.insert(Node::text(end - found.end), *node, list);
        }
        if count > 1 {
            let mut nested = Some(Rematch { name: rule.name, number: rule.number, reach: end });
            self.apply(area, grammar, previous, *position, &mut nested)?;
            if let (Some(rematch), Some(nested)) = (rematch, nested) {
                rematch.reach = rematch.reach.max(nested.reach);
            }
        }
        Ok(true)
    }

    fn highlight_embedded(
        &mut self,
        list: u32,
        start: usize,
        text: &[u8],
        fixed: Option<usize>,
        named: &mut Option<usize>,
    ) -> Result<(), Refused> {
        let mut position = start;
        let (mut content, mut parts, mut language) = (Vec::new(), Vec::new(), None);
        for piece in self.pieces.range(list) {
            let Piece { length, children, role, .. } = self.pieces.all[piece];
            let range = position..position + length as usize;
            position = range.end;
            match (children, role) {
                (Children::Text, _) => {}
                (_, Role::Embedded) => {
                    let grammar = fixed.or(*named);
                    if grammar != language {
                        self.highlight(&mut parts, &mut content, language)?;
                        language = grammar;
                    }
                    if language.is_some() {
                        parts.push(Part { piece, start: content.len() });
                        content.extend_from_slice(&text[range]);
                    }
                }
                (children, role) => {
                    if role == Role::EmbeddedName && fixed.is_none() {
                        *named = self.grammars.language(&text[range.clone()].to_ascii_lowercase());
                    }
                    if let Children::List(children) = children {
                        self.highlight_embedded(children, range.start, text, fixed, named)?;
                    }
                }
            }
        }
        self.highlight(&mut parts, &mut content, language)
    }

    fn highlight(&mut self, parts: &mut Vec<Part>, content: &mut Vec<u8>, language: Option<usize>) -> Result<(), Refused> {
        let Some(language) = language.filter(|_| !parts.is_empty()) else { return Ok(()) };
        let whole = self.tokenize_text(content, language)?;
        let mut cursors = Vec::new();
        for part in parts.drain(..) {
            if self.count >= MOST_NODES {
                return Err(Refused);
            }
            let range = part.start..part.start + self.pieces.all[part.piece].length as usize;
            self.pieces.all[part.piece].children = self.slice(whole, 0, range, &mut cursors, 0);
        }
        content.clear();
        Ok(())
    }

    fn slice(&mut self, children: Children, start: usize, range: Range<usize>, cursors: &mut Vec<Cursor>, level: usize) -> Children {
        self.count += 1;
        let Children::List(list) = children else {
            if range.is_empty() {
                return self.close(self.sheet.made.len());
            }
            self.count += 1;
            return Children::Plain;
        };
        let Range { start: first, end } = self.pieces.range(list);
        let fresh = Cursor { list, piece: first, position: start };
        if cursors.len() == level {
            cursors.push(fresh);
        } else if cursors[level].list != list {
            cursors[level] = fresh;
        }
        let (mut cursor, mark) = (cursors[level], self.sheet.made.len());
        while cursor.piece < end && cursor.position < range.end {
            let mut piece = self.pieces.all[cursor.piece];
            let whole = cursor.position..cursor.position + piece.length as usize;
            let shared = whole.start.max(range.start)..whole.end.min(range.end);
            if !shared.is_empty() {
                piece.length = shared.len() as u32;
                self.count += 1;
                if !matches!(piece.children, Children::Text) {
                    piece.children = self.slice(piece.children, cursor.position, shared, cursors, level + 1);
                }
                self.sheet.made.push(piece);
            }
            if whole.end > range.end {
                break;
            }
            (cursor.position, cursor.piece) = (whole.end, cursor.piece + 1);
        }
        cursors[level] = cursor;
        self.close(mark)
    }
}

#[cfg(test)]
mod tests {
    use super::Engine;
    use crate::grammars::Grammars;
    use crate::support::{self, cases::recorded};

    fn take<'a>(cases: &mut &'a [u8]) -> &'a [u8] {
        let (count, rest) = cases.split_first_chunk().unwrap();
        let (data, rest) = rest.split_at(u32::from_le_bytes(*count) as usize);
        *cases = rest;
        data
    }

    #[test]
    fn chains_of_names_count_no_less_in_the_fast_way() {
        let mut engine = Grammars::new(support::grammars()).map(Engine::new).unwrap();
        let text = "<?php namespace App\\Http; $request = Symfony\\Request::create($uri) | Flags::ALL; \\strlen($text);\n".repeat(20);
        let (grammar, fixed) = engine.resolve(b"php").unwrap();
        let left = [false, true].map(|is_exact| {
            engine.matcher.is_exact = is_exact;
            engine.attempt(text.as_bytes(), grammar, fixed).map(|_| engine.matcher.budget).ok().unwrap()
        });
        assert!(left[0] <= left[1], "{left:?}");
    }

    #[test]
    fn fast_way_never_counts_less_work() {
        let grammars = support::grammars();
        support::in_parts(&recorded(&crate::SUPPORTED, &grammars), |group| {
            let mut engine = Grammars::new(grammars.clone()).map(Engine::new);
            let mut cases = &group.cases[..];
            while let Some((operation @ 1..=2, rest)) = cases.split_first() {
                cases = rest;
                if *operation == 1 {
                    engine = Grammars::new(take(&mut cases).to_vec()).map(Engine::new);
                    continue;
                }
                let (language, text) = (take(&mut cases), take(&mut cases));
                let Some(engine) = &mut engine else { continue };
                let Some((grammar, fixed)) = engine.resolve(language) else { continue };
                let left = [false, true].map(|is_exact| {
                    engine.matcher.is_exact = is_exact;
                    engine.attempt(text, grammar, fixed).map(|_| engine.matcher.budget)
                });
                if let [Ok(fast), exact] = left {
                    assert!(exact.is_ok_and(|exact| fast <= exact), "{} {}", group.name, String::from_utf8_lossy(text));
                }
            }
        });
    }
}
