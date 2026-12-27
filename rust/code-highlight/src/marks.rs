use std::ops::Range;

#[derive(Default)]
pub(crate) struct Marks(pub(crate) Vec<u64>);

fn bits(range: &Range<usize>, block: usize) -> u64 {
    let low = if block == range.start / 64 { u64::MAX << (range.start % 64) } else { u64::MAX };
    let high = if block == range.end / 64 { !(u64::MAX << (range.end % 64)) } else { u64::MAX };
    low & high
}

impl Marks {
    pub(crate) fn reset(&mut self, count: usize) {
        self.0.clear();
        self.0.resize(count / 64 + 1, 0);
    }

    pub(crate) fn contains(&self, position: usize) -> bool {
        self.0[position / 64] >> (position % 64) & 1 == 1
    }

    pub(crate) fn insert(&mut self, position: usize) {
        self.0[position / 64] |= 1 << (position % 64);
    }

    pub(crate) fn fill(&mut self, range: Range<usize>, value: bool) {
        let first = range.start / 64;
        for (index, word) in self.0[first..=range.end / 64].iter_mut().enumerate() {
            let bits = bits(&range, first + index);
            *word = if value { *word | bits } else { *word & !bits };
        }
    }

    pub(crate) fn count(&self, range: Range<usize>) -> usize {
        (range.start / 64..=range.end / 64).map(|block| (self.0[block] & bits(&range, block)).count_ones() as usize).sum()
    }

    pub(crate) fn next(&self, from: usize, end: usize) -> usize {
        if from >= end {
            return end;
        }
        let mut block = from / 64;
        let mut word = self.0[block] & u64::MAX << (from % 64);
        while word == 0 {
            block += 1;
            if block * 64 >= end {
                return end;
            }
            word = self.0[block];
        }
        end.min(block * 64 + word.trailing_zeros() as usize)
    }

    pub(crate) fn last(&self, position: usize) -> usize {
        let mut block = position / 64;
        let mut word = self.0[block] & u64::MAX >> (63 - position % 64);
        while word == 0 {
            block -= 1;
            word = self.0[block];
        }
        block * 64 + 63 - word.leading_zeros() as usize
    }
}
