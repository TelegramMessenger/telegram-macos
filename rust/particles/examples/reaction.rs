use std::error::Error;
use std::fs;
use std::hint::black_box;
use std::io::{Write, stdout};
use std::time::Instant;

use telegram_particles::reaction::{Sample, sample, tracks};

fn words(sample: Sample) -> [u64; 5] {
    let [x, y] = sample.position;
    let [width, height] = sample.scale;
    [x, y, width, height, sample.opacity].map(|value| if value.is_nan() { f64::NAN } else { value }.to_bits())
}

fn main() -> Result<(), Box<dyn Error>> {
    let mut output = stdout().lock();
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["answers", path] => {
            for case in fs::read(path)?.as_chunks::<16>().0 {
                let copy = u64::from_le_bytes(case[..8].try_into()?) as usize;
                let frame = f64::from_bits(u64::from_le_bytes(case[8..].try_into()?));
                for word in words(sample(copy, frame).ok_or("no such copy")?) {
                    output.write_all(&word.to_le_bytes())?;
                }
            }
            for word in tracks().into_iter().flatten().flat_map(words) {
                output.write_all(&word.to_le_bytes())?;
            }
        }
        ["time"] => {
            let start = Instant::now();
            black_box(tracks());
            let first = start.elapsed().as_nanos() as f64 / 1000.0;
            let start = Instant::now();
            for _ in 0..200 {
                black_box(tracks());
            }
            let whole = start.elapsed().as_nanos() as f64 / 200_000.0;
            let start = Instant::now();
            for turn in 0..200_000 {
                black_box(sample(black_box(turn % 7), black_box(f64::from(turn as u32 % 910) / 10.0)));
            }
            let one = start.elapsed().as_nanos() as f64 / 200_000.0;
            writeln!(output, "{first} {whole} {one}")?;
        }
        _ => return Err("answers FILE or time".into()),
    }
    Ok(())
}
