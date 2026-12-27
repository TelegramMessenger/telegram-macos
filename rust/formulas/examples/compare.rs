#[path = "../tests/corpus/mod.rs"]
mod corpus;
#[path = "../tests/layout/drawing.rs"]
mod drawing;
#[path = "../tests/layout/shapes.rs"]
mod shapes;
#[path = "../tests/tree/mod.rs"]
mod tree;

use std::fs;
use std::hint::black_box;
use std::time::Instant;

use telegram_formulas::{Mode, read, render};

fn unpacked(data: &[u8]) -> Vec<&str> {
    let mut rest = data;
    let mut cases = Vec::new();
    while let Some((length, more)) = rest.split_first_chunk() {
        let (case, more) = more.split_at(u32::from_le_bytes(*length) as usize);
        cases.push(std::str::from_utf8(case).unwrap());
        rest = more;
    }
    cases
}

fn pack(output: &mut Vec<u8>, bytes: &[u8]) {
    output.extend((bytes.len() as u32).to_le_bytes());
    output.extend(bytes);
}

fn nanoseconds(body: impl Fn()) -> u64 {
    let measured = |rounds: u32| {
        let start = Instant::now();
        for _ in 0..rounds {
            body();
        }
        start.elapsed()
    };
    let mut rounds = 1;
    while measured(rounds).as_millis() < 20 {
        rounds *= 2;
    }
    let mut samples = [(); 11].map(|()| measured(rounds));
    samples.sort();
    (samples[5].as_nanos() / u128::from(rounds)) as u64
}

fn main() {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    let arguments: Vec<&str> = arguments.iter().map(String::as_str).collect();
    let mut output = Vec::new();
    match arguments[..] {
        ["recorded", _] => corpus::recorded().iter().for_each(|case| pack(&mut output, case.as_bytes())),
        ["laid-out", _] => shapes::laid_out().iter().for_each(|case| pack(&mut output, case.as_bytes())),
        ["random", seed, count, _] => {
            let mut generator = corpus::Generator::new(seed.parse().unwrap());
            generator.random(count.parse().unwrap()).iter().for_each(|case| pack(&mut output, case.as_bytes()));
        }
        [mode, input, _, ..] => {
            let font = drawing::font();
            for case in unpacked(&fs::read(input).unwrap()) {
                match mode {
                    "hash" => output.extend(corpus::fingerprint(&tree::reading(case)).to_le_bytes()),
                    "dump" => pack(&mut output, &tree::reading(case)),
                    "time" => output.extend(nanoseconds(|| drop(black_box(read(black_box(case))))).to_le_bytes()),
                    "layout-hash" => output.extend(corpus::fingerprint(&drawing::layout(&font, case)).to_le_bytes()),
                    "layout-dump" => pack(&mut output, &drawing::layout(&font, case)),
                    "layout-time" => output.extend(
                        nanoseconds(|| drop(black_box(render(black_box(case), &font, 20.0, Mode::Display, &[]))))
                            .to_le_bytes(),
                    ),
                    _ => panic!("unknown mode {mode}"),
                }
            }
        }
        _ => {
            panic!(
                "recorded <out> | laid-out <out> | random <seed> <count> <out> | [layout-]hash, dump or time <in> <out>"
            )
        }
    }
    let place = if arguments[0] == "random" { 3 } else { arguments.len().min(3) - 1 };
    fs::write(arguments[place], output).unwrap();
}
