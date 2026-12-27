use crate::bytes::ByteSet;
use crate::pattern::Repeat;
use crate::program::{Check, Gate, Op, Step};

#[derive(Clone, Copy, PartialEq)]
pub(crate) enum Place {
    Other,
    Word,
    End,
}

pub(crate) struct Doom<'a> {
    pub(crate) steps: &'a [Step],
    pub(crate) picks: &'a [[i32; 257]],
    pub(crate) sets: &'a [ByteSet],
    pub(crate) fuel: u32,
}

impl Doom<'_> {
    fn meets(&self, table: u32, at: Place) -> bool {
        let set = self.sets[table as usize];
        match at {
            Place::Other => set.meets(ByteSet::WORDS.inverted()),
            Place::Word => set.meets(ByteSet::WORDS),
            Place::End => false,
        }
    }

    fn opens(&self, gate: Gate, at: Place) -> bool {
        if at == Place::End { gate.at_end } else { self.meets(gate.table, at) }
    }

    pub(crate) fn cost(&mut self, index: u32, left: u32, after_word: bool, at: Place) -> Option<i64> {
        self.fuel = self.fuel.checked_sub(1)?;
        let Step { op, next, .. } = self.steps[index as usize];
        let is_word = at == Place::Word;
        let cost = match op {
            Op::Jump => return self.cost(next, left, after_word, at),
            Op::Byte(byte) if at == Place::End || ByteSet::WORDS.contains(byte) != is_word => 0,
            Op::Set(table) if !self.meets(table, at) => 0,
            Op::Byte(_) | Op::Set(_) => {
                let left = left.checked_sub(1)?;
                let mut after = |at| self.cost(next, left, is_word, at);
                after(Place::Other)?.max(after(Place::Word)?).max(after(Place::End)?)
            }
            Op::Open(_) | Op::Close(_) | Op::Enter(_) => self.go(true, next, left, after_word, at)?,
            Op::Check(Check::TextStart) => 0,
            Op::Check(Check::TextEnd) => self.go(at == Place::End, next, left, after_word, at)?,
            Op::Check(Check::LineStart) => self.go(!after_word, next, left, after_word, at)?,
            Op::Check(Check::LineEnd) => self.go(!is_word, next, left, after_word, at)?,
            Op::Check(Check::WordEdge) => self.go(after_word != is_word, next, left, after_word, at)?,
            Op::Check(Check::WordInside) => self.go(after_word == is_word, next, left, after_word, at)?,
            Op::Peek(gate) => {
                let goes = self.opens(gate, at);
                self.go(goes, next, left, after_word, at)?
            }
            Op::Choice { gate, at_start, other, other_gate, .. } => {
                let (first, second) = (!at_start && self.opens(gate, at), self.opens(other_gate, at));
                self.go(first, next, left, after_word, at)? + self.go(second, other, left, after_word, at)?
            }
            Op::Pick(pick) => {
                let mut entries: Vec<i32> = match at {
                    Place::End => vec![self.picks[pick as usize][256]],
                    _ => (0..=255)
                        .filter(|&byte| ByteSet::WORDS.contains(byte) == is_word)
                        .map(|byte| self.picks[pick as usize][usize::from(byte)])
                        .collect(),
                };
                entries.sort_unstable();
                entries.dedup();
                let mut most = 0;
                for entry in entries {
                    most = most.max(self.go(entry >= 0, entry as u32, left, after_word, at)?);
                }
                most
            }
            Op::Run { table, leave, repeat: Repeat { least, .. }, .. } if !self.meets(table, at) => {
                let goes = least == 0 && self.opens(leave, at);
                self.go(goes, next, left, after_word, at)?
            }
            Op::Loop { gate, sure, body, leave, .. } if sure.is_none_or(|sure| !self.meets(sure, at)) => {
                let (first, second) = (self.opens(gate, at), self.opens(leave, at));
                1 + self.go(first, body, left, after_word, at)? + self.go(second, next, left, after_word, at)?
            }
            Op::Look { body, negative, .. } => {
                3 + self.cost(body, left, after_word, at)? + self.go(negative, next, left, after_word, at)?
            }
            Op::Whole { body, .. } => 3 + self.cost(body, left, after_word, at)?,
            Op::Accept | Op::Reference(_) | Op::Run { .. } | Op::Loop { .. } => return None,
        };
        Some(cost + 1)
    }

    fn go(&mut self, goes: bool, index: u32, left: u32, after_word: bool, at: Place) -> Option<i64> {
        if goes { self.cost(index, left, after_word, at) } else { Some(0) }
    }
}
