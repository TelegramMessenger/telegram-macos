use std::hash::{BuildHasher, Hasher, RandomState};

pub(crate) struct Marks(u64);

impl Marks {
    pub(crate) fn new() -> Self {
        Self(RandomState::new().hash_one(0))
    }
}

impl BuildHasher for Marks {
    type Hasher = Self;

    fn build_hasher(&self) -> Self {
        Self(self.0)
    }
}

impl Hasher for Marks {
    fn finish(&self) -> u64 {
        self.0
    }

    fn write(&mut self, bytes: &[u8]) {
        for &byte in bytes {
            self.write_u32(byte.into())
        }
    }

    fn write_u32(&mut self, mark: u32) {
        let product = u128::from(self.0 ^ u64::from(mark)) * 0x9e37_79b9_7f4a_7c15;
        self.0 = product as u64 ^ (product >> 64) as u64
    }
}

#[test]
fn marks_spread_evenly_and_every_table_has_its_own_seed() {
    assert_ne!(Marks::new().0, Marks::new().0);
    for seed in [0, 1, u64::MAX, 0x0123_4567_89ab_cdef] {
        for shift in [0, 8, 16] {
            let mut slots = vec![0; 1 << 14];
            for mark in 0..1u32 << 16 {
                slots[Marks(seed).hash_one(mark << shift) as usize % (1 << 14)] += 1
            }
            assert!(slots.iter().all(|&count| count < 32), "{seed} {shift}");
        }
    }
}
