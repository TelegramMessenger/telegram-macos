#![forbid(unsafe_code)]

use std::{env, fs, hint::black_box, time::Instant};
use telegram_sticker_colors::{MAXIMUM_JSON_SIZE, Options, prepare_lottie_input};

fn main() {
    let args: Vec<_> = env::args().collect();
    let data = fs::read(&args[1]).unwrap();
    let copies: usize = args[2].parse().unwrap();
    let options = match args[3].as_str() {
        "fixed" => Options { color: Some([0.25, 0.5, 1.0]), ..Options::default() },
        "palette" => Options { fitz_modifier: Some(2), maximum_output_size: MAXIMUM_JSON_SIZE, color: None },
        _ => panic!("expected: colors_speed FILE COPIES fixed|palette"),
    };
    let mut times = [0; 10];
    let mut count = 0;
    for time in &mut times {
        let start = Instant::now();
        for _ in 0..copies {
            let result = prepare_lottie_input(black_box(&data), options, |_, _| None).unwrap();
            count += black_box(result).len();
        }
        *time = start.elapsed().as_nanos();
    }
    times[1..].sort_unstable();
    println!("{} {count}", times[5]);
}
