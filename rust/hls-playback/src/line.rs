use crate::{
    Average, Level, Load, NetworkClass,
    abr::{Conditions, FIRST_BYTE, Progress},
    player::{Links, lock},
};

const HALF_LIFE: f64 = 9.0;
const MIN_WEIGHT: f64 = 0.001;
const MIN_FIRST_BYTE_MS: f64 = 5.0;
const DEFAULT_ESTIMATE: f64 = 500_000.0;
/// So short a sample still has a weight. hls.js takes 50 ms for every load, `Estimator` takes less for a small one.
const MIN_SAMPLE_MS: f64 = 50.0;
const PART_SECONDS: f64 = 1.0;

/// A picture of a broadcast that is on its way, one second long.
#[derive(Clone, Copy, Debug)]
pub struct Picture {
    pub level: usize,
    pub bottom: usize,
    pub top: usize,
    pub last_level: Option<usize>,
    /// Bits a second of every level.
    pub bandwidths: [i64; 3],
    pub bytes: i64,
    pub elapsed_ms: f64,
    pub starvation: f64,
}

/// The network as one live broadcast sees it: the speed that it shares with the videos, and how long its own parts wait
/// for their first byte.
#[derive(Debug)]
pub struct Line {
    links: Links,
    network: NetworkClass,
    first_byte: Average,
}

impl Line {
    pub fn new(links: Links) -> Self {
        let network = lock(&links).class("unknown");
        Self { links, network, first_byte: Average::new(HALF_LIFE) }
    }

    pub fn set_network(&mut self, name: &str) {
        self.network = lock(&self.links).class(name);
    }

    /// The bits a second, or nothing before anybody measured this kind of network.
    pub fn estimate(&self) -> Option<f64> {
        lock(&self.links).estimator(self.network).map(|estimator| estimator.estimate())
    }

    /// The seconds before the first byte of a part.
    pub fn first_byte(&self) -> f64 {
        self.first_byte_ms() / 1000.0
    }

    fn first_byte_ms(&self) -> f64 {
        if self.first_byte.weight() >= MIN_WEIGHT { self.first_byte.estimate() } else { FIRST_BYTE * 1000.0 }
    }

    pub fn begin(&self, now: f64) -> Load {
        lock(&self.links).begin(self.network, now)
    }

    /// The seconds of the network that the part pays for.
    pub fn end(&self, load: Load, now: f64) -> f64 {
        lock(&self.links).end(load, now)
    }

    pub fn cancel(&self, load: Load, now: f64) {
        lock(&self.links).cancel(load, now);
    }

    /// An answer without a part that nothing else delayed. It is so short that all of it was the wait for its first byte.
    pub fn answered(&mut self, milliseconds: f64) {
        let seconds = milliseconds / 1000.0;
        let weight = 2.0_f64.sqrt() * (-(seconds * seconds) / 2.0).exp();
        self.first_byte.sample(weight, milliseconds.max(MIN_FIRST_BYTE_MS));
    }

    /// The parts of a second arrived. `seconds` is what they paid for. If they found the network idle, they also waited
    /// for their first byte.
    pub fn sample(&self, bytes: i64, seconds: f64, was_idle: bool, now: f64) {
        let paid = seconds * 1000.0;
        let waited = if was_idle { paid.min(self.first_byte_ms()) } else { 0.0 };
        let duration = (paid - waited).max(MIN_SAMPLE_MS);
        lock(&self.links).sample(self.network, duration, bytes, DEFAULT_ESTIMATE, now);
    }

    /// The level that should take the place of a picture, because the buffer runs out before it arrives. The shared speed
    /// goes down with it.
    pub fn give_up(&self, picture: &Picture, now: f64) -> Option<usize> {
        let mut links = lock(&self.links);
        let levels = picture.bandwidths.map(|bandwidth| Level { key: 0, height: 0, bandwidth });
        let conditions = Conditions {
            levels: &levels,
            durations: &[Some(PART_SECONDS); 3],
            errors: &[0; 3],
            bottom: picture.bottom,
            top: picture.top,
            last_level: picture.last_level,
            last_duration: Some(PART_SECONDS),
            starvation: picture.starvation,
            first_byte: self.first_byte(),
            playlist_seconds: 0.0,
        };
        let load = Progress {
            level: picture.level,
            duration: PART_SECONDS,
            expected_bytes: picture.bytes,
            loaded_bytes: 0,
            elapsed_ms: picture.elapsed_ms,
            playback_rate: 1.0,
        };
        let abandon = conditions.abandon(&load, links.estimator(self.network)?)?;
        let level = abandon.level.max(picture.bottom).min(picture.top);
        (level < picture.level).then(|| {
            links.replace(self.network, abandon.estimator, now);
            level
        })
    }
}
