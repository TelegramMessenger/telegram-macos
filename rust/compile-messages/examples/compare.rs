#[path = "../tests/common/mod.rs"]
mod common;
use std::{hint::black_box, io, time::Instant};
use telegram_compile_messages::*;

fn bench() {
    for (size, n) in [(1024, 5000), (524288, 100)] {
        let source = vec![97; size];
        let req = Request {
            profile: Profile::Screen,
            trust: Trust::App,
            source_id: Some("main.loom"),
            modules: Some(vec![(
                Import { path: "lib", importer: Some("main.loom") },
                Module::Source { id: "lib", text: "Text(1)" },
            )]),
            ..common::request(&source)
        };
        let bytes = req.encode().unwrap();
        let mut times = [0.0; 9];
        let mut total = 0;
        for time in &mut times {
            let start = Instant::now();
            for _ in 0..n {
                let request = Request::decode(black_box(&bytes)).unwrap();
                total += black_box(request.encode().unwrap()).len();
            }
            *time = start.elapsed().as_nanos() as f64 / f64::from(n);
        }
        times.sort_by(f64::total_cmp);
        println!("Rust {size} {} ns {total}", times[4]);
    }
}

fn main() {
    if std::env::args().nth(1).as_deref() == Some("bench") {
        return bench();
    }
    let mut count = 0;
    let mut differences = 0;
    for line in io::stdin().lines() {
        let line = line.unwrap();
        count += 1;
        if !common::agrees(&line) {
            differences += 1;
            if differences <= 5 {
                eprintln!("{count}: {line}");
            }
        }
    }
    println!("{count} cases, {differences} differences");
    assert!(count >= 200000 && differences == 0);
}
