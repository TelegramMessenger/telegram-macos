#[path = "../tests/budget_cases/mod.rs"]
mod budget_cases;

use std::io::{BufRead, Write};
use std::time::Instant;

use budget_cases::Case;

fn main() {
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    for line in std::io::stdin().lock().lines() {
        let line = line.expect("case");
        if let Some(timed) = line.strip_prefix("T ") {
            let case = Case::parse(timed);
            let mut times: Vec<f64> = (0..101)
                .map(|_| {
                    let start = Instant::now();
                    std::hint::black_box(case.answer());
                    start.elapsed().as_secs_f64() * 1e6
                })
                .collect();
            times.sort_by(f64::total_cmp);
            let answer = case.answer();
            let outcome = answer.split(' ').next().unwrap_or_default();
            writeln!(out, "{:.1}:{outcome}", times[50]).expect("write");
        } else {
            writeln!(out, "{}", Case::parse(&line).answer()).expect("write");
        }
    }
}
