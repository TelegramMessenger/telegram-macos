#[path = "../tests/cases/mod.rs"]
mod cases;

use cases::Case;
use std::error::Error;
use std::fs::File;
use std::io::{BufWriter, Write};
use std::time::Instant;
use telegram_webp_writer::{ColorSpace, encode};

fn describe(case: &Case, length: usize, out: &mut impl Write) -> std::io::Result<()> {
    writeln!(out, "{} {} {} {} {length}", case.width, case.height, case.quality, u8::from(case.p3))
}

fn corpus() -> Result<(), Box<dyn Error>> {
    let mut inputs = BufWriter::new(File::create("pixels")?);
    let mut lines = BufWriter::new(File::create("cases")?);
    let mut results = BufWriter::new(File::create("rust.bin")?);
    for case in cases::corpus() {
        let pixels = case.pixels();
        describe(&case, pixels.len(), &mut lines)?;
        inputs.write_all(&pixels)?;
        let space = if case.p3 { ColorSpace::DisplayP3 } else { ColorSpace::Srgb };
        let bytes = encode(case.width, case.height, &pixels, space, case.quality).unwrap_or_default();
        results.write_all(&(bytes.len() as u32).to_le_bytes())?;
        results.write_all(&bytes)?;
    }
    inputs.flush()?;
    lines.flush()?;
    results.flush()?;
    Ok(())
}

fn picture(side: i64, alpha: u8) -> Result<(), Box<dyn Error>> {
    let case = Case::new(side, side, 90., 16 + alpha);
    let pixels = case.pixels();
    describe(&case, pixels.len(), &mut File::create("cases")?)?;
    std::fs::write("pixels", pixels)?;
    Ok(())
}

fn time() -> Result<(), Box<dyn Error>> {
    let line = std::fs::read_to_string("cases")?;
    let fields: Vec<&str> = line.split_whitespace().collect();
    let (width, height, quality) = (fields[0].parse()?, fields[1].parse()?, fields[2].parse()?);
    let pixels = std::fs::read("pixels")?;
    let start = Instant::now();
    let file = encode(width, height, &pixels, ColorSpace::Srgb, quality).ok_or("refused")?;
    println!("{} {}", start.elapsed().as_nanos(), file.len());
    Ok(())
}

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["corpus"] => corpus(),
        ["picture", side, alpha] => picture(side.parse()?, alpha.parse()?),
        ["time"] => time(),
        _ => Err("corpus, picture SIDE ALPHA or time".into()),
    }
}
