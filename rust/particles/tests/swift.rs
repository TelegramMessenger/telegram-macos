#[path = "../src/burst.rs"]
mod burst;
#[path = "../src/confirmation.rs"]
mod confirmation;
#[path = "../src/grains.rs"]
mod grains;
mod support;

use burst::{Burst, Effect};
use confirmation::{Confirmation, Input};

mod math {
    use std::f64::consts::TAU;

    fn wave(turns: f64) -> f64 {
        let turn = turns - (turns + 0.5).floor();
        let arc = 8.0 * turn * (1.0 - 2.0 * turn.abs());
        arc * (0.775 + 0.225 * arc.abs())
    }

    pub fn sin(x: f32) -> f32 {
        wave(f64::from(x) / TAU) as f32
    }

    pub fn cos(x: f32) -> f32 {
        wave(f64::from(x) / TAU + 0.25) as f32
    }

    pub fn sin_cos(x: f32) -> (f32, f32) {
        (sin(x), cos(x))
    }

    pub fn sin_cos_at_run_time(x: f64) -> (f64, f64) {
        (wave(x / TAU), wave(x / TAU + 0.25))
    }

    pub fn exp(x: f32) -> f32 {
        1.0 / (1.0 - x + x * x / 2.0)
    }

    pub fn atan(x: f32) -> f32 {
        1.5 * x / (1.0 + x)
    }

    pub fn pow(x: f32, y: f32) -> f32 {
        1.0 + (x - 1.0) * y
    }
}

fn hash(words: &[u32]) -> String {
    let start = 0xcbf2_9ce4_8422_2325_u64;
    format!("{:x}", words.iter().fold(start, |hash, word| (hash ^ u64::from(*word)).wrapping_mul(0x100_0000_01b3)))
}

fn compare(kind: &str, answers: impl Iterator<Item = Vec<u32>>) {
    let recorded = include_str!("swift.txt").lines().filter_map(|line| line.strip_prefix(kind));
    let (mut count, mut wrong) = (0, Vec::new());
    for (index, (expected, words)) in recorded.zip(answers).enumerate() {
        count += 1;
        if hash(&words) != expected {
            wrong.push(index);
        }
    }
    assert!(count > 0 && wrong.is_empty(), "{kind}{wrong:?} of {count}");
}

#[test]
fn bursts_give_the_recorded_answers_of_swift() {
    compare("burst ", support::bursts().map(|case| case.answer()));
}

#[test]
fn held_buttons_give_the_recorded_answers_of_swift() {
    compare("hold ", support::holds().map(|inputs| support::answer(&inputs)));
}
