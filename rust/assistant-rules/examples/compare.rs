#[path = "../tests/common/mod.rs"]
mod common;
use std::{hint::black_box, time::Instant};
use telegram_assistant_rules::{Part, transcript};

fn main() {
    if let Some(size) = std::env::args().nth(1) {
        let n = size.parse::<usize>().unwrap();
        let input: Vec<_> =
            (0..n).map(|i| ((i * 37 % n) as f64, format!("Speaker {}", i % 3), "Can you hear me?")).collect();
        let start = Instant::now();
        let mut total = 0;
        for _ in 0..20000 / n {
            let parts: Vec<_> = black_box(&input)
                .iter()
                .map(|(start, speaker, text)| Part {
                    start: *start,
                    speaker: Some(speaker.clone()),
                    text: (*text).into(),
                })
                .collect();
            total += black_box(transcript(&parts).unwrap()).len();
        }
        println!("{} {total}", start.elapsed().as_nanos() as f64 / (20000 / n) as f64);
    } else {
        for seed in 0..200000 {
            println!("{}", common::answer(seed))
        }
    }
}
