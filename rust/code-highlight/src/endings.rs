use crate::bytes::ByteSet;
use crate::node::First;
use crate::pattern::{Repeat, UNLIMITED};
use crate::program::{Check, Gate, Op, Program, Step};

const DEEPEST: usize = 64;
const MOST_STEPS: usize = 2048;
const MOST_MARKS: u32 = 128;

#[derive(Clone, Copy, PartialEq)]
enum Part {
    Before,
    Word,
    Space,
    Mark,
}

#[derive(Clone, Copy)]
struct Spot {
    part: Part,
    now: ByteSet,
    mark: First,
    after_word: Option<bool>,
    can_start: bool,
}

#[derive(Clone, Copy)]
struct Found {
    marks: First,
    cost: i64,
}

pub(crate) struct Ending {
    pub(crate) marks: [ByteSet; 2],
    pub(crate) word_cost: i64,
    pub(crate) byte_cost: i64,
}

struct Search<'a> {
    program: &'a Program,
    sets: &'a [ByteSet],
    is_spaced: bool,
    open: First,
    depth: usize,
    steps: usize,
}

impl Spot {
    fn new(part: Part, now: ByteSet, after_word: Option<bool>, mark: First) -> Self {
        Self { part, now, mark, after_word, can_start: after_word != Some(true) }
    }

    fn only(self, set: ByteSet, at_end: bool) -> Self {
        if self.part == Part::Mark {
            Self { mark: First { set: self.mark.set.common(set), at_end: self.mark.at_end && at_end }, ..self }
        } else {
            Self { now: self.now.common(set), ..self }
        }
    }

    fn is_empty(&self) -> bool {
        self.mark.set == ByteSet::EMPTY && !self.mark.at_end || self.part != Part::Mark && self.now == ByteSet::EMPTY
    }

    fn passing(self, check: Check) -> Self {
        let is_mark = self.part == Part::Mark;
        let kept = match check {
            Check::TextStart => self.can_start,
            Check::TextEnd => return self.only(if is_mark { ByteSet::EMPTY } else { ByteSet::ALL }, true).when(is_mark),
            Check::LineStart => self.after_word != Some(true),
            Check::LineEnd => return self.only(ByteSet::SEPARATORS, true),
            Check::WordEdge | Check::WordInside => {
                let Some(after_word) = self.after_word else { return self };
                let words = if after_word == (check == Check::WordEdge) { ByteSet::WORDS.inverted() } else { ByteSet::WORDS };
                return self.only(words, after_word == (check == Check::WordEdge));
            }
        };
        self.when(kept)
    }

    fn when(self, kept: bool) -> Self {
        if kept { self } else { Self { mark: First::NOTHING, ..self } }
    }
}

impl Ending {
    pub(crate) fn new(program: &Program, sets: &[ByteSet]) -> Option<Self> {
        let mut ending = Self { marks: [ByteSet::EMPTY; 2], word_cost: 0, byte_cost: 0 };
        for (is_spaced, marks) in [false, true].into_iter().zip(&mut ending.marks) {
            let set = if is_spaced { ByteSet::EMPTY } else { ByteSet::WORDS };
            let mark = First { set: set.union(ByteSet::SPACES).inverted(), at_end: true };
            let mut search = Search { program, sets, is_spaced, open: First::NOTHING, depth: 0, steps: 0 };
            let mut costs = [0; 3];
            let spots = [
                Spot::new(Part::Word, ByteSet::WORDS, Some(true), mark),
                Spot::new(Part::Word, ByteSet::WORDS, Some(false), mark),
                Spot::new(Part::Before, ByteSet::WORDS.inverted(), None, mark),
            ];
            for (spot, cost) in spots.into_iter().zip(&mut costs) {
                let found = search.step(program.entry, spot)?;
                search.open = search.open.or(found.marks);
                *cost = found.cost + 1;
                if search.open.at_end {
                    return None;
                }
            }
            *marks = search.open.set;
            ending.byte_cost = ending.byte_cost.max(costs[0]);
            ending.word_cost = ending.word_cost.max(costs[1] + costs[2]);
        }
        (ending.marks[0].count() < MOST_MARKS).then_some(ending)
    }
}

impl Search<'_> {
    const NOTHING: Found = Found { marks: First::NOTHING, cost: 0 };

    fn step(&mut self, index: u32, spot: Spot) -> Option<Found> {
        if spot.is_empty() {
            return Some(Self::NOTHING);
        }
        self.steps += 1;
        self.depth += 1;
        if self.depth > DEEPEST || self.steps > MOST_STEPS || self.open.at_end {
            return None;
        }
        let Step { op, next, .. } = self.program.steps[index as usize];
        let mut found = match op {
            Op::Accept => Found { marks: spot.mark, cost: 0 },
            Op::Jump | Op::Open(_) | Op::Close(_) | Op::Enter(_) => self.step(next, spot)?,
            Op::Byte(byte) => self.take(ByteSet::of(&[byte]), next, spot)?,
            Op::Set(table) => self.take(self.set(table), next, spot)?,
            Op::Check(check) => self.step(next, spot.passing(check))?,
            Op::Peek(gate) => self.step(next, self.narrowed(spot, gate))?,
            Op::Reference(_) | Op::Whole { .. } => self.give_up(spot),
            Op::Choice { gate, at_start, other, other_gate, .. } => {
                let first = self.narrowed(spot, gate).when(!at_start || spot.can_start);
                let second = self.narrowed(spot, other_gate);
                let is_either = !self.set(gate.table).meets(self.set(other_gate.table)) && !(gate.at_end && other_gate.at_end);
                let (first, second) = (self.step(next, first)?, self.step(other, second)?);
                let cost = if is_either { first.cost.max(second.cost) } else { first.cost + second.cost };
                Found { marks: first.marks.or(second.marks), cost }
            }
            Op::Pick(pick) => self.pick(pick as usize, spot)?,
            Op::Run { table, leave, repeat, .. } => self.run(self.set(table), leave, repeat, next, spot)?,
            Op::Loop { gate, leave, .. } => {
                let entering = self.narrowed(spot, gate);
                if !entering.is_empty() {
                    self.give_up(entering);
                }
                if !entering.is_empty() && spot.part != Part::Mark { Self::NOTHING } else { self.step(next, self.narrowed(spot, leave))? }
            }
            Op::Look { body, negative, .. } => {
                let inner = self.step(body, spot)?;
                let mark = if negative { spot.mark } else { inner.marks };
                let after = self.step(next, Spot { mark, ..spot })?;
                Found { marks: after.marks, cost: 3 + inner.cost + after.cost }
            }
        };
        found.cost += if matches!(op, Op::Loop { .. } | Op::Run { .. }) { 2 } else { 1 };
        self.depth -= 1;
        Some(found)
    }

    fn set(&self, table: u32) -> ByteSet {
        self.sets[table as usize]
    }

    fn narrowed(&self, spot: Spot, gate: Gate) -> Spot {
        spot.only(self.set(gate.table), gate.at_end)
    }

    fn give_up(&mut self, spot: Spot) -> Found {
        self.open = self.open.or(spot.mark);
        Self::NOTHING
    }

    fn after(&self, spot: Spot) -> [Option<Spot>; 2] {
        let to = |part, now, after_word| Some(Spot { part, now, after_word: Some(after_word), can_start: false, ..spot });
        match spot.part {
            Part::Before => [to(Part::Word, ByteSet::WORDS, false), None],
            Part::Word if self.is_spaced => [to(Part::Word, ByteSet::WORDS, true), to(Part::Space, ByteSet::SPACES, true)],
            Part::Word => [to(Part::Word, ByteSet::WORDS, true), to(Part::Mark, ByteSet::ALL, true)],
            Part::Space => [to(Part::Space, ByteSet::SPACES, false), to(Part::Mark, ByteSet::ALL, false)],
            Part::Mark => [None; 2],
        }
    }

    fn any(&mut self, index: u32, spots: impl IntoIterator<Item = Spot>) -> Option<Found> {
        spots.into_iter().try_fold(Self::NOTHING, |found, spot| {
            let other = self.step(index, spot)?;
            Some(Found { marks: found.marks.or(other.marks), cost: found.cost.max(other.cost) })
        })
    }

    fn take(&mut self, set: ByteSet, next: u32, spot: Spot) -> Option<Found> {
        let taken = spot.only(set, false);
        if taken.is_empty() {
            Some(Self::NOTHING)
        } else if spot.part == Part::Mark {
            Some(self.give_up(taken))
        } else {
            self.any(next, self.after(spot).into_iter().flatten())
        }
    }

    fn pick(&mut self, pick: usize, spot: Spot) -> Option<Found> {
        let entries = &self.program.picks[pick];
        let set = if spot.part == Part::Mark { spot.mark.set } else { spot.now };
        let mut ways: Vec<(i32, ByteSet, bool)> = Vec::new();
        let bytes = set.members().map(|byte| (entries[usize::from(byte)], Some(byte)));
        for (entry, byte) in bytes.chain([(entries[256], None)]).filter(|(entry, _)| *entry >= 0) {
            let index = ways.iter().position(|way| way.0 == entry).unwrap_or(ways.len());
            if index == ways.len() {
                ways.push((entry, ByteSet::EMPTY, false));
            }
            match byte {
                Some(byte) => ways[index].1.insert(byte),
                None => ways[index].2 = true,
            }
        }
        ways.into_iter().try_fold(Self::NOTHING, |found, (entry, set, at_end)| {
            let other = self.step(entry as u32, spot.only(set, at_end))?;
            Some(Found { marks: found.marks.or(other.marks), cost: found.cost.max(other.cost) })
        })
    }

    fn run(&mut self, set: ByteSet, leave: Gate, repeat: Repeat, next: u32, spot: Spot) -> Option<Found> {
        let staying = spot.when(repeat.least == 0);
        if repeat.most == 1 {
            let taken = self.take(set, next, spot)?;
            let staying = self.step(next, self.narrowed(staying, leave))?;
            return Some(Found { marks: taken.marks.or(staying.marks), cost: taken.cost + staying.cost });
        }
        let mut exits = Vec::new();
        if repeat.most != UNLIMITED || !self.pass(set, self.set(leave.table), spot, &mut exits) {
            return Some(self.give_up(spot));
        }
        exits.push(staying.only(set.inverted(), true));
        let exits = exits.into_iter().map(|exit| self.narrowed(exit, leave)).collect::<Vec<_>>();
        self.any(next, exits)
    }

    fn pass(&mut self, set: ByteSet, leave: ByteSet, spot: Spot, exits: &mut Vec<Spot>) -> bool {
        let taken = spot.only(set, false);
        if taken.is_empty() {
            return true;
        }
        if spot.part == Part::Mark {
            self.give_up(taken);
            return true;
        }
        !taken.now.meets(leave)
            && self.after(spot).into_iter().flatten().all(|after| {
                exits.push(after.only(set.inverted(), true));
                if after.part == spot.part { !after.now.common(set).meets(leave) } else { self.pass(set, leave, after, exits) }
            })
    }
}
