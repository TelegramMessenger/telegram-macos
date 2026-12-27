#[path = "../tests/common/mod.rs"]
mod common;
use std::io::{self, Write};
use std::time::Instant;
use telegram_call_state::*;

fn main() {
    if std::env::args().len() > 1 {
        let states: Vec<_> = (0..8).map(|i| common::session(i, Reason::HungUp, 3)).collect();
        for count in [8, 1024] {
            let loops = 524288 / count;
            let mut times = [0.0; 11];
            let mut sum = 0;
            for time in &mut times {
                let start = Instant::now();
                for j in 0..loops {
                    for i in 0..count {
                        let s = step(
                            Some(states[(i + j) % 8]),
                            states[(i + j + 1) % 8],
                            Some(Connection::Connected),
                            false,
                        );
                        if s.is_over {
                            sum += 1;
                        }
                        if s.engine == Engine::Start {
                            sum += 2;
                        }
                    }
                }
                *time = start.elapsed().as_nanos() as f64 / loops as f64;
            }
            times.sort_by(f64::total_cmp);
            println!("{count} {} {sum}", times[5]);
        }
        return;
    }
    let mut out = io::BufWriter::new(io::stdout().lock());
    for i in 0..276480 {
        writeln!(out, "{}", common::answer(i)).unwrap();
    }
}
