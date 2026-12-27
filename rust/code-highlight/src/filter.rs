use std::ops::Range;

use crate::bytes::ByteSet;
use crate::endings::Ending;
use crate::openings::Masks;
use crate::program::{Anchor, Program, WORDS};

const END: usize = 256;
const MOST_DOOMED: i64 = 24;

type Rows = [[u64; 257]; 3];

#[derive(Clone, Copy)]
pub(crate) struct Lane {
    pub(crate) slot: usize,
    pub(crate) entry: usize,
    pub(crate) greedy: bool,
    pub(crate) weight: i64,
    pub(crate) passes: [u32; 2],
    pub(crate) word_cost: i64,
    pub(crate) byte_cost: i64,
    pub(crate) is_byte: bool,
    is_whole: bool,
    word: usize,
    mask: u64,
}

struct Word {
    before: [u64; 256],
    inner: Rows,
    start: Rows,
    endings: Option<Box<[u64; 2 * (END + 1)]>>,
    guarded: u64,
    slots: [u32; 64],
    used: u32,
}

pub(crate) struct Filter {
    pub(crate) lanes: Vec<Option<Lane>>,
    pub(crate) count: usize,
    pub(crate) seen: ByteSet,
    pub(crate) waiting: Vec<usize>,
    pub(crate) volume: usize,
    later: Vec<u64>,
    words: Vec<Word>,
}

pub(crate) struct Grid {
    pub(crate) base: usize,
    pub(crate) blocks: Range<usize>,
}

#[derive(Default)]
struct End<'a> {
    text: &'a [u8],
    word: Range<usize>,
    place: Option<usize>,
}

impl End<'_> {
    #[inline(always)]
    fn find(&mut self, position: usize) -> Option<usize> {
        let text = self.text;
        let is_word = |byte: u8| byte.is_ascii_alphanumeric() || byte == b'_';
        let start = position + usize::from(!is_word(text[position]));
        if self.word.contains(&start) {
            return self.place;
        }
        let far = position + 16;
        let count = |from: usize, is_inside: fn(u8) -> bool| {
            let rest = &text[from..text.len().min(far)];
            from + rest.iter().position(|&byte| !is_inside(byte)).unwrap_or(rest.len())
        };
        let word = start..count(start, is_word);
        if word.is_empty() {
            return None;
        }
        let stop = count(word.end, |byte| matches!(byte, 9..=13 | 32));
        let byte = text.get(stop).map_or(END, |&byte| usize::from(byte));
        self.place = (stop < far).then_some(if stop > word.end { END + 1 } else { 0 } + byte);
        self.word = word;
        self.place
    }
}

impl Grid {
    #[inline(always)]
    pub(crate) fn place(&self, slot: usize, block: usize) -> usize {
        self.base + slot * self.blocks.len() + block - self.blocks.start
    }

    fn open(&self, filter: &Filter, word: usize) -> usize {
        self.base + filter.count * self.blocks.len() + word
    }
}

fn groups(masks: &Masks) -> u32 {
    let used = masks[0].iter().fold(0, |used, mask| used | mask);
    u8::BITS - used.leading_zeros()
}

fn only(masks: &Masks, set: ByteSet) -> Masks {
    let mut masks = *masks;
    for byte in set.inverted().members() {
        masks[0][usize::from(byte)] = 0;
    }
    masks
}

fn add(rows: &mut Rows, masks: &Masks, range: Range<u32>) {
    let kept = (1 << range.len()) - 1;
    for (row, masks) in rows.iter_mut().zip(masks) {
        for (row, &mask) in row.iter_mut().zip(masks) {
            *row |= (u64::from(mask) & kept) << range.start;
        }
    }
}

impl Filter {
    pub(crate) fn new(rules: usize) -> Self {
        Self {
            lanes: vec![None; rules],
            count: 0,
            seen: ByteSet::EMPTY,
            waiting: Vec::new(),
            volume: 0,
            later: Vec::new(),
            words: Vec::new(),
        }
    }

    pub(crate) fn add(&mut self, rule: usize, program: &Program, entry: usize, greedy: bool) {
        let (mut inner, at_start) = (program.openings.masks, program.openings.at_start.as_deref());
        let mut start = *at_start.unwrap_or(&inner);
        let (before, mut weight) = match program.anchor {
            Anchor::None => (ByteSet::ALL, 1),
            Anchor::Word => (ByteSet::WORDS.inverted(), 5),
            Anchor::Line(_) => (ByteSet::SEPARATORS, 9),
            Anchor::Text => (ByteSet::EMPTY, 1),
        };
        if let Anchor::None | Anchor::Word = program.anchor {
            for byte in program.starts.inverted().members().map(usize::from) {
                if inner[0][byte] | start[0][byte] != 0 {
                    (inner[0][byte], start[0][byte], weight) = (0, 0, weight.max(9));
                }
            }
        }
        let passes = match program.anchor {
            Anchor::None | Anchor::Text => [program.gap; 2],
            Anchor::Word => [program.gap, WORDS],
            Anchor::Line(table) => [table; 2],
        };
        let mut parts = vec![(before, inner, start)];
        if let Anchor::None = program.anchor {
            let [after_other, after_word] = program.doom;
            let most = after_other.into_iter().chain(after_word).flatten().max();
            if let Some(cost) = most.filter(|&cost| cost <= MOST_DOOMED) {
                weight = 9 + 8 * cost;
                let kept = |cost: Option<i64>, set: ByteSet| if cost.is_some() { ByteSet::EMPTY } else { set };
                parts = [ByteSet::WORDS.inverted(), ByteSet::WORDS]
                    .into_iter()
                    .enumerate()
                    .map(|(at, set)| {
                        let before = kept(after_other[at], ByteSet::WORDS.inverted()).union(kept(after_word[at], ByteSet::WORDS));
                        (before, only(&inner, set), only(&start, set))
                    })
                    .collect();
            }
        }
        let count: u32 = parts.iter().map(|(_, inner, start)| groups(inner).max(groups(start))).sum();
        if self.words.last().is_none_or(|word| word.used + count >= u64::BITS) {
            self.words.push(Word {
                before: [0; 256],
                inner: [[0; 257]; 3],
                start: [[0; 257]; 3],
                endings: None,
                guarded: 0,
                slots: [0; 64],
                used: 0,
            });
        }
        let index = self.words.len() - 1;
        let word = &mut self.words[index];
        let mask = ((1 << count) - 1) << word.used;
        word.slots[word.used as usize..(word.used + count) as usize].fill(self.count as u32);
        for (before, inner, start) in &parts {
            let count = groups(inner).max(groups(start));
            before.members().for_each(|byte| word.before[usize::from(byte)] |= ((1 << count) - 1) << word.used);
            let bits = word.used..word.used + count;
            add(&mut word.inner, inner, bits.clone());
            add(&mut word.start, start, bits.clone());
            word.used = bits.end;
        }
        self.lanes[rule] = Some(Lane {
            slot: self.count,
            entry,
            greedy,
            weight,
            passes,
            word_cost: 0,
            byte_cost: 0,
            is_byte: program.is_byte,
            is_whole: program.is_whole,
            word: index,
            mask,
        });
        self.count += 1;
        if !greedy && matches!(program.anchor, Anchor::None | Anchor::Word) {
            self.waiting.push(rule);
        }
    }

    pub(crate) fn whole(&self) -> Option<(usize, Lane)> {
        let lane = self.lanes.iter().position(|lane| lane.is_some_and(|lane| lane.is_whole)).filter(|_| self.count == 1)?;
        Some((lane, self.lanes[lane]?))
    }

    pub(crate) fn guard(&mut self, rule: usize, ending: &Ending) {
        let Some(lane) = &mut self.lanes[rule] else { return };
        (lane.word_cost, lane.byte_cost) = (ending.word_cost, ending.byte_cost);
        let word = &mut self.words[lane.word];
        word.guarded |= lane.mask;
        let endings = word.endings.get_or_insert_with(|| Box::new([u64::MAX; 2 * (END + 1)]));
        for (rows, marks) in endings.as_chunks_mut::<{ END + 1 }>().0.iter_mut().zip(ending.marks) {
            rows[END] &= !lane.mask;
            marks.inverted().members().for_each(|byte| rows[usize::from(byte)] &= !lane.mask);
        }
    }

    fn row(word: &Word, text: &[u8], position: usize, start: usize) -> u64 {
        let next = |offset: usize| text.get(position + offset).map_or(END, |&byte| usize::from(byte));
        let (rows, before) =
            if position == start { (&word.start, u64::MAX) } else { (&word.inner, word.before[usize::from(text[position - 1])]) };
        before & rows[0][next(0)] & rows[1][next(1)] & rows[2][next(2)]
    }

    #[inline(always)]
    pub(crate) fn admits(&self, lane: Lane, text: &[u8], position: usize, start: usize) -> bool {
        Self::row(&self.words[lane.word], text, position, start) & lane.mask != 0
    }

    #[inline(always)]
    pub(crate) fn is_open(&self, bits: &[u64], grid: &Grid, lane: &Lane) -> bool {
        bits[grid.open(self, lane.word)] & lane.mask != 0
    }

    pub(crate) fn size(&self, grid: &Grid) -> usize {
        grid.open(self, self.words.len())
    }

    pub(crate) fn later(&self, rule: usize) -> &[u64] {
        &self.later[rule * self.words.len()..][..self.words.len()]
    }

    pub(crate) fn order(&mut self) {
        let count = self.words.len();
        self.later.clear();
        self.later.resize((self.lanes.len() + 1) * count, 0);
        let mut later = vec![0; count];
        let all: Vec<u64> = self.words.iter().map(|word| (1u64 << word.used) - 1).collect();
        self.later[self.lanes.len() * count..].copy_from_slice(&all);
        for (rule, lane) in self.lanes.iter().enumerate().rev() {
            let Some(lane) = lane else { continue };
            later[lane.word] |= lane.mask;
            if lane.greedy {
                later.copy_from_slice(&all);
            }
            self.later[rule * count..][..count].copy_from_slice(&later);
        }
    }

    #[inline(always)]
    pub(crate) fn touch(&self, bits: &mut [u64], grid: &Grid, text: &[u8], position: usize, start: usize, later: &[u64]) {
        for (index, (word, later)) in self.words.iter().zip(later).enumerate() {
            let row = if *later == 0 { 0 } else { Self::row(word, text, position, start) & later };
            if row != 0 {
                self.add_mark(index, row, bits, grid, text, position);
            }
        }
    }

    #[inline(never)]
    fn add_mark(&self, index: usize, row: u64, bits: &mut [u64], grid: &Grid, text: &[u8], position: usize) {
        Self::mark(&self.words[index], row, &mut End { text, ..End::default() }, bits, grid.open(self, index), grid, position);
    }

    #[inline(always)]
    fn mark(word: &Word, mut row: u64, end: &mut End, bits: &mut [u64], open: usize, grid: &Grid, position: usize) {
        if row == 0 {
            return;
        }
        if let Some(endings) = &word.endings
            && row & word.guarded != 0
        {
            row &= end.find(position).map_or(u64::MAX, |end| endings[end]);
        }
        bits[open] |= row;
        while row != 0 {
            let slot = word.slots[row.trailing_zeros() as usize] as usize;
            bits[grid.place(slot, position / 64)] |= 1 << (position % 64);
            row &= row - 1;
        }
    }

    pub(crate) fn fill(&self, bits: &mut [u64], grid: &Grid, text: &[u8], range: Range<usize>) {
        let text = &text[..range.end];
        if range.len() > 3 {
            for (index, word) in self.words.iter().enumerate() {
                let (mut end, open) = (End { text, ..End::default() }, grid.open(self, index));
                let [first, second, third] = &word.inner;
                for (index, bytes) in text[range.clone()].windows(4).enumerate() {
                    let row = word.before[usize::from(bytes[0])]
                        & first[usize::from(bytes[1])]
                        & second[usize::from(bytes[2])]
                        & third[usize::from(bytes[3])];
                    Self::mark(word, row, &mut end, bits, open, grid, range.start + 1 + index);
                }
            }
        }
        for position in [range.start, range.end - 1, range.end.saturating_sub(2).max(range.start)] {
            self.touch(bits, grid, text, position, range.start, self.later(self.lanes.len()));
        }
    }
}
