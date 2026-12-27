use std::ops::{Range, RangeInclusive};

use telegram_chat_position::Px;

#[derive(Clone, Debug)]
pub struct PositionFuzzRng {
    pub state: u64,
}

impl PositionFuzzRng {
    pub fn new(seed: u64) -> Self {
        Self { state: seed.wrapping_mul(0x9E37_79B9_7F4A_7C15).wrapping_add(0x1234_5678) }
    }

    pub fn next(&mut self) -> u64 {
        self.state = self.state.wrapping_add(0x9E37_79B9_7F4A_7C15);
        let mut z = self.state;
        z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
        z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
        z ^ (z >> 31)
    }

    pub fn int_range(&mut self, r: Range<isize>) -> isize {
        if r.start >= r.end {
            return r.start;
        }
        let span = (r.end - r.start) as u64;
        r.start + (self.next() % span) as isize
    }

    pub fn int_closed(&mut self, r: RangeInclusive<isize>) -> isize {
        let lo = *r.start();
        let hi = *r.end();
        self.int_range(lo..(hi + 1))
    }

    pub fn usize_range(&mut self, r: Range<usize>) -> usize {
        if r.start >= r.end {
            return r.start;
        }
        let span = (r.end - r.start) as u64;
        r.start + (self.next() % span) as usize
    }

    pub fn usize_closed(&mut self, r: RangeInclusive<usize>) -> usize {
        let lo = *r.start();
        let hi = *r.end();
        self.usize_range(lo..(hi + 1))
    }

    pub fn px(&mut self, r: RangeInclusive<Px>) -> Px {
        let lo = *r.start();
        let hi = *r.end();
        let span = (hi as i128 - lo as i128 + 1) as u64;
        lo + (self.next() % span) as Px
    }

    pub fn unit(&mut self) -> f64 {
        ((self.next() >> 11) as f64) / ((1u64 << 53) as f64)
    }

    pub fn chance(&mut self, p: f64) -> bool {
        self.unit() < p
    }

    pub fn pick<T: Copy>(&mut self, a: &[T]) -> T {
        a[self.usize_range(0..a.len())]
    }
}
