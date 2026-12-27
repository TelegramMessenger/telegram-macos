#![forbid(unsafe_code)]

use std::{hint::black_box, time::Instant};
use telegram_phone_numbers::PhoneNumber;

const RUNS: usize = 101;
const SAMPLES: usize = 697;

fn measure(name: &str, texts: &[&str], answer: impl Fn(&PhoneNumber) -> usize) {
    let mut length = 0;
    let mut times = [0; RUNS];
    for time in &mut times {
        let start = Instant::now();
        length = texts.iter().filter_map(|text| PhoneNumber::new(black_box(text))).map(|number| answer(&number)).sum();
        *time = start.elapsed().as_nanos();
    }
    let first = times[0];
    times.sort_unstable();
    println!("{name}: {} texts, median {} ns, first {first} ns, {length} bytes", texts.len(), times[RUNS / 2]);
}

fn main() {
    let lines = include_str!("../tests/swift.txt").lines().take(SAMPLES);
    let samples: Vec<_> = lines.filter_map(|line| line.split('\t').next()).collect();
    let international = |number: &PhoneNumber| number.international().len();
    let region = |number: &PhoneNumber| number.region_code().map_or(0, str::len);
    measure("first number", &samples[..1], international);
    measure("samples of all countries", &samples, international);
    measure("regions of all countries", &samples, region);
    measure("one country", &["+7 707 123 45 67"; 1_000], international);
    measure("regions of +1", &["+1 787 555 0143"; 1_000], region);
    measure("extensions", &["1 (415) 555-2671 ext. 55"; 1_000], international);
}
