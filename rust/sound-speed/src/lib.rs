#![forbid(unsafe_code)]

mod gain;
mod place;
mod search;
mod stretch;

pub use gain::apply_gain;

use std::ops::RangeInclusive;
use stretch::Stretch;

pub const SAMPLE_RATES: RangeInclusive<usize> = 4_000..=192_000;
pub const SPEEDS: RangeInclusive<f64> = 0.2..=4.0;

const PLAIN: f64 = 0.0001;

#[derive(Clone, Debug)]
pub struct SoundSpeed(Channels);

#[derive(Clone, Debug)]
enum Channels {
    One(Stretch<1>),
    Two(Stretch<2>),
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub struct Progress {
    pub taken: usize,
    pub made: usize,
}

impl SoundSpeed {
    pub fn new(sample_rate: usize, channels: usize) -> Option<Self> {
        if !SAMPLE_RATES.contains(&sample_rate) {
            return None;
        }
        match channels {
            1 => Some(Self(Channels::One(Stretch::new(sample_rate)))),
            2 => Some(Self(Channels::Two(Stretch::new(sample_rate)))),
            _ => None,
        }
    }

    pub fn reset(&mut self) {
        match &mut self.0 {
            Channels::One(sound) => sound.reset(),
            Channels::Two(sound) => sound.reset(),
        }
    }

    pub fn input_len(&self, output_len: usize, speed: f64) -> usize {
        match &self.0 {
            Channels::One(sound) => sound.input_len(output_len, rate(speed)),
            Channels::Two(sound) => sound.input_len(output_len, rate(speed)),
        }
    }

    pub fn render(&mut self, input: &[u8], output: &mut [u8], speed: f64, gain: f32) -> Progress {
        let progress = match &mut self.0 {
            Channels::One(sound) => sound.render(input, output, rate(speed)),
            Channels::Two(sound) => sound.render(input, output, rate(speed)),
        };
        let (sound, silence) = output.split_at_mut(progress.made);
        apply_gain(sound, gain);
        silence.fill(0);
        progress
    }
}

fn rate(speed: f64) -> Option<f64> {
    let speed = if speed.is_finite() && speed > 0.0 { speed.clamp(*SPEEDS.start(), *SPEEDS.end()) } else { 1.0 };
    ((speed - 1.0).abs() >= PLAIN).then_some(speed)
}
