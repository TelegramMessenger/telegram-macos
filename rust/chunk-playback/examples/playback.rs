#![forbid(unsafe_code)]

use std::fmt::Write as _;
use std::hint::black_box;
use std::io::Read as _;
use std::time::Instant;
use telegram_chunk_playback::{Part, Selection, for_seek, order, playable_buffer, playback_parts, should_buffer};

fn number(word: &str) -> f64 {
    f64::from_bits(u64::from_str_radix(word, 16).expect("bits"))
}

fn option(word: &str) -> Option<f64> {
    (word != "-").then(|| number(word))
}

fn bits(value: f64) -> String {
    let value = if value.is_nan() { f64::NAN.to_bits() } else { value.to_bits() };
    format!("{value:016x}")
}

fn write_selection(out: &mut String, value: &Selection) {
    let playing = u8::from(value.is_playing);
    let _ = write!(out, " {playing} {} {} {}", bits(value.valid_from), bits(value.valid_until), value.parts.len());
    let _ = write!(out, " {}", value.end.map_or("-".to_string(), bits));
    for part in &value.parts {
        let clipped = part.clipped_start.map_or("-".to_string(), bits);
        let _ = write!(out, " {},{clipped}", part.index);
    }
}

fn answer(line: &str, out: &mut String) {
    let mut words = line.split(' ');
    let mut next = || words.next().expect("word");
    let playing = next() == "1";
    let first = number(next());
    let second = number(next());
    let target = number(next());
    let duration = number(next());
    let minimum = number(next());
    let started = next() == "1";
    let not_before = option(next());
    let now = number(next());
    let mut list = || {
        let count: usize = next().parse().expect("count");
        (0..count)
            .map(|_| {
                let mut fields = next().split(',');
                let mut field = || fields.next().expect("field");
                Part { start: number(field()), clipped_start: option(field()), end: number(field()) }
            })
            .collect::<Vec<Part>>()
    };
    let parts = list();
    let later = list();
    match order(&parts) {
        None => out.push_str("refused"),
        Some(order) => {
            let _ = write!(out, "{}", order.len());
            for index in order {
                let _ = write!(out, " {index}");
            }
        }
    }
    let one = playback_parts(&parts, first, playing, None);
    write_selection(out, &one);
    let two = playback_parts(&later, second, playing, Some(&one));
    write_selection(out, &two);
    write_selection(out, &for_seek(two, target, duration));
    let buffer = playable_buffer(&later, second);
    let end = buffer.end.map_or("-".to_string(), bits);
    let wait = should_buffer(buffer.duration, minimum, started, not_before, || now);
    let _ = write!(out, " {} {end} {}", bits(buffer.duration), u8::from(wait));
    out.push('\n');
}

fn bench(count: usize, rounds: usize) {
    let parts: Vec<Part> =
        (0..count).map(|index| Part { start: index as f64, clipped_start: None, end: index as f64 + 1.0 }).collect();
    let start = Instant::now();
    let mut total = 0.0;
    for round in 0..rounds {
        let timestamp = black_box((round % count) as f64 + 0.25);
        total += playback_parts(&parts, timestamp, true, None).parts.len() as f64;
        total += playable_buffer(&parts, timestamp).duration;
    }
    println!("{:.3} {total:.2}", start.elapsed().as_secs_f64() * 1000.0);
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() == 2 {
        return bench(args[0].parse().expect("parts"), args[1].parse().expect("rounds"));
    }
    let mut input = String::new();
    std::io::stdin().read_to_string(&mut input).expect("input");
    let mut out = String::new();
    for line in input.lines() {
        answer(line, &mut out);
    }
    print!("{out}");
}
