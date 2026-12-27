use std::iter;

use super::{Burst, Confirmation, Effect, Input};

const ODD_SIDES: [f64; 16] = [
    0.0,
    -0.0,
    -1.0,
    0.999_999,
    1.0,
    1.000_001,
    25.0,
    200.0,
    65_535.5,
    65_536.0,
    65_536.000_1,
    1e300,
    f64::INFINITY,
    f64::NEG_INFINITY,
    f64::NAN,
    5e-324,
];
const ODD_TIMES: [f64; 14] = [
    0.0,
    -0.0,
    -1.0,
    1e-9,
    5e-324,
    0.05,
    0.1,
    0.100_000_1,
    3.0,
    10.0,
    1e300,
    f64::INFINITY,
    f64::NEG_INFINITY,
    f64::NAN,
];
const ODD_NUMBERS: [f64; 13] =
    [0.0, -0.0, -1.0, 1e-9, 5e-324, 46.0, 65_536.0, 1e19, 1e300, f64::INFINITY, f64::NEG_INFINITY, f64::NAN, -1e35];

struct Random(u64);

impl Random {
    fn bits(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9e37_79b9_7f4a_7c15);
        let mixed = (self.0 ^ (self.0 >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
        let mixed = (mixed ^ (mixed >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
        mixed ^ (mixed >> 31)
    }

    fn below(&mut self, limit: usize) -> usize {
        (((self.bits() >> 32) * limit as u64) >> 32) as usize
    }

    fn between(&mut self, low: f64, high: f64) -> f64 {
        low + (high - low) * ((self.bits() >> 11) as f64 / (1u64 << 53) as f64)
    }

    fn of<T: Copy>(&mut self, values: &[T]) -> T {
        values[self.below(values.len())]
    }

    fn once_in(&mut self, times: usize) -> bool {
        self.below(times) == 0
    }

    fn pace(&mut self) -> f64 {
        match self.below(8) {
            0..=2 => 1.0 / 60.0,
            3 => 1.0 / 120.0,
            4 => 1.0 / 144.0,
            5 => 1.0 / 30.0,
            6 => 1.0 / 240.0,
            _ => self.between(0.001, 0.11),
        }
    }

    fn side(&mut self) -> f64 {
        match self.below(12) {
            0 => self.of(&ODD_SIDES),
            1 => self.between(1.0, 30.0),
            2 => self.between(4000.0, 65_536.0),
            3..=5 => self.between(200.0, 2600.0).round(),
            _ => self.between(200.0, 2600.0),
        }
    }
}

pub struct BurstCase {
    pub effect: Effect,
    pub size: [f64; 2],
    pub stars: bool,
    pub reduce_motion: bool,
    pub seed: u64,
    pub steps: Vec<(f64, bool)>,
}

impl BurstCase {
    fn new(random: &mut Random) -> Self {
        let effect = if random.once_in(4) { Effect::Strike } else { Effect::Confetti };
        let size = [random.side(), random.side()];
        let (stars, reduce_motion) = (random.once_in(3), random.once_in(12));
        let seed = if random.once_in(20) { random.of(&[0, 1, u64::MAX, 1 << 63]) } else { random.bits() };
        let (pace, is_uneven, is_odd) = (random.pace(), random.once_in(3), random.once_in(5));
        let reduced_from = if random.once_in(6) { random.below(200) } else { usize::MAX };
        let steps = (0..1 + random.below(400))
            .map(|step| {
                let mut duration = pace;
                if is_uneven {
                    duration *= random.between(0.4, 3.0);
                }
                if is_odd && random.once_in(12) {
                    duration = random.of(&ODD_TIMES);
                }
                (duration, step >= reduced_from && !random.once_in(9))
            })
            .collect();
        Self { effect, size, stars, reduce_motion, seed, steps }
    }

    pub fn answer(&self) -> Vec<u32> {
        let mut words = Vec::new();
        let mut burst = Burst::new(self.effect, self.size, self.stars, self.reduce_motion, self.seed);
        put_burst(&mut words, &burst, false);
        for (duration, reduce_motion) in &self.steps {
            let is_over = burst.advance(*duration, *reduce_motion);
            put_burst(&mut words, &burst, is_over);
        }
        words
    }
}

fn inputs(random: &mut Random) -> Vec<Input> {
    let mut size = [random.between(120.0, 700.0), random.between(20.0, 80.0)];
    if random.once_in(3) {
        size = size.map(f64::round);
    }
    let (mut progress, mut goal) = (random.between(0.0, 1.0), random.between(0.0, 1.0));
    let (speed, delta) = (random.between(0.002, 0.2), random.pace());
    let (is_uneven, is_odd) = (random.once_in(3), random.once_in(6));
    let (mut emitting, mut reduced_motion) = (!random.once_in(5), random.once_in(12));
    let longest = if random.once_in(15) { 400 } else { 40 };
    let mut inputs = Vec::new();
    for _ in 0..1 + random.below(longest) {
        if (progress - goal).abs() <= speed {
            progress = goal;
            goal = if random.once_in(4) { random.of(&[0.0, 1.0]) } else { random.between(0.0, 1.0) };
        } else {
            progress += if goal > progress { speed } else { -speed };
        }
        if random.once_in(20) {
            size = [random.between(40.0, 900.0), random.between(1.0, 120.0)];
        }
        emitting ^= random.once_in(25);
        reduced_motion ^= random.once_in(40);
        let mut input = Input { size, progress, steps: 1, delta, reduced_motion, emitting };
        if is_uneven {
            input.delta *= random.between(0.0, 4.0);
            input.steps = random.of(&[0, 1, 1, 1, 2, 3, 100]);
        }
        if is_odd && random.once_in(8) {
            match random.below(6) {
                0 => input.size[0] = random.of(&ODD_NUMBERS),
                1 => input.size[1] = random.of(&ODD_NUMBERS),
                2 => input.progress = random.of(&ODD_NUMBERS),
                3 => input.steps = random.of(&[i64::MIN, -1, 0, i64::MAX, 1 << 40]),
                4 => input.delta = random.of(&ODD_NUMBERS),
                _ => input.size = [0.0; 2],
            }
        }
        inputs.push(input);
    }
    inputs
}

pub fn bursts() -> impl Iterator<Item = BurstCase> {
    let mut random = Random(1);
    iter::repeat_with(move || BurstCase::new(&mut random))
}

pub fn holds() -> impl Iterator<Item = Vec<Input>> {
    let mut random = Random(2);
    iter::repeat_with(move || inputs(&mut random))
}

pub fn answer(inputs: &[Input]) -> Vec<u32> {
    let mut words = Vec::new();
    let mut held = Confirmation::new();
    for input in inputs {
        held.advance(input);
        put_frame(&mut words, &held);
    }
    words
}

fn put(words: &mut Vec<u32>, value: f32) {
    words.push(if value.is_nan() { f32::NAN } else { value }.to_bits());
}

fn put_wide(words: &mut Vec<u32>, value: f64) {
    let bits = if value.is_nan() { f64::NAN } else { value }.to_bits();
    words.extend([bits as u32, (bits >> 32) as u32]);
}

fn put_burst(words: &mut Vec<u32>, burst: &Burst, is_over: bool) {
    let pieces = burst.pieces();
    words.extend([is_over.into(), burst.is_hidden().into(), pieces.sprite.len() as u32]);
    put_wide(words, burst.first_step().unwrap_or(-1.0));
    for (index, sprite) in pieces.sprite.iter().enumerate() {
        words.push((*sprite).into());
        for values in [pieces.width, pieces.height, pieces.x, pieces.y, pieces.scale] {
            put_wide(words, values[index]);
        }
        for values in [pieces.mass, pieces.spin, pieces.velocity_x, pieces.velocity_y, pieces.rotation, pieces.opacity]
        {
            put(words, values[index]);
        }
    }
}

fn put_frame(words: &mut Vec<u32>, held: &Confirmation) {
    held.states().iter().flatten().for_each(|value| put(words, *value));
    let count = words.len();
    words.push(0);
    for (place, sprite) in held.sprites().iter().enumerate() {
        if sprite[3] > 0.0 {
            words.push(place as u32);
            sprite[..5].iter().for_each(|value| put(words, *value));
            words[count] += 1;
        } else {
            assert_eq!(*sprite, [0.0; 8]);
        }
        assert_eq!(sprite[5..], [0.0; 3]);
    }
}
