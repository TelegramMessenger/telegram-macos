use std::collections::VecDeque;

const OBSERVED_PARTS: usize = 10;
const VIDEO_SEEDS: [f64; 3] = [300_000.0, 1_000_000.0, 3_300_000.0];
const AUDIO_SEED: f64 = 100_000.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum Quality {
    Thumbnail,
    Medium,
    Full,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BitrateKey {
    Audio,
    Video(Quality),
    Unified(Quality),
}

impl BitrateKey {
    pub fn index(self) -> usize {
        match self {
            Self::Audio => 0,
            Self::Video(quality) => 1 + quality as usize,
            Self::Unified(quality) => 4 + quality as usize,
        }
    }

    fn seed(self) -> f64 {
        match self {
            Self::Audio => AUDIO_SEED,
            Self::Video(quality) | Self::Unified(quality) => VIDEO_SEEDS[quality as usize],
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LevelBitrates {
    observed: [VecDeque<i64>; 7],
}

impl LevelBitrates {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn observe(&mut self, key: BitrateKey, bytes: i64) {
        let parts = &mut self.observed[key.index()];
        if parts.len() == OBSERVED_PARTS {
            parts.pop_front();
        }
        parts.push_back(bytes);
    }

    pub fn bits_per_second(&self, key: BitrateKey) -> f64 {
        let parts = &self.observed[key.index()];
        if parts.is_empty() {
            return key.seed();
        }
        let total = parts.iter().fold(0_i64, |total, bytes| total.saturating_add(*bytes));
        8.0 * total as f64 / parts.len() as f64
    }

    pub fn by_quality(&self, video: bool) -> [f64; 3] {
        let key = if video { BitrateKey::Video } else { BitrateKey::Unified };
        [Quality::Thumbnail, Quality::Medium, Quality::Full].map(|quality| self.bits_per_second(key(quality)))
    }
}
