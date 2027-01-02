#![forbid(unsafe_code)]

use std::collections::BTreeSet;
use std::ops::Range;
use telegram_draft_marks::{Kind, Mark, Priority, normalize};

struct Dice(u64);

impl Dice {
    fn roll(&mut self, sides: usize) -> usize {
        self.0 = self.0.wrapping_mul(6_364_136_223_846_793_005).wrapping_add(1_442_695_040_888_963_407);
        (self.0 >> 33) as usize % sides
    }

    fn range(&mut self, length: usize) -> Range<usize> {
        let lower = self.roll(length);
        lower..lower + 1 + self.roll(length - lower)
    }
}

fn mark(kind: Kind, range: &Range<usize>, payload: usize) -> Mark {
    Mark { kind, start: range.start as isize, end: range.end as isize, payload }
}

#[test]
fn the_last_value_of_a_letter_wins() {
    let kinds = [Kind::Url, Kind::Mention, Kind::Date, Kind::Pre];
    for seed in 1..=400 {
        let mut dice = Dice(seed);
        let mut marks = Vec::new();
        let length = 4 + dice.roll(40);
        let mut letters = vec![vec![None; length]; kinds.len()];
        for _ in 0..dice.roll(16) {
            let kind = dice.roll(kinds.len());
            let range = dice.range(length);
            let value = dice.roll(4);
            marks.push(mark(kinds[kind], &range, value));
            letters[kind][range].fill(Some(value));
        }
        let mut result = vec![vec![None; length]; kinds.len()];
        for mark in normalize(&marks, length, Priority::Input, |a, b| a == b) {
            let kind = kinds.iter().position(|&kind| kind == mark.kind).unwrap();
            for letter in &mut result[kind][mark.start as usize..mark.end as usize] {
                assert!(letter.is_none_or(|value| value == mark.payload), "seed {seed}");
                *letter = Some(mark.payload);
            }
        }
        assert_eq!(result, letters, "seed {seed}");
    }
}

#[test]
fn code_in_a_line_stays_outside_of_code_blocks() {
    for seed in 1..=400 {
        let mut dice = Dice(seed);
        let mut marks = Vec::new();
        let length = 4 + dice.roll(40);
        let mut code = BTreeSet::new();
        let mut blocks = BTreeSet::new();
        for _ in 0..dice.roll(16) {
            let range = dice.range(length);
            if dice.roll(2) == 0 {
                marks.push(mark(Kind::Code, &range, 0));
                code.extend(range);
            } else {
                marks.push(mark(Kind::Pre, &range, dice.roll(3)));
                blocks.extend(range);
            }
        }
        let pieces: Vec<_> = normalize(&marks, length, Priority::Input, |a, b| a == b)
            .iter()
            .filter(|mark| mark.kind == Kind::Code)
            .map(|mark| mark.start as usize..mark.end as usize)
            .collect();
        let found: BTreeSet<_> = pieces.iter().cloned().flatten().collect();
        assert_eq!(found, &code - &blocks, "seed {seed}");
        assert!(pieces.windows(2).all(|pair| pair[0].end < pair[1].start), "seed {seed}");
    }
}
