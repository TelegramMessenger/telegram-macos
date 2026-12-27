//! Median time of one simulation.

use std::hint::black_box;
use std::time::Instant;

use telegram_rich_reveal::{Observation, Stream, simulate};

fn main() {
    for (title, seconds) in [("just begun", 0.5), ("after 5 s", 5.0), ("after 60 s", 60.0)] {
        let observations: Vec<_> = (0..(seconds * 4.0) as i64)
            .map(|index| Observation { time: index as f64 * 0.25, length: 40 * (index + 1) })
            .collect();
        let latest = observations.last().map_or(0, |last| last.length);
        let stream = Stream {
            start: 0.0,
            initial_count: 0,
            initial_length: 40,
            observations: &observations,
            finalized: Some(Observation { time: seconds, length: latest }),
            latest,
            no_animate: false,
        };
        let mut times: Vec<f64> = (0..9)
            .map(|_| {
                let start = Instant::now();
                for _ in 0..200 {
                    black_box(simulate(black_box(&stream), black_box(seconds)));
                }
                start.elapsed().as_secs_f64() * 1e6 / 200.0
            })
            .collect();
        times.sort_by(f64::total_cmp);
        let (samples, complete) = simulate(&stream, seconds).unwrap();
        println!("{title} {:.2} us {} {complete}", times[4], samples.len());
    }
}
