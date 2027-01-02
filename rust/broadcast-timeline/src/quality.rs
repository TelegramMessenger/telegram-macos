// Ported with the Swift from hls.js v1.7.3 (src/controller/abr-controller.ts), Copyright (c) Dailymotion and hls.js
// contributors, Apache License 2.0.

use crate::Quality;

const KEEP_SHARE: f64 = 0.95;
const RAISE_SHARE: f64 = 0.7;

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
