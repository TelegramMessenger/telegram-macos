#[path = "../tests/common/mod.rs"]
mod common;
use std::time::Instant;
use telegram_instant_page_theme::{Kind, reader};

#[inline(never)]
fn article(count: i32, scale: f64) -> f64 {
    let theme = reader::<common::Ink>(Kind::Sepia, true).scaled(scale, false);
    (0..count).map(|i| theme.heading(i % 6 + 1, false).size).sum()
}

fn main() {
    if let Some(size) = std::env::args().nth(1) {
        let n = size.parse::<i32>().unwrap();
        let runs = 240000 / n;
        let start = Instant::now();
        let sum: f64 = (0..runs).map(|i| article(n, f64::from(i % 7 + 4) / 6.)).sum();
        println!("{} {sum}", start.elapsed().as_nanos() as f64 / f64::from(runs));
    } else {
        for seed in 0..200000 {
            println!("{}", common::answer(seed))
        }
    }
}
