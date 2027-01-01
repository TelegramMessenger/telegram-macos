use std::cell::{Cell, OnceCell};
use std::ops::Range;

use crate::bytes::ByteSet;
use crate::endings::Ending;
use crate::filter::{Filter, Grid, Lane};
use crate::grammars::Role;
use crate::marks::Marks;
use crate::matcher::{Match, Matcher, SURE};
use crate::pieces::{Children, Piece};
use crate::program::Program;
use crate::tokenizer::{Engine, Refused, Search};

const LEAST_GUARDED: usize = 16384;
const FEW_WORDS: usize = 256;

fn words(text: &[u8]) -> usize {
    let is_word = |byte: u8| ((byte | 32).wrapping_sub(b'a') < 26) | (byte.wrapping_sub(b'0') < 10) | (byte == b'_');
    let starts = |chunk: &[u8]| chunk.windows(2).map(|pair| u8::from(!is_word(pair[0]) & is_word(pair[1]))).sum::<u8>();
    text.chunks(255).map(|chunk| 1 + usize::from(starts(chunk))).sum()
}

#[derive(Default)]
pub(crate) struct Sheet {
    starts: Marks,
    texts: Marks,
    places: Vec<u32>,
    pub(crate) made: Vec<Piece>,
    bits: Vec<u64>,
}

struct Level<'a> {
    text: &'a [u8],
    start: usize,
    end: usize,
    grammar: usize,
    rules: Range<usize>,
    grid: Grid,
    present: OnceCell<ByteSet>,
    words: OnceCell<usize>,
    empties: Cell<usize>,
    is_merged: Cell<bool>,
}

#[derive(Default)]
struct Load {
    lanes: i64,
    weight: i64,
    word_cost: i64,
    byte_cost: i64,
}

impl Load {
    fn add(&mut self, lane: &Lane) {
        self.lanes += 1;
        self.weight += lane.weight;
        self.word_cost += lane.word_cost;
        self.byte_cost += lane.byte_cost;
    }
}

impl Sheet {
    pub(crate) fn reset(&mut self, count: usize) {
        self.starts.reset(count);
        self.texts.reset(count);
        self.places.resize(count.max(self.places.len()), 0);
        self.made.clear();
        self.bits.clear();
    }

    fn open(&mut self, filter: &Filter, level: &Level) {
        self.bits.resize(filter.size(&level.grid), 0);
        self.starts.insert(level.start);
        self.texts.fill(level.start..level.end, true);
        filter.fill(&mut self.bits, &level.grid, level.text, level.start..level.end);
    }

    #[inline(always)]
    fn cut(&mut self, level: &Level, filter: &Filter, later: &[u64], piece: usize, found: Range<usize>, end: usize) {
        if piece < found.start {
            for position in [found.start - 1, found.start.saturating_sub(2).max(piece)] {
                filter.touch(&mut self.bits, &level.grid, &level.text[..found.start], position, piece, later);
            }
        }
        if found.end < end {
            self.starts.insert(found.end);
            filter.touch(&mut self.bits, &level.grid, &level.text[..end], found.end, found.end, later);
        }
    }

    #[inline(always)]
    fn next(&self, level: &Level, lane: Lane, range: Range<usize>, in_text: bool) -> usize {
        if range.is_empty() {
            return range.end;
        }
        let first = level.grid.place(lane.slot, level.grid.blocks.start);
        let blocks = level.grid.blocks.start..(range.end - 1) / 64 + 1;
        let row = &self.bits[first..first + blocks.len()];
        let texts = &self.texts.0[blocks];
        let mut index = range.start / 64 - level.grid.blocks.start;
        let mut hidden = u64::MAX << (range.start % 64);
        while index < row.len() {
            let word = row[index] & hidden & if in_text { texts[index] } else { u64::MAX };
            if word != 0 {
                return range.end.min((level.grid.blocks.start + index) * 64 + word.trailing_zeros() as usize);
            }
            (index, hidden) = (index + 1, u64::MAX);
        }
        range.end
    }
}

struct Hunt<'a> {
    filter: &'a Filter,
    program: &'a Program,
    rows: &'a [[bool; 256]],
    matcher: &'a mut Matcher,
    sheet: &'a Sheet,
    level: &'a Level<'a>,
    lane: Lane,
}

impl Hunt<'_> {
    fn in_texts(&mut self, piece: &mut usize, end: &mut usize, range: Range<usize>) -> Result<Option<Match>, Refused> {
        let Range { start: mut from, end: limit } = range;
        loop {
            let place = self.sheet.next(self.level, self.lane, from..limit, true);
            if place >= limit {
                return Ok(None);
            }
            if place >= *end {
                *piece = self.sheet.starts.last(place);
                *end = self.sheet.starts.next(place + 1, self.level.end);
                from = *piece;
                self.matcher.doubt();
                self.distrust();
            }
            match self.run(*piece..*end, from, place)? {
                Ok(found) => return Ok(Some(found)),
                Err(next) => from = next.min(*end),
            }
        }
    }

    fn distrust(&mut self) {
        self.lane.passes.iter().for_each(|&table| self.matcher.distrust(table));
    }

    #[inline(always)]
    fn run(&mut self, range: Range<usize>, from: usize, place: usize) -> Result<Result<Match, usize>, Refused> {
        let text = &self.level.text[..range.end];
        if place >= from + 16 {
            self.distrust();
        }
        let is_exact = place > range.start && place + 2 < range.end && !self.level.is_merged.get();
        if !is_exact && !self.filter.admits(self.lane, text, place, range.start) {
            return Ok(Err(place + 1));
        }
        if self.lane.is_byte {
            self.matcher.budget -= 3;
            return Ok(Ok(Match { start: place, end: place + 1, lead: None }));
        }
        self.matcher.budget -= 1;
        Ok(self.matcher.attempt(self.program, self.rows, text, range.start, place)?)
    }
}

impl Engine {
    fn prepare(&mut self, grammar: usize, bytes: &[u8]) -> Result<Range<usize>, Refused> {
        let rules = self.grammars.rules(grammar).ok_or(Refused)?;
        let mut filter = self.filters[grammar].take().unwrap_or_else(|| Filter::new(rules.len()));
        if filter.count < rules.len() && (bytes.is_empty() || !filter.seen.holds(bytes)) {
            filter.seen = filter.seen.union(ByteSet::of(bytes));
            self.add_lanes(&mut filter, rules.clone())?;
        }
        filter.volume = (filter.volume + bytes.len()).min(LEAST_GUARDED);
        if filter.volume >= LEAST_GUARDED {
            for index in std::mem::take(&mut filter.waiting) {
                let program = filter.lanes[index].and_then(|lane| self.entries[lane.entry].program.as_ref());
                if let Some(ending) = program.and_then(|program| Ending::new(program, &self.tables.sets)) {
                    filter.guard(index, &ending);
                }
            }
        }
        self.filters[grammar] = Some(filter);
        Ok(rules)
    }

    fn add_lanes(&mut self, filter: &mut Filter, rules: Range<usize>) -> Result<(), Refused> {
        for (index, rule) in rules.enumerate() {
            if filter.lanes[index].is_some() {
                continue;
            }
            let entry = self.entry(self.grammars.rule(rule).pattern)?;
            if !self.entries[entry].outline.can_match(filter.seen) {
                continue;
            }
            let greedy = self.entries[entry].greedy;
            let program = self.program(entry);
            if program.at_end {
                return Err(Refused);
            }
            filter.add(index, program, entry, greedy);
        }
        filter.order();
        Ok(())
    }

    pub(crate) fn level(&mut self, text: &[u8], range: Range<usize>, grammar: usize) -> Result<Children, Refused> {
        self.descend()?;
        self.count += 2;
        self.matcher.budget -= range.len() as i64 >> 4;
        let rules = self.prepare(grammar, &text[range.clone()])?;
        if range.is_empty() {
            self.descend()?;
            self.depth -= 2;
            return Ok(Children::Plain);
        }
        if let Some((rule, lane)) = self.filters[grammar].as_ref().and_then(Filter::whole) {
            self.descend()?;
            self.count += 1;
            self.matcher.budget -= lane.weight * range.len() as i64 / 8 + (range.len() as i64 >> 4) + 24;
            let token = self.token(rules.start + rule, lane.entry, text, range)?;
            self.depth -= 2;
            return Ok(self.pieces.add(std::iter::once(token)));
        }
        let grid = Grid { base: self.sheet.bits.len(), blocks: range.start / 64..(range.end - 1) / 64 + 1 };
        let level = Level {
            text,
            start: range.start,
            end: range.end,
            grammar,
            rules,
            grid,
            present: OnceCell::new(),
            words: OnceCell::new(),
            empties: Cell::new(0),
            is_merged: Cell::new(false),
        };
        let made = self.sheet.made.len();
        self.sheet.open(self.filters[grammar].as_ref().ok_or(Refused)?, &level);
        self.sweep(&level, level.rules.clone(), level.start, &mut { usize::MAX })?;
        let sheet = &mut self.sheet;
        let mut children = Children::Plain;
        if sheet.made.len() > made || level.empties.get() > 0 {
            let mut place = range.start;
            children = self.pieces.add(std::iter::from_fn(|| {
                let start = place;
                place = sheet.starts.next(start + 1, range.end);
                (start < range.end).then(|| {
                    if sheet.texts.contains(start) { Piece::text(place - start) } else { sheet.made[sheet.places[start] as usize] }
                })
            }));
        }
        sheet.made.truncate(made);
        sheet.bits.truncate(level.grid.base);
        sheet.starts.fill(range.clone(), false);
        sheet.starts.insert(range.start);
        sheet.texts.fill(range, false);
        self.depth -= 1;
        Ok(children)
    }

    fn sweep(&mut self, level: &Level, rules: Range<usize>, offset: usize, reach: &mut usize) -> Result<(), Refused> {
        self.descend()?;
        let mut load = Load::default();
        for rule in rules {
            let filter = self.filters[level.grammar].as_ref().ok_or(Refused)?;
            let Some(lane) = &filter.lanes[rule - level.rules.start] else { continue };
            if (!lane.greedy || *reach > level.end) && !filter.is_open(&self.sheet.bits, &level.grid, lane) {
                load.add(lane);
                continue;
            }
            let lane = *lane;
            self.charge(level, &mut load, offset, *reach)?;
            lane.passes.iter().for_each(|&table| self.matcher.distrust(table));
            if lane.is_byte && !lane.greedy && *reach > level.end && level.empties.get() == 0 && self.entries[lane.entry].inside.is_none() {
                self.take_bytes(level, rule, lane)?;
            } else if lane.greedy {
                self.seek(level, rule, lane, offset, reach)?;
            } else {
                self.scan(level, rule, lane, offset, reach)?;
            }
            lane.passes.iter().for_each(|&table| self.matcher.distrust(table));
            load.add(&lane);
        }
        self.charge(level, &mut load, offset, *reach)?;
        self.depth -= 1;
        Ok(())
    }

    fn charge(&mut self, level: &Level, load: &mut Load, offset: usize, reach: usize) -> Result<(), Refused> {
        let Load { lanes, weight, word_cost, byte_cost } = std::mem::take(load);
        if lanes == 0 {
            return Ok(());
        }
        let end = self.sheet.starts.next(reach, level.end);
        let (length, nodes) = ((end - offset) as i64, self.sheet.starts.count(offset..end) as i64);
        self.matcher.budget -= weight * length / 8 + lanes * (4 * nodes + 8) + byte_cost * length;
        if word_cost > 0 {
            let half = (end - offset) / 2 + 1;
            let words =
                if half > FEW_WORDS { half.min(*level.words.get_or_init(|| words(&level.text[level.start..level.end]))) } else { half };
            self.matcher.budget -= word_cost * words as i64;
        }
        if self.matcher.budget <= 0 { Err(Refused) } else { Ok(()) }
    }

    fn take_bytes(&mut self, level: &Level, rule: usize, lane: Lane) -> Result<(), Refused> {
        let token = self.token(rule, lane.entry, level.text, level.start..level.start + 1)?;
        let filter = self.filters[level.grammar].as_ref().ok_or(Refused)?;
        let later = filter.later(rule - level.rules.start);
        let first = level.grid.place(lane.slot, level.grid.blocks.start);
        for (index, block) in level.grid.blocks.clone().enumerate() {
            let mut places = self.sheet.bits[first + index] & self.sheet.texts.0[block];
            self.matcher.budget -= 7 * i64::from(places.count_ones());
            while places != 0 {
                let place = block * 64 + places.trailing_zeros() as usize;
                places &= places - 1;
                let (piece, end) = (self.sheet.starts.last(place), self.sheet.starts.next(place + 1, level.end));
                self.count += 3 + usize::from(piece < place) + usize::from(place + 1 < end);
                self.sheet.starts.insert(place);
                self.sheet.texts.fill(place..place + 1, false);
                self.sheet.cut(level, filter, later, piece, place..place + 1, end);
                self.sheet.places[place] = self.sheet.made.len() as u32;
                self.sheet.made.push(token);
            }
        }
        Ok(())
    }

    fn scan(&mut self, level: &Level, rule: usize, lane: Lane, offset: usize, reach: &mut usize) -> Result<(), Refused> {
        let limit = self.sheet.starts.next(*reach, level.end);
        let (mut piece, mut end, mut from) = (offset, offset, offset);
        while let Some(found) = self.hunt(level, lane)?.in_texts(&mut piece, &mut end, from..limit)? {
            let found = found.range(end).ok_or(Refused)?;
            self.put(level, rule, lane, piece, found.clone(), end, reach)?;
            self.matcher.trust = SURE;
            (piece, from) = (found.end, found.end);
        }
        Ok(())
    }

    fn hunt<'a>(&'a mut self, level: &'a Level<'a>, lane: Lane) -> Result<Hunt<'a>, Refused> {
        Ok(Hunt {
            filter: self.filters[level.grammar].as_ref().ok_or(Refused)?,
            program: self.entries[lane.entry].program.as_ref().ok_or(Refused)?,
            rows: &self.tables.rows,
            matcher: &mut self.matcher,
            sheet: &self.sheet,
            level,
            lane,
        })
    }

    fn seek(&mut self, level: &Level, rule: usize, lane: Lane, offset: usize, reach: &mut usize) -> Result<(), Refused> {
        let present = level.present.get_or_init(|| ByteSet::of(&level.text[level.start..level.end]));
        if !self.entries[lane.entry].outline.can_match(*present) {
            return Ok(());
        }
        let (mut from, mut end) = (offset, offset);
        loop {
            if from >= end {
                from = self.sheet.texts.next(from, level.end);
                end = from;
            }
            if from >= level.end.min(*reach) {
                return Ok(());
            }
            self.matcher.trust = SURE;
            let Some(found) = self.search_level(level, lane, from)? else { return Ok(()) };
            let found = found.range(level.end).ok_or(Refused)?;
            if found.start >= level.end {
                return Ok(());
            }
            let mut piece = from;
            if found.start >= end {
                end = self.sheet.starts.next(found.start + 1, level.end);
                if !self.sheet.texts.contains(found.start) {
                    from = end;
                    continue;
                }
                piece = self.sheet.starts.last(found.start);
            }
            from = found.end;
            end = self.put(level, rule, lane, piece, found, end, reach)?;
        }
    }

    fn search_level(&mut self, level: &Level, lane: Lane, start: usize) -> Result<Option<Match>, Refused> {
        let (end, place) = (level.end, usize::from(level.end == level.text.len()));
        let mut search = self.entries[lane.entry].searches[place];
        let is_same = search.is_same(self.texts, start, end);
        let last = if is_same { search.start.max(start) } else { end };
        let limit = end.min(last + 1);
        let (mut position, mut from, mut found) = (start, start, None);
        let mut hunt = self.hunt(level, lane)?;
        while position < limit {
            match hunt.run(start..end, from, position)? {
                Ok(result) => {
                    found = Some(result);
                    break;
                }
                Err(next) => (from, position) = (next, hunt.sheet.next(level, lane, next..limit, false)),
            }
        }
        self.matcher.budget -= lane.weight * (position.min(end) - start) as i64 / 8 + 8;
        if found.is_none() {
            lane.passes.iter().for_each(|&table| self.matcher.distrust(table));
        }
        if is_same {
            if found.is_none() {
                if !(search.gap.0..=search.gap.1).contains(&limit) {
                    search.gap = (limit, self.sheet.next(level, lane, limit..end, false));
                    self.entries[lane.entry].searches[place].gap = search.gap;
                }
                self.matcher.budget -= (search.gap.1 - limit) as i64 / 16;
            }
            found = found.or(search.found);
        }
        if !is_same || start < search.start {
            self.entries[lane.entry].searches[place] = Search { text: self.texts, start, end, found, gap: (0, 0) };
        }
        Ok(found)
    }

    #[allow(clippy::too_many_arguments)]
    fn put(
        &mut self,
        level: &Level,
        rule: usize,
        lane: Lane,
        piece: usize,
        found: Range<usize>,
        near: usize,
        reach: &mut usize,
    ) -> Result<usize, Refused> {
        if found.end > near && level.empties.get() > 0 {
            return Err(Refused);
        }
        let Sheet { starts, texts, .. } = &mut self.sheet;
        let mut end = near;
        if found.end > near {
            end = starts.next(found.end, level.end);
            if end < level.end && texts.contains(end) {
                end = starts.next(end + 1, level.end);
            }
            level.is_merged.set(true);
            self.matcher.budget -= 4 * starts.count(near..end) as i64;
            starts.fill(near..end, false);
            texts.fill(near..end, true);
        }
        self.matcher.budget -= 4;
        *reach = end.max(*reach);
        self.count += 1 + usize::from(piece < found.start) + usize::from(found.end < end);
        if found.is_empty() {
            self.has_empty = true;
            level.empties.set(level.empties.get() + 1);
        } else {
            starts.insert(found.start);
            texts.fill(found.clone(), false);
        }
        let filter = self.filters[level.grammar].as_ref().ok_or(Refused)?;
        self.sheet.cut(level, filter, filter.later(rule - level.rules.start), piece, found.clone(), end);
        let place = found.start;
        let next = found.end;
        let token = self.token(rule, lane.entry, level.text, found)?;
        if level.empties.get() > 0 {
            let nodes = self.sheet.starts.count(level.start..level.end) + level.empties.get();
            if matches!(token.role, Role::Embedded | Role::EmbeddedName) || nodes > level.end - level.start {
                return Err(Refused);
            }
            if token.length == 0 {
                return Ok(end);
            }
        }
        self.sheet.places[place] = self.sheet.made.len() as u32;
        self.sheet.made.push(token);
        if end > near {
            let mut nested = end;
            let same = self.grammars.rule(rule);
            let earlier = |&other: &usize| {
                let other = self.grammars.rule(other);
                (other.number, other.name) == (same.number, same.name)
            };
            let stop = level.rules.clone().find(earlier).unwrap_or(rule);
            self.sweep(level, level.rules.start..stop, place, &mut nested)?;
            *reach = nested.max(*reach);
            return Ok(next);
        }
        Ok(end)
    }

    fn token(&mut self, rule: usize, entry: usize, text: &[u8], found: Range<usize>) -> Result<Piece, Refused> {
        let rule = self.grammars.rule(rule);
        let (inside, kind) = (self.entries[entry].inside, self.entries[entry].kind.or(rule.kind));
        let length = found.len() as u32;
        let children = match inside {
            Some(inside) => self.level(text, found, inside)?,
            None => {
                self.count += 2;
                Children::Plain
            }
        };
        self.has_embedded |= rule.role() == Role::Embedded;
        Ok(Piece { length, children, role: rule.role(), kind })
    }
}
