use std::io::{BufRead, Write};
use std::time::Instant;
use telegram_drop_target::{Rect, Row, landing};

fn main() {
    let time = std::env::args().any(|argument| argument == "time");
    let mut out = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        let line = line.unwrap();
        let mut words = line.split(' ').map(|word| word.parse::<f64>().unwrap());
        let mut next = || words.next().unwrap();
        let horizontal = next() == 1.0;
        let hovered = next();
        let point = (next(), next());
        let rect = |next: &mut dyn FnMut() -> f64| Rect { x: next(), y: next(), width: next(), height: next() };
        let bounds = rect(&mut next);
        let count = next() as usize;
        let rows: Vec<Row> = (0..count)
            .map(|_| {
                let frame = rect(&mut next);
                let parts = next() as usize;
                Row { frame, parts: (0..parts).map(|_| rect(&mut next)).collect() }
            })
            .collect();
        let hovered = (hovered >= 0.0).then_some(hovered as usize);
        if time {
            let mut times: Vec<f64> = (0..15)
                .map(|_| {
                    let start = Instant::now();
                    for _ in 0..1000 {
                        std::hint::black_box(landing(std::hint::black_box(&rows), bounds, point, horizontal, hovered));
                    }
                    start.elapsed().as_secs_f64() * 1e3
                })
                .collect();
            times.sort_by(f64::total_cmp);
            writeln!(out, "{count} rows: {:.3} us", times[7]).unwrap();
            continue;
        }
        let Some(result) = landing(&rows, bounds, point, horizontal, hovered) else {
            writeln!(out, "refused").unwrap();
            continue;
        };
        let backdrops = result.backdrops.iter().flat_map(|r| [r.x, r.y, r.width, r.height]);
        for value in result.scales.iter().copied().chain(result.offsets.iter().copied()).chain(backdrops) {
            write!(out, "{:x} ", value.to_bits()).unwrap();
        }
        writeln!(out).unwrap();
    }
}
