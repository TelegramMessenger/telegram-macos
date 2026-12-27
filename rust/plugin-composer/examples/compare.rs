#[path = "../tests/common/mod.rs"]
mod common;
use std::time::Instant;
use telegram_plugin_composer::*;

fn main() {
    if let Some(size) = std::env::args().nth(1) {
        let n = size.parse::<usize>().unwrap();
        let runs = 288000 / n;
        let samples: Vec<_> = (0..n).map(|i| Rgb([(i % 32) as f64 / 255.; 3])).collect();
        let start = Instant::now();
        let mut total = 0;
        for i in 0..runs {
            let slot = Slot { text: Some(Rgb([(i % 255) as f64 / 255., 0., 0.])), ..Default::default() };
            total += (resolve(&slot, &samples).text.0[0] * 1000.) as usize;
        }
        println!("{} {total}", start.elapsed().as_nanos() as f64 / runs as f64);
    } else {
        for seed in 0..200000 {
            println!("{}", common::answer(seed))
        }
    }
}
