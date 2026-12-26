#![allow(dead_code)]

use std::f64::consts::PI;
use telegram_sound_speed::{Progress, SoundSpeed};

const FULL: f64 = 32_767.0;

pub struct Dice(u64);

impl Dice {
    pub fn new(seed: u64) -> Self {
        Self(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1)
    }

    fn bits(&mut self) -> u64 {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        self.0.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    fn below(&mut self, limit: usize) -> usize {
        ((self.bits() >> 33) as usize) % limit
    }

    fn between(&mut self, low: f64, high: f64) -> f64 {
        low + (high - low) * ((self.bits() >> 11) as f64 / (1u64 << 53) as f64)
    }

    fn of<Value: Copy>(&mut self, values: &[Value]) -> Value {
        values[self.below(values.len())]
    }
}

pub enum Step {
    Reset,
    Render { bytes: usize, speed: f64, gain: f32 },
}

pub struct Case {
    pub sample_rate: usize,
    pub channels: usize,
    pub sound: Vec<u8>,
    pub steps: Vec<Step>,
}

const SAMPLE_RATES: [usize; 24] = [
    44_100, 44_100, 44_100, 44_100, 48_000, 48_000, 48_000, 4_000, 6_401, 8_000, 11_025, 12_000, 16_000, 19_199,
    19_200, 22_050, 24_000, 32_000, 38_400, 64_000, 88_200, 96_000, 176_400, 192_000,
];
const SPEEDS: [f64; 34] = [
    0.5,
    0.5,
    1.5,
    1.5,
    1.5,
    2.0,
    2.0,
    2.0,
    1.0,
    1.0,
    1.2,
    1.7,
    0.75,
    1.25,
    0.2,
    4.0,
    2.5,
    3.0,
    0.999_9,
    0.999_900_1,
    1.000_1,
    1.000_099,
    0.199_999,
    4.000_001,
    0.0,
    -0.0,
    -1.5,
    1e-310,
    1e-9,
    12.0,
    1e300,
    f64::INFINITY,
    f64::NEG_INFINITY,
    f64::NAN,
];
const GAINS: [f32; 24] = [
    1.0,
    1.0,
    1.0,
    1.0,
    1.0,
    0.5,
    0.5,
    0.25,
    2.0,
    4.0,
    4.000_001,
    100.0,
    0.999_999_94,
    1.000_000_1,
    0.0,
    -0.0,
    -1.0,
    1e-6,
    1e-40,
    0.333_333_34,
    3.999_999_8,
    f32::INFINITY,
    f32::NEG_INFINITY,
    f32::NAN,
];

struct Resonator {
    feed: [f64; 3],
    past: [f64; 2],
}

impl Resonator {
    fn tune(&mut self, frequency: f64, width: f64, sample_rate: f64) {
        let radius = (1.0 - PI * width / sample_rate).max(0.0);
        let turn = (2.0 * PI * frequency / sample_rate).min(PI);
        let square = turn * turn;
        let cosine = 1.0 - square / 2.0 * (1.0 - square / 12.0 * (1.0 - square / 30.0 * (1.0 - square / 56.0)));
        let feed = 2.0 * radius * cosine.max(-1.0);
        self.feed = [1.0 - feed + radius * radius, feed, -radius * radius];
    }

    fn step(&mut self, value: f64) -> f64 {
        let next = self.feed[0] * value + self.feed[1] * self.past[0] + self.feed[2] * self.past[1];
        self.past = [next, self.past[0]];
        next
    }
}

pub fn speech(dice: &mut Dice, sample_rate: usize, frames: usize) -> Vec<i16> {
    let hertz = sample_rate as f64;
    let mut formants: [Resonator; 3] = std::array::from_fn(|_| Resonator { feed: [0.0; 3], past: [0.0; 2] });
    let mut sound = Vec::with_capacity(frames);
    let mut phase = 0.0;
    while sound.len() < frames {
        let (voice, breath, seconds) = match dice.below(10) {
            0..=5 => (dice.between(0.5, 1.0), 0.01, dice.between(0.09, 0.32)),
            6..=7 => (0.0, dice.between(0.05, 0.25), dice.between(0.04, 0.14)),
            _ => (0.0, 0.0006, dice.between(0.08, 0.6)),
        };
        let centers = [dice.between(280.0, 850.0), dice.between(900.0, 2300.0), dice.between(2400.0, 3100.0)];
        for ((formant, center), width) in formants.iter_mut().zip(centers).zip([70.0, 100.0, 140.0]) {
            formant.tune(center, width, hertz);
        }
        let (from, to) = (dice.between(90.0, 230.0), dice.between(90.0, 230.0));
        let count = (seconds * hertz) as usize;
        for index in 0..count.min(frames - sound.len()) {
            let part = index as f64 / count as f64;
            let edge = (part.min(1.0 - part) * 8.0).min(1.0);
            phase += (from + (to - from) * part) / hertz;
            phase -= phase.floor();
            let rest = 1.0 - (phase / 0.2 - 1.0) * (phase / 0.2 - 1.0);
            let pulse = if phase < 0.4 { rest * rest } else { -0.25 * (1.0 - phase) };
            let noise = dice.between(-1.0, 1.0);
            let value = edge * voice * pulse + edge.max(0.05) * breath * noise;
            let sum = formants[0].step(value) + 0.5 * formants[1].step(value) + 0.25 * formants[2].step(value);
            sound.push(((sum + 0.3 * breath * noise) * 8000.0).clamp(-FULL, FULL) as i16);
        }
    }
    sound
}

fn noise(dice: &mut Dice, level: usize) -> i16 {
    (dice.below(2 * level + 1) as i32 - level as i32).clamp(-32_768, 32_767) as i16
}

fn wave(dice: &mut Dice, sample_rate: usize, frames: usize) -> Vec<i16> {
    let full = [i16::MIN, i16::MAX];
    match dice.below(12) {
        0..=2 => speech(dice, sample_rate, frames),
        3 => (0..frames).map(|_| dice.bits() as i16).collect(),
        4 => {
            let level = dice.of(&[1, 1, 2, 3, 40, 300]);
            (0..frames).map(|_| noise(dice, level)).collect()
        }
        5 => {
            let period = 1 + dice.below(700);
            (0..frames).map(|index| full[index / period % 2]).collect()
        }
        6 => {
            let level = dice.of(&[0, 1, -1, 2, 77, 4_097, i16::MIN, i16::MAX]);
            vec![level; frames]
        }
        7 => {
            let rare = 1 + dice.below(3_000);
            (0..frames).map(|_| if dice.below(rare) == 0 { noise(dice, 32_768) } else { 0 }).collect()
        }
        8 => {
            let (period, level) = (2 + dice.below(900), dice.of(&[3, 500, 32_768]));
            let pattern: Vec<i16> = (0..period).map(|_| noise(dice, level)).collect();
            (0..frames).map(|index| pattern[index % period]).collect()
        }
        9 => {
            let (step, bend) = (dice.below(1 << 12) as u32, dice.below(3) as u32);
            (0..frames as u32).map(|index| (index.wrapping_mul(step + bend * index / 64) >> 2) as i16).collect()
        }
        10 => {
            let (period, level) = (20.0 + dice.between(0.0, 2_000.0), dice.between(1.0, FULL));
            (0..frames)
                .map(|index| {
                    let turn = index as f64 / period;
                    let half = 4.0 * (turn - turn.floor()) - 2.0;
                    (level * half * (2.0 - half.abs())).clamp(-FULL, FULL) as i16
                })
                .collect()
        }
        _ => {
            let mut sound = speech(dice, sample_rate, frames);
            for _ in 0..dice.below(6) {
                let from = dice.below(frames + 1);
                let to = (from + dice.below(4_000)).min(frames);
                let level = dice.of(&[0, 0, i16::MIN, i16::MAX, 5]);
                sound[from..to].fill(level);
            }
            sound
        }
    }
}

fn recording(dice: &mut Dice, sample_rate: usize, channels: usize) -> Vec<u8> {
    let longest = dice.of(&[0, 1, 60, 2_000, 9_000, 30_000, 30_000, 30_000]);
    let frames = dice.below(longest + 1);
    let left = wave(dice, sample_rate, frames);
    let right = match dice.below(6) {
        0..=2 => left.clone(),
        3 => wave(dice, sample_rate, frames),
        4 => vec![0; frames],
        _ => left.iter().map(|sample| sample.saturating_neg()).collect(),
    };
    let samples = left.iter().zip(&right).flat_map(|(left, right)| [*left, *right].into_iter().take(channels));
    let mut bytes: Vec<u8> = samples.flat_map(i16::to_le_bytes).collect();
    bytes.truncate(bytes.len() - dice.of(&[0, 0, 0, 1, 2, 3]).min(bytes.len()));
    bytes
}

fn case(dice: &mut Dice) -> Case {
    let sample_rate = if dice.below(8) == 0 { 4_000 + dice.below(188_001) } else { dice.of(&SAMPLE_RATES) };
    let channels = dice.of(&[2, 2, 2, 1]);
    let frame = 2 * channels;
    let sound = recording(dice, sample_rate, channels);
    let usual = (sample_rate / 50).max(256) * frame;
    let largest = dice.of(&[40, 1_000, 8 * usual]);
    let (mut speed, mut gain) = (dice.of(&SPEEDS[..18]), dice.of(&GAINS[..10]));
    let restless = dice.of(&[4, 10, 100]);
    let mut steps = Vec::new();
    let mut room = 12 * usual;
    while room > 0 && steps.len() < 60 {
        if dice.below(restless) == 0 {
            speed = match dice.below(5) {
                0 => dice.between(0.15, 4.2),
                1 => dice.between(0.999_8, 1.000_2),
                2 => f64::from_bits(dice.bits()),
                _ => dice.of(&SPEEDS),
            };
        }
        if dice.below(restless) == 0 {
            gain = match dice.below(4) {
                0 => dice.between(0.0, 4.5) as f32,
                1 => f32::from_bits(dice.bits() as u32),
                _ => dice.of(&GAINS),
            };
        }
        if dice.below(4 * restless) == 0 {
            steps.push(Step::Reset);
        }
        let bytes = match dice.below(8) {
            0..=4 => usual,
            5 => dice.below(largest / frame + 1) * frame,
            6 => dice.below(largest + 1),
            _ => dice.below(5 * frame),
        };
        steps.push(Step::Render { bytes, speed, gain });
        room = room.saturating_sub(bytes.max(1));
    }
    Case { sample_rate, channels, sound, steps }
}

pub fn cases(seed: u64, count: usize) -> impl Iterator<Item = Case> {
    let mut dice = Dice::new(seed);
    fixtures().into_iter().chain(std::iter::from_fn(move || Some(case(&mut dice)))).take(count)
}

fn fixtures() -> [Case; 4] {
    let play = |bytes, speed, gain| Step::Render { bytes, speed, gain };
    let encode = |samples: &[i16]| samples.iter().copied().flat_map(i16::to_le_bytes).collect();
    [
        Case {
            sample_rate: 44_100,
            channels: 1,
            sound: encode(&[0, 1, -1, 20_000, -20_000, 32767, -32768]),
            steps: vec![play(0, 1.0, 1.0), play(5, 1.0, 0.5), play(11, 1.0, 2.0)],
        },
        Case {
            sample_rate: 4_000,
            channels: 1,
            sound: (0..180i16).flat_map(|sample| ((sample % 23 - 11) * 2_700).to_le_bytes()).collect(),
            steps: vec![play(3, 0.5, 1.0), play(79, 0.5, 1.0), play(81, 1.5, 1.0), play(11, 1.0, 0.5)],
        },
        Case {
            sample_rate: 48_000,
            channels: 2,
            sound: vec![0x80, 0xff, 0x34, 0x7f, 0xdc],
            steps: vec![play(3, f64::NAN, 1.0), play(9, f64::INFINITY, 1.0), Step::Reset, play(7, 0.0, 1.0)],
        },
        Case {
            sample_rate: 4_000,
            channels: 2,
            sound: (0..384i16).flat_map(|sample| ((sample % 19 - 9) * 3_000).to_le_bytes()).collect(),
            steps: vec![play(173, 1.5, 1.0), Step::Reset, play(13, 1.0, 1.0), play(13, 1.0, f32::NAN)],
        },
    ]
}

impl Case {
    pub fn bytes(&self) -> Vec<u8> {
        let number = |value: usize| (value as u32).to_le_bytes();
        let mut bytes = [number(self.sample_rate), number(self.channels), number(self.sound.len())].concat();
        bytes.extend_from_slice(&self.sound);
        bytes.extend(number(self.steps.len()));
        for step in &self.steps {
            let (count, speed, gain) = match step {
                Step::Reset => (u32::MAX as usize, 0.0, 0.0),
                Step::Render { bytes, speed, gain } => (*bytes, *speed, *gain),
            };
            bytes.extend(number(count));
            bytes.extend(speed.to_bits().to_le_bytes());
            bytes.extend(gain.to_bits().to_le_bytes());
        }
        bytes
    }

    pub fn answer(&self) -> Vec<u8> {
        let mut sound_speed = SoundSpeed::new(self.sample_rate, self.channels).expect("a sound of the player");
        let mut rest = &self.sound[..];
        let mut answer = Vec::new();
        let frame = 2 * self.channels;
        for step in &self.steps {
            match *step {
                Step::Reset => sound_speed.reset(),
                Step::Render { bytes, speed, gain } => {
                    let wanted = sound_speed.input_len(bytes, speed);
                    let mut input = rest.split_off(..wanted.min(rest.len())).unwrap_or_default().to_vec();
                    input.resize(wanted, 0);
                    let from = answer.len();
                    answer.resize(from + bytes, 0xAA);
                    let progress = sound_speed.render(&input, &mut answer[from..], speed, gain);
                    assert_eq!(progress, Progress { taken: wanted, made: bytes / frame * frame });
                    answer.extend((wanted as u32).to_le_bytes());
                }
            }
        }
        answer
    }
}

pub fn fingerprint(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf2_9ce4_8422_2325, |hash, byte| (hash ^ u64::from(*byte)).wrapping_mul(0x100_0000_01b3))
}
