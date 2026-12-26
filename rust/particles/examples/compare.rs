#[path = "../tests/support/mod.rs"]
mod support;

use std::error::Error;
use std::fs;
use std::hint::black_box;
use std::io::{Write, stdout};
use std::time::Instant;

use telegram_particles::{Burst, Confirmation, Effect, Input};

fn write_cases(path: &str, bursts: usize, holds: usize) -> Result<(), Box<dyn Error>> {
    let (mut words, mut steps, mut frames): (Vec<u64>, _, _) = (Vec::new(), 0, 0);
    for case in support::bursts().take(bursts) {
        let [width, height] = case.size.map(f64::to_bits);
        words.extend([0, u64::from(case.effect == Effect::Strike), width, height]);
        words.extend([case.stars.into(), case.reduce_motion.into(), case.seed, case.steps.len() as u64]);
        words.extend(case.steps.iter().flat_map(|(duration, reduced)| [duration.to_bits(), (*reduced).into()]));
        steps += case.steps.len();
    }
    for inputs in support::holds().take(holds) {
        words.extend([1, inputs.len() as u64]);
        for input in &inputs {
            words.extend([input.size[0], input.size[1], input.progress, input.delta].map(f64::to_bits));
            words.extend([input.steps as u64, input.reduced_motion.into(), input.emitting.into()]);
        }
        frames += inputs.len();
    }
    fs::write(path, words.iter().flat_map(|word| word.to_le_bytes()).collect::<Vec<_>>())?;
    println!("{bursts} bursts with {steps} steps, {holds} held buttons with {frames} frames");
    Ok(())
}

fn write_answers(bursts: usize, holds: usize) -> Result<(), Box<dyn Error>> {
    let mut output = stdout().lock();
    let bursts = support::bursts().take(bursts).map(|case| case.answer());
    for words in bursts.chain(support::holds().take(holds).map(|inputs| support::answer(&inputs))) {
        let mut bytes = (words.len() as u32).to_le_bytes().to_vec();
        bytes.extend(words.iter().flat_map(|word| word.to_le_bytes()));
        output.write_all(&bytes)?;
    }
    output.flush()?;
    Ok(())
}

fn time(what: &str, count: usize, rounds: u32) {
    let mut frames = 0;
    let start = Instant::now();
    for _ in 0..rounds {
        if what == "hold" {
            let mut held = Confirmation::new();
            for index in 0..count {
                let progress = (index as f64 / 120.0).min(1.0);
                let (size, emitting) = (black_box([330.0, 46.0]), index < 120);
                held.advance(&Input { size, progress, steps: 1, delta: 1.0 / 60.0, reduced_motion: false, emitting });
                black_box(held.sprites());
                frames += 1;
            }
        } else {
            let effect = if what == "strike" { Effect::Strike } else { Effect::Confetti };
            let mut bursts: Vec<Burst> = (42..)
                .take(count)
                .map(|seed| Burst::new(effect, black_box([1280.0, 800.0]), false, false, seed))
                .collect();
            let mut is_over = false;
            while !is_over {
                is_over = true;
                for burst in &mut bursts {
                    is_over &= burst.advance(1.0 / 60.0, false);
                }
                frames += 1;
            }
            black_box(&bursts);
        }
    }
    let spent = start.elapsed().as_nanos() as f64;
    println!("{} {}", spent / f64::from(frames), spent / f64::from(rounds));
}

fn main() -> Result<(), Box<dyn Error>> {
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["cases", path, bursts, holds] => write_cases(path, bursts.parse()?, holds.parse()?),
        ["answers", bursts, holds] => write_answers(bursts.parse()?, holds.parse()?),
        ["time", what, count, rounds] => {
            time(what, count.parse()?, rounds.parse()?);
            Ok(())
        }
        _ => Err("cases FILE BURSTS HOLDS, answers BURSTS HOLDS or time WHAT COUNT ROUNDS".into()),
    }
}
