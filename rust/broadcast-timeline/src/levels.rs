use std::collections::VecDeque;

const OBSERVED_PARTS: usize = 10;
const SEEDS: [f64; 7] = [100_000.0, 300_000.0, 1_000_000.0, 3_300_000.0, 300_000.0, 1_000_000.0, 3_300_000.0];

#[derive(Clone, Debug)]
pub struct LevelBitrates {
    observed: [VecDeque<i64>; 7],
    bits_per_second: [f64; 7],
}

impl Default for LevelBitrates {
    fn default() -> Self {
        Self { observed: Default::default(), bits_per_second: SEEDS }
    }
}

impl LevelBitrates {
    pub fn observe(&mut self, level: usize, bytes: i64) -> bool {
        let Some(parts) = self.observed.get_mut(level) else { return false };
        if parts.len() == OBSERVED_PARTS {
            parts.pop_front();
        }
        parts.push_back(bytes);
        let total = parts.iter().fold(0_i64, |total, bytes| total.saturating_add(*bytes));
        self.bits_per_second[level] = 8.0 * total as f64 / parts.len() as f64;
        true
    }

    pub fn bits_per_second(&self) -> [f64; 7] {
        self.bits_per_second
    }
}
