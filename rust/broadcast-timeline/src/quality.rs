// Ported with the Swift from hls.js v1.7.3 (src/controller/abr-controller.ts, src/utils/ewma.ts,
// src/utils/ewma-bandwidth-estimator.ts), Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

use crate::Quality;

const KEEP_SHARE: f64 = 0.95;
const RAISE_SHARE: f64 = 0.7;
const ANSWER_HALF_LIFE: f64 = 9.0;
const FIRST_ANSWER_MS: f64 = 100.0;
const SHORTEST_ANSWER_MS: f64 = 5.0;
const LEAST_WEIGHT: f64 = 0.001;

#[derive(Clone, Copy, Debug)]
pub(crate) struct Choice {
    pub min: Quality,
    pub max: Quality,
    pub last: Option<Quality>,
}

impl Choice {
    fn floor(&self) -> Quality {
        self.min.min(self.max)
    }

    pub fn current(&self) -> Quality {
        self.last.unwrap_or(self.max).max(self.floor()).min(self.max)
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Room {
    pub estimate: f64,
    pub buffered: f64,
    pub answer: f64,
}
pub(crate) fn choose(channels: &[Choice], rates: [f64; 3], sound: f64, room: Room) -> Vec<Quality> {
    if channels.is_empty() {
        return Vec::new();
    }
    let rate = |quality: Quality| rates[quality as usize];
    let waits: &[f64] = if room.buffered > 0.0 { &[0.0, 1.0] } else { &[1.0] };
    for wait in waits {
        let mut levels: Vec<Quality> = channels.iter().map(|channel| channel.max).collect();
        loop {
            let raises =
                channels.iter().zip(&levels).any(|(channel, level)| *level > channel.last.unwrap_or(Quality::Full));
            let speed = if raises { RAISE_SHARE } else { KEEP_SHARE } * room.estimate;
            let bits = levels.iter().fold(sound, |bits, level| bits + rate(*level));
            let time = room.answer + bits / speed;
            if speed >= bits && (time <= room.answer || !time.is_finite() || time < room.buffered + wait) {
                return levels;
            }
            let lower = channels.iter().zip(&mut levels).find(|(channel, level)| **level > channel.floor());
            let Some((_, level)) = lower else { break };
            *level = if *level == Quality::Full { Quality::Medium } else { Quality::Thumbnail };
        }
    }
    let total = |levels: &[Quality]| levels.iter().fold(0.0, |bits, level| bits + rate(*level));
    let floors: Vec<Quality> = channels.iter().map(Choice::floor).collect();
    let current: Vec<Quality> = channels.iter().map(Choice::current).collect();
    if total(&floors) < total(&current) { floors } else { current }
}
#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct AnswerTime {
    sum: f64,
    weight: f64,
}

impl AnswerTime {
    fn share(weight: f64) -> f64 {
        (0.5_f64.ln() / ANSWER_HALF_LIFE).exp().powf(weight)
    }

    pub fn sample(&mut self, ms: f64) {
        let seconds = ms / 1000.0;
        let weight = 2.0_f64.sqrt() * (-(seconds * seconds) / 2.0).exp();
        let old = Self::share(weight);
        let ms = if ms >= SHORTEST_ANSWER_MS { ms } else { SHORTEST_ANSWER_MS };
        self.sum = ms * (1.0 - old) + old * self.sum;
        self.weight += weight;
    }

    pub fn ms(&self) -> f64 {
        if self.weight < LEAST_WEIGHT {
            return FIRST_ANSWER_MS;
        }
        let known = 1.0 - Self::share(self.weight);
        if known == 0.0 { self.sum } else { self.sum / known }
    }
}
