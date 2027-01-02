#![forbid(unsafe_code)]

use std::collections::BTreeSet;
use std::ops::Range;
use telegram_draft_format::{Command, Kind, Mark, format};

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
fn a_style_is_removed_only_when_every_letter_has_it() {
    for seed in 1..=400 {
        let mut dice = Dice(seed);
        let mut marks = Vec::new();
        let length = 2 + dice.roll(12);
        let mut bold = BTreeSet::new();
        let mut emoji = BTreeSet::new();
        for id in 0..dice.roll(7) {
            let range = dice.range(length);
            if dice.roll(3) == 0 {
                marks.push(mark(Kind::Animated, &range, id));
                emoji.extend(range);
            } else {
                marks.push(mark(Kind::Bold, &range, 0));
                bold.extend(range);
            }
        }
        let range = dice.range(length);
        let selection = range.start as isize..range.end as isize;
        let result = format(&"a".repeat(length), &marks, selection, Command::Toggle(Kind::Bold));
        let selected: BTreeSet<_> = range.collect();
        let letters = &selected - &emoji;
        let removes = (if letters.is_empty() { &selected } else { &letters }).is_subset(&bold);
        let found: BTreeSet<_> = result
            .marks
            .iter()
            .filter(|mark| mark.kind == Kind::Bold)
            .flat_map(|mark| mark.start as usize..mark.end as usize)
            .collect();
        assert_eq!(found, if removes { &bold - &selected } else { &bold | &selected }, "seed {seed}");
    }
}
