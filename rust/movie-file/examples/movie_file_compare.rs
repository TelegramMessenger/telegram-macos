#[path = "../tests/cases/mod.rs"]
mod cases;

use std::env;
use std::io::{self, BufWriter, Write};

fn main() -> io::Result<()> {
    let args: Vec<String> = env::args().collect();
    let stdout = io::stdout();
    let mut out = BufWriter::new(stdout.lock());
    if args.get(1).map(String::as_str) == Some("--detail") {
        let case = args.get(2).map(String::as_str).unwrap_or("");
        if let Some((kind, id)) = case.split_once(':') {
            let seed: u64 = id.parse().unwrap_or(0);
            match kind {
                "format" => cases::run_format_case(seed, true, &mut out)?,
                "boxes" => cases::run_boxes_case(seed, true, &mut out)?,
                "timeline" => cases::run_timeline_case(seed, true, &mut out)?,
                "movie" => cases::run_movie_case(seed, true, &mut out)?,
                _ => {}
            }
        }
        return out.flush();
    }
    let movie_count: u64 = args.get(1).and_then(|s| s.parse().ok()).unwrap_or(516);
    for seed in 0..25u64 {
        cases::run_format_case(seed, false, &mut out)?;
    }
    for seed in 0..10u64 {
        cases::run_boxes_case(seed, false, &mut out)?;
    }
    for seed in 0..2000u64 {
        cases::run_timeline_case(seed, false, &mut out)?;
    }
    for seed in 0..movie_count {
        cases::run_movie_case(seed, false, &mut out)?;
    }
    out.flush()
}
