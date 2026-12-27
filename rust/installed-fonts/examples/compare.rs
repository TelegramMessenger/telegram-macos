#![forbid(unsafe_code)]
#[path = "../tests/common/mod.rs"]
mod common;
fn main() {
    if let Some(value) = std::env::args().nth(1) {
        let n: usize = value.parse().unwrap();
        let start = std::time::Instant::now();
        let mut sum = 0;
        for i in 0..20000 / n {
            sum += std::hint::black_box(common::answer(i as u64, Some(n))).iter().sum::<i64>();
        }
        println!("{n} {sum} {}", start.elapsed().as_secs_f64() * 1000.0 / (20000 / n) as f64);
    } else {
        for seed in 0..200000 {
            let [a, b, c, d, e, f] = common::answer(seed, None);
            println!("{seed} {a} {b} {c} {d} {e} {f}");
        }
    }
}
