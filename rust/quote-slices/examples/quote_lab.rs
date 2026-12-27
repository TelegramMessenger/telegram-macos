#![forbid(unsafe_code)]

use std::fs;
use std::hint::black_box;
use std::io::{self, BufRead, Write};
use std::path::Path;
use std::time::Instant;
use telegram_quote_slices::project_words;

fn invalid() -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, "invalid synthetic fixture")
}

fn frames(path: &Path) -> io::Result<Vec<Vec<u32>>> {
    let bytes = fs::read(path)?;
    let (words, tail) = bytes.as_chunks::<4>();
    if !tail.is_empty() {
        return Err(invalid());
    }
    let words = words
        .iter()
        .copied()
        .map(u32::from_le_bytes)
        .collect::<Vec<_>>();
    let (&count, mut remaining) = words.split_first().ok_or_else(invalid)?;
    if count as usize > remaining.len() {
        return Err(invalid());
    }
    let mut result = Vec::with_capacity(count as usize);
    for _ in 0..count {
        let (&length, rest) = remaining.split_first().ok_or_else(invalid)?;
        let (frame, rest) = rest.split_at_checked(length as usize).ok_or_else(invalid)?;
        result.push(frame.to_vec());
        remaining = rest;
    }
    if !remaining.is_empty() {
        return Err(invalid());
    }
    Ok(result)
}

fn project(input: &[u32], copies: bool) -> io::Result<Vec<u32>> {
    let call =
        |source| project_words(source).map_err(|error| io::Error::other(format!("{error:?}")));
    if copies {
        let input = black_box(input.to_vec());
        let output = call(&input)?;
        return Ok(black_box(output.clone()));
    }
    call(input)
}

fn compare(from: &Path, to: &Path, copies: bool) -> io::Result<()> {
    let fixtures = frames(from)?;
    let mut bytes = Vec::new();
    bytes.extend_from_slice(&(fixtures.len() as u32).to_le_bytes());
    for input in fixtures {
        let output = project(&input, copies)?;
        bytes.extend_from_slice(&(output.len() as u32).to_le_bytes());
        for word in output {
            bytes.extend_from_slice(&word.to_le_bytes());
        }
    }
    fs::write(to, bytes)
}

fn command(input: &mut impl BufRead, expected: &str) -> io::Result<()> {
    let mut line = String::new();
    input.read_line(&mut line)?;
    if line.trim_end() == expected {
        Ok(())
    } else {
        Err(invalid())
    }
}

fn emit(line: &str) -> io::Result<()> {
    let mut stdout = io::stdout().lock();
    writeln!(stdout, "{line}")?;
    stdout.flush()
}

fn bench(path: &Path, mode: &str, phase: &str, batches: usize, repeats: usize) -> io::Result<()> {
    if batches == 0 || repeats == 0 || batches > 10_000 {
        return Err(invalid());
    }
    let mut input = io::stdin().lock();
    command(&mut input, "start")?;
    let fixtures = frames(path)?;
    let [fixture] = fixtures.as_slice() else {
        return Err(invalid());
    };
    let copies = match mode {
        "projection" => false,
        "copies" => true,
        _ => return Err(invalid()),
    };
    if fixture.len() < 6 {
        return Err(invalid());
    }
    if phase == "timing" {
        for _ in 0..3 {
            black_box(project(fixture, copies)?);
        }
    }
    emit(&format!("ready,{},0,{},0", fixture[2], fixture.len()))?;
    command(&mut input, "go")?;
    if phase == "memory" {
        let result = project(fixture, copies)?;
        emit(&format!("finished,{}", result[0]))?;
        command(&mut input, "results")?;
        black_box(&result);
        return Ok(());
    }
    if phase != "timing" {
        return Err(invalid());
    }
    let mut elapsed = Vec::with_capacity(batches);
    let mut count = 0;
    for _ in 0..batches {
        let start = Instant::now();
        for _ in 0..repeats {
            let result = black_box(project(fixture, copies)?);
            count = result[0];
        }
        elapsed.push(start.elapsed().as_secs_f64() * 1000.0 / repeats as f64);
    }
    emit(&format!("finished,{count}"))?;
    command(&mut input, "results")?;
    for time in elapsed {
        emit(&format!("elapsed,{time}"))?;
    }
    Ok(())
}

fn main() -> io::Result<()> {
    let args = std::env::args().collect::<Vec<_>>();
    match args.as_slice() {
        [_, mode, input, output] if mode == "compare" || mode == "compare-copies" => compare(
            Path::new(input),
            Path::new(output),
            mode == "compare-copies",
        ),
        [_, kind, input, mode, phase, batches, repeats] if kind == "bench" => bench(
            Path::new(input),
            mode,
            phase,
            batches.parse().map_err(|_| invalid())?,
            repeats.parse().map_err(|_| invalid())?,
        ),
        _ => Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "compare INPUT OUTPUT or bench INPUT MODE PHASE BATCHES REPEATS",
        )),
    }
}
