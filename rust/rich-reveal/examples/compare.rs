//! Reads streams, one in a line, and writes what is shown of each, for compare.py.
//!
//! A line: start, now, initial count, initial length, latest, no animation, the finalized
//! `time:length` or `-`, observations `time:length` separated by `,`. Times are the bits of doubles.

use std::io::{BufRead, Write};

use telegram_rich_reveal::{Observation, Stream, simulate};

fn time(bits: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(bits, 16).unwrap())
}

fn observation(word: &str) -> Observation {
    let (at, length) = word.split_once(':').unwrap();
    Observation { time: time(at), length: length.parse().unwrap() }
}

pub fn answer(line: &str) -> String {
    let words: Vec<_> = line.split(' ').collect();
    let observations: Vec<_> = words[7].split(',').filter(|word| !word.is_empty()).map(observation).collect();
    let stream = Stream {
        start: time(words[0]),
        initial_count: words[2].parse().unwrap(),
        initial_length: words[3].parse().unwrap(),
        observations: &observations,
        finalized: (words[6] != "-").then(|| observation(words[6])),
        latest: words[4].parse().unwrap(),
        no_animate: words[5] == "1",
    };
    let (samples, complete) = simulate(&stream, time(words[1])).unwrap_or_default();
    let samples: Vec<_> = samples.iter().map(|key| format!("{:x}:{}", key.time.to_bits(), key.count)).collect();
    format!("{} {}", u8::from(complete), samples.join(","))
}

fn main() -> std::io::Result<()> {
    let mut output = std::io::stdout().lock();
    for line in std::io::stdin().lock().lines() {
        writeln!(output, "{}", answer(&line?))?;
    }
    Ok(())
}
