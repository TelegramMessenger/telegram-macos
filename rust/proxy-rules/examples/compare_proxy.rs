use std::io::{BufRead, Write};
use std::time::Instant;

#[path = "../tests/answers/mod.rs"]
mod answers;

use answers::work;

fn main() -> std::io::Result<()> {
    let lines = std::io::stdin().lock().lines().collect::<std::io::Result<Vec<_>>>()?;
    let mut out = std::io::stdout().lock();
    if std::env::args().nth(1).as_deref() == Some("time") {
        for line in &lines {
            let answer = work(line);
            let mut best = f64::MAX;
            for _ in 0..7 {
                let start = Instant::now();
                for _ in 0..200 {
                    std::hint::black_box(std::hint::black_box(&answer)());
                }
                best = best.min(start.elapsed().as_secs_f64() * 1e6 / 200.0);
            }
            writeln!(out, "{best:.2}")?;
        }
        return Ok(());
    }
    for line in &lines {
        writeln!(out, "{}", work(line)())?;
    }
    Ok(())
}
