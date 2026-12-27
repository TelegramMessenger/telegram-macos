use std::ops::Range;

use crate::pattern::Repeat;
use crate::program::{Anchor, Check, Gate, Glide, Op, Program, Step, WORDS};

pub(crate) struct Exhausted;

#[derive(Clone, Copy)]
enum Trail {
    Step { index: u32, at: u32 },
    Run { index: u32, from: u32, to: u32 },
    LazyRun { index: u32, at: u32, count: i32 },
    LazyLoop { index: u32, at: u32 },
    Loop { slot: u32, count: i32, start: i32 },
    Slot { slot: u32, from: u32, to: i32 },
}

#[derive(Clone, Copy, PartialEq)]
pub(crate) struct Match {
    pub(crate) start: usize,
    pub(crate) end: usize,
    pub(crate) lead: Option<usize>,
}

impl Match {
    pub(crate) fn range(&self, limit: usize) -> Option<Range<usize>> {
        let start = self.start + self.lead.unwrap_or(0);
        (start <= limit).then_some(start..if start <= self.end { self.end } else { limit })
    }
}

#[derive(Default)]
pub(crate) struct Matcher {
    pub(crate) budget: i64,
    pub(crate) is_exact: bool,
    pub(crate) trust: u32,
    doubts: u32,
    trail: Vec<Trail>,
    groups: Vec<(u32, i32)>,
    loops: Vec<(i32, i32)>,
    skipped: usize,
    echo: usize,
    known: Vec<Known>,
}

pub(crate) const SURE: u32 = 1;
const SKIPPED: i64 = 6;

#[derive(Clone, Default)]
struct Known {
    range: Range<usize>,
    trust: u32,
}

#[derive(Clone, Copy)]
struct Scene<'a> {
    program: &'a Program,
    tables: &'a [[bool; 256]],
    text: &'a [u8],
    start: usize,
}

impl Scene<'_> {
    #[inline(always)]
    fn holds(&self, table: u32, position: usize) -> bool {
        self.tables[table as usize][usize::from(self.text[position])]
    }

    fn is_in_word(&self, position: usize) -> bool {
        position < self.text.len() && self.holds(WORDS, position - 1) && self.holds(WORDS, position)
    }

    #[inline(always)]
    fn opens(&self, gate: Gate, position: usize) -> bool {
        match self.text.get(position) {
            Some(&byte) => self.tables[gate.table as usize][usize::from(byte)],
            None => gate.at_end,
        }
    }

    #[inline(always)]
    fn holds_at(&self, check: Check, position: usize) -> bool {
        match check {
            Check::TextStart => position == self.start,
            Check::TextEnd => position == self.text.len(),
            Check::LineStart => self.is_line_start(position),
            Check::LineEnd => self.is_line_end(position),
            Check::WordEdge => self.is_edge(position),
            Check::WordInside => !self.is_edge(position),
        }
    }

    fn is_word(&self, position: usize) -> bool {
        position < self.text.len() && self.holds(WORDS, position)
    }

    fn is_edge(&self, position: usize) -> bool {
        (position > self.start && self.is_word(position - 1)) != self.is_word(position)
    }

    fn is_separator(&self, position: usize) -> bool {
        matches!(self.text[position], 10 | 12 | 13)
    }

    fn splits_line_end(&self, position: usize) -> bool {
        self.text[position - 1] == 13 && self.text[position] == 10
    }

    fn is_line_start(&self, position: usize) -> bool {
        position == self.start || self.is_separator(position - 1) && (position == self.text.len() || !self.splits_line_end(position))
    }

    fn is_line_end(&self, position: usize) -> bool {
        position == self.text.len() || self.is_separator(position) && (position == self.start || !self.splits_line_end(position))
    }

    fn limit(&self, position: usize, most: i32) -> usize {
        self.text.len().min(position.saturating_add(most as usize))
    }
}

impl Matcher {
    pub(crate) fn forget_text(&mut self) {
        self.known.clear();
        (self.trust, self.doubts) = (SURE, SURE);
    }

    pub(crate) fn doubt(&mut self) {
        self.doubts += 1;
        self.trust = self.doubts;
    }

    pub(crate) fn distrust(&mut self, table: u32) {
        if let Some(known) = self.known.get_mut(table as usize) {
            known.trust = 0;
        }
    }

    fn recall(&self, table: u32, place: usize) -> (Range<usize>, bool, bool) {
        let Known { range, trust } = self.known[table as usize].clone();
        let is_known = range.contains(&place);
        (range, is_known, trust == SURE || trust == self.trust)
    }

    fn learn(&mut self, table: u32, range: Range<usize>) {
        self.known[table as usize] = Known { range, trust: self.trust };
    }

    fn spend(&mut self, cost: i64) -> Result<(), Exhausted> {
        self.budget -= cost;
        if self.budget > 0 { Ok(()) } else { Err(Exhausted) }
    }

    pub(crate) fn find(
        &mut self,
        program: &Program,
        tables: &[[bool; 256]],
        text: &[u8],
        range: Range<usize>,
        last: usize,
    ) -> Result<Option<Match>, Exhausted> {
        self.fit(program, tables);
        let (start, end) = (range.start, range.end);
        let scene = Scene { program, tables, text: &text[..end], start };
        let openings = &program.openings;
        let mut position = start;
        loop {
            self.spend(1)?;
            match program.anchor {
                Anchor::Text if position > start => return Ok(None),
                Anchor::Line(table) if position > start => {
                    position = self.pass(&scene, table, position - 1, end) + 1;
                    if position > end {
                        return Ok(None);
                    }
                }
                Anchor::Text | Anchor::Line(_) => {}
                Anchor::Word | Anchor::None => {
                    if position > start || !openings.change_at_start() {
                        let limit = end.saturating_sub(2).min(last + 1).min(position + 32);
                        position = openings.skip(text, position, limit);
                    }
                    if position < end && scene.holds(program.gap, position) {
                        position = self.pass(&scene, program.gap, position, end);
                    }
                }
            }
            if position > last || position == end && !program.at_end {
                return Ok(None);
            }
            if let Anchor::Word = program.anchor
                && position > start
                && scene.holds(WORDS, position - 1)
            {
                position = self.pass(&scene, WORDS, position, end);
            } else if program.starts_at_edge && !self.is_exact && position > start && scene.is_in_word(position) {
                let next = self.pass(&scene, WORDS, position, end);
                self.budget -= SKIPPED * (next - position) as i64;
                position = next;
            } else if !openings.can_start(scene.text, position, position == start) {
                position += 1;
            } else {
                match self.start(&scene, program.entry, position)? {
                    Ok(found) => return Ok(Some(found)),
                    Err(next) => position = next,
                }
            }
            if position > last {
                return Ok(None);
            }
        }
    }

    fn fit(&mut self, program: &Program, tables: &[[bool; 256]]) {
        if self.known.len() < tables.len() {
            self.known.resize_with(tables.len(), Known::default);
        }
        if self.loops.len() < program.loops {
            self.loops.resize(program.loops, (0, 0));
        }
        self.trail.clear();
    }

    fn start(&mut self, scene: &Scene, entry: u32, position: usize) -> Result<Result<Match, usize>, Exhausted> {
        let program = scene.program;
        if program.slots > 0 {
            self.groups.clear();
            self.groups.resize(program.slots, (0, -1));
        }
        self.skipped = position;
        let Some(end) = self.run(scene, entry, position)? else { return Ok(Err(self.skipped + 1)) };
        let lead = program.lead.map(|slot| self.groups[slot as usize]);
        let lead = lead.and_then(|(from, to)| usize::try_from(i64::from(to) - i64::from(from)).ok());
        Ok(Ok(Match { start: position, end, lead }))
    }

    pub(crate) fn attempt(
        &mut self,
        program: &Program,
        tables: &[[bool; 256]],
        text: &[u8],
        start: usize,
        position: usize,
    ) -> Result<Result<Match, usize>, Exhausted> {
        self.fit(program, tables);
        let (entry, cost) = program.after_edge.map_or((program.entry, 0), |entry| (entry, 1));
        self.budget -= cost;
        let before = self.budget;
        self.echo = position;
        if program.starts_at_edge && !self.is_exact && position > start && (Scene { program, tables, text, start }).is_in_word(position) {
            self.budget -= SKIPPED;
            return Ok(Err(position + 1));
        }
        let result = self.start(&Scene { program, tables, text, start }, entry, position)?;
        Ok(result.map_err(|next| {
            if self.echo > next {
                self.budget -= (before - self.budget + 1) * (self.echo - next) as i64;
            }
            next.max(self.echo)
        }))
    }

    #[inline(always)]
    fn pass(&mut self, scene: &Scene, table: u32, start: usize, end: usize) -> usize {
        let row = &scene.tables[table as usize];
        let near = end.min(start + 16);
        let passed = |from: usize, to: usize| {
            let stop = scene.text[from..to].iter().position(|&byte| !row[usize::from(byte)]);
            stop.map_or(to, |stop| from + stop)
        };
        let position = passed(start, near);
        if position < near || near == end { position } else { self.pass_far(table, start, near, end, passed) }
    }

    fn pass_far(&mut self, table: u32, start: usize, near: usize, end: usize, passed: impl Fn(usize, usize) -> usize) -> usize {
        let (known, is_known, is_sure) = self.recall(table, near);
        let from = if is_known { known.end.min(end) } else { near };
        let position = passed(from, end);
        self.budget -= (position - if is_sure { from } else { near }) as i64 >> 4;
        self.learn(table, if is_known && is_sure { start.min(known.start)..position.max(known.end) } else { start..position });
        position
    }

    fn pass_back(&mut self, scene: &Scene, table: u32, start: usize, end: usize) -> usize {
        let row = &scene.tables[table as usize];
        let near = start.max(end.saturating_sub(16));
        let passed = |from: usize, to: usize| {
            let stop = scene.text[from..to].iter().rposition(|&byte| !row[usize::from(byte)]);
            stop.map_or(from, |stop| from + stop + 1)
        };
        let position = passed(near, end);
        if position > near || near == start {
            return position;
        }
        let (known, is_known, is_sure) = self.recall(table, near - 1);
        let to = if is_known { known.start.max(start) } else { near };
        let position = passed(start, to);
        self.budget -= (if is_sure { to } else { near } - position) as i64 >> 4;
        self.learn(table, if is_known && is_sure { position.min(known.start)..end.max(known.end) } else { position..end });
        position
    }

    fn save_loop(&mut self, slot: u32) {
        let (count, start) = self.loops[slot as usize];
        self.trail.push(Trail::Loop { slot, count, start });
    }

    fn save_group(&mut self, slot: u32) {
        let (from, to) = self.groups[slot as usize];
        self.trail.push(Trail::Slot { slot, from, to });
    }

    fn aside(&mut self, scene: &Scene, body: u32, saves: bool, position: usize) -> Result<Option<usize>, Exhausted> {
        self.budget -= 3;
        if saves {
            (0..scene.program.slots as u32).for_each(|slot| self.save_group(slot));
        }
        let mark = self.trail.len();
        let found = self.run(scene, body, position)?;
        self.trail.truncate(mark);
        Ok(found)
    }

    fn run(&mut self, scene: &Scene, entry: u32, start: usize) -> Result<Option<usize>, Exhausted> {
        let Scene { program, text, .. } = *scene;
        let bottom = self.trail.len();
        let (mut current, mut position, mut spent) = (entry as usize, start, 0);
        'steps: loop {
            let Step { op, next, cost } = &program.steps[current];
            spent += i64::from(*cost);
            if spent >= self.budget {
                self.budget -= spent;
                return Err(Exhausted);
            }
            'failed: {
                match *op {
                    Op::Accept => {
                        self.budget -= spent;
                        return Ok(Some(position));
                    }
                    Op::Jump => {
                        current = *next as usize;
                        continue 'steps;
                    }
                    Op::Byte(byte) => {
                        if text.get(position) != Some(&byte) {
                            break 'failed;
                        }
                        position += 1;
                    }
                    Op::Set(table) => {
                        if !scene.opens(Gate { table, at_end: false }, position) {
                            break 'failed;
                        }
                        position += 1;
                    }
                    Op::Open(slot) => {
                        if !self.trail.is_empty() {
                            self.save_group(slot);
                        }
                        self.groups[slot as usize].0 = position as u32;
                    }
                    Op::Close(slot) => {
                        if !self.trail.is_empty() {
                            self.save_group(slot);
                        }
                        self.groups[slot as usize].1 = position as i32;
                    }
                    Op::Reference(slot) => {
                        let (from, to) = self.groups[slot as usize];
                        let from = from as usize;
                        let length = usize::try_from(to).ok().and_then(|to| to.checked_sub(from));
                        let Some(length) = length.filter(|&length| length <= text.len() - position) else { break 'failed };
                        self.budget -= length as i64 >> 4;
                        let (left, right) = (&text[from..from + length], &text[position..position + length]);
                        if !(if program.ignores_case { left.eq_ignore_ascii_case(right) } else { left == right }) {
                            break 'failed;
                        }
                        position += length;
                    }
                    Op::Check(check) => {
                        if !scene.holds_at(check, position) {
                            break 'failed;
                        }
                    }
                    Op::Peek(gate) => {
                        if !scene.opens(gate, position) {
                            break 'failed;
                        }
                    }
                    Op::Choice { gate, at_start, other, other_gate, .. } => {
                        let takes_other = scene.opens(other_gate, position);
                        if !scene.opens(gate, position) || at_start && position != scene.start {
                            if !takes_other {
                                break 'failed;
                            }
                            current = other as usize;
                            continue 'steps;
                        }
                        if takes_other {
                            self.trail.push(Trail::Step { index: other, at: position as u32 });
                        }
                    }
                    Op::Pick(pick) => {
                        let entry = program.picks[pick as usize][text.get(position).map_or(256, |&byte| usize::from(byte))];
                        if entry < 0 {
                            break 'failed;
                        }
                        current = entry as usize;
                        continue 'steps;
                    }
                    Op::Run { table, leave, repeat: Repeat { least, most, greedy: true }, is_firm, is_edged, .. } => {
                        let from = position;
                        position = self.pass(scene, table, from, scene.limit(from, most));
                        let count = position - from;
                        if program.echo == Some(current as u32) {
                            self.echo = position;
                        }
                        if count < least as usize {
                            break 'failed;
                        }
                        if program.leading_run == Some(current as u32) && count < most as usize {
                            self.skipped = position;
                        }
                        if is_firm && !self.is_exact && count <= least as usize + 16 {
                            self.budget -= if is_edged { 1 + SKIPPED * (count - least as usize) as i64 } else { 1 };
                        } else if count > least as usize {
                            let from = from as u32 + least as u32;
                            self.trail.push(Trail::Run { index: current as u32, from, to: position as u32 });
                        }
                        if !scene.opens(leave, position) {
                            break 'failed;
                        }
                    }
                    Op::Run { table, repeat: Repeat { least, .. }, .. } => {
                        let from = position;
                        let limit = scene.limit(from, least);
                        while position < limit && scene.holds(table, position) {
                            position += 1;
                        }
                        let count = (position - from) as i32;
                        self.budget -= i64::from(count >> 4);
                        if count != least || !self.resume(scene, op, current as u32, &mut position, count) {
                            break 'failed;
                        }
                    }
                    Op::Enter(slot) => {
                        if !self.trail.is_empty() {
                            self.save_loop(slot);
                        }
                        self.loops[slot as usize] = (0, -1);
                        current = *next as usize;
                        continue 'steps;
                    }
                    Op::Loop { gate, sure, glide, body, leave, repeat, slot } => {
                        spent += 1;
                        if let Some(sure) = sure
                            && position < text.len()
                            && scene.holds(sure, position)
                        {
                            let from = position;
                            position = self.pass(scene, sure, from, text.len());
                            self.save_loop(slot);
                            self.loops[slot as usize].0 += (position - from) as i32;
                            self.loops[slot as usize].1 = position as i32 - 1;
                        } else if let Some(glide) = glide
                            && !self.is_exact
                        {
                            let from = position;
                            position = self.glide(scene, glide, from);
                            if position > from {
                                spent += i64::from(glide.cost) * (position - from) as i64;
                                self.save_loop(slot);
                                self.loops[slot as usize].0 += (position - from) as i32;
                                self.loops[slot as usize].1 = position as i32 - 1;
                            }
                        }
                        let (count, last) = self.loops[slot as usize];
                        let is_stuck = count > 0 && last == position as i32;
                        let can_repeat = !is_stuck && count < repeat.most && scene.opens(gate, position);
                        let can_leave = (is_stuck || count >= repeat.least) && scene.opens(leave, position);
                        if can_leave && !(can_repeat && repeat.greedy) {
                            if can_repeat {
                                self.trail.push(Trail::LazyLoop { index: current as u32, at: position as u32 });
                            }
                        } else if can_repeat {
                            if can_leave {
                                self.trail.push(Trail::Step { index: *next, at: position as u32 });
                            }
                            self.save_loop(slot);
                            self.loops[slot as usize] = (count + 1, position as i32);
                            current = body as usize;
                            continue 'steps;
                        } else {
                            break 'failed;
                        }
                    }
                    Op::Look { body, negative, saves } => {
                        self.budget -= std::mem::take(&mut spent);
                        if self.aside(scene, body, saves, position)?.is_some() == negative {
                            break 'failed;
                        }
                    }
                    Op::Whole { body, saves } => {
                        self.budget -= std::mem::take(&mut spent);
                        let Some(stop) = self.aside(scene, body, saves, position)? else { break 'failed };
                        position = stop;
                    }
                }
                current -= 1;
                continue 'steps;
            }
            if !self.back(scene, bottom, &mut current, &mut position) {
                self.budget -= spent;
                return Ok(None);
            }
        }
    }

    fn glide(&self, scene: &Scene, glide: Glide, from: usize) -> usize {
        let row = &scene.tables[glide.table as usize];
        let rest = &scene.text[from..];
        let passed = match glide.stop.map(|slot| self.groups[usize::from(slot)]) {
            None => rest.iter().position(|&byte| !row[usize::from(byte)]),
            Some((at, end)) if i64::from(end) == i64::from(at) + 1 => {
                let quote = scene.text[at as usize];
                rest.iter().position(|&byte| byte == quote || !row[usize::from(byte)])
            }
            Some(_) => Some(0),
        };
        from + passed.unwrap_or(rest.len())
    }

    fn resume(&mut self, scene: &Scene, op: &Op, index: u32, position: &mut usize, taken: i32) -> bool {
        let Op::Run { inner, table, leave, repeat, .. } = *op else { return false };
        let from = *position;
        *position = self.pass(scene, inner, from, scene.limit(from, repeat.most - taken));
        if !scene.opens(leave, *position) {
            return false;
        }
        let count = taken + (*position - from) as i32;
        if count < repeat.most && *position < scene.text.len() && scene.holds(table, *position) {
            self.trail.push(Trail::LazyRun { index, at: *position as u32 + 1, count: count + 1 });
        }
        true
    }

    fn back(&mut self, scene: &Scene, bottom: usize, current: &mut usize, position: &mut usize) -> bool {
        while self.trail.len() > bottom {
            let Some(last) = self.trail.pop() else { return false };
            match last {
                Trail::Step { index, at } => {
                    (*current, *position) = (index as usize, at as usize);
                    return true;
                }
                Trail::Run { index, from, to } => {
                    self.budget -= 1;
                    let Step { op: Op::Run { inner, .. }, next, .. } = scene.program.steps[index as usize] else { return false };
                    let place = self.pass_back(scene, inner, from as usize, to as usize) as u32;
                    if place > from {
                        if place - 1 > from {
                            self.trail.push(Trail::Run { index, from, to: place - 1 });
                        }
                        (*current, *position) = (next as usize, place as usize - 1);
                        return true;
                    }
                }
                Trail::LazyRun { index, at, count } => {
                    self.budget -= 1;
                    let Step { op, next, .. } = &scene.program.steps[index as usize];
                    *position = at as usize;
                    if self.resume(scene, op, index, position, count) {
                        *current = *next as usize;
                        return true;
                    }
                }
                Trail::LazyLoop { index, at } => {
                    let Op::Loop { body, slot, .. } = scene.program.steps[index as usize].op else { return false };
                    self.save_loop(slot);
                    self.loops[slot as usize].0 += 1;
                    self.loops[slot as usize].1 = at as i32;
                    (*current, *position) = (body as usize, at as usize);
                    return true;
                }
                Trail::Loop { slot, count, start } => self.loops[slot as usize] = (count, start),
                Trail::Slot { slot, from, to } => self.groups[slot as usize] = (from, to),
            }
        }
        false
    }
}
