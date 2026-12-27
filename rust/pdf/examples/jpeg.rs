use std::cell::Cell;
use std::io::{self, BufRead, Write};
use std::time::Instant;
use telegram_pdf::{budget::Budget, jpeg::decode};

fn main() -> io::Result<()> {
    if let Some(path) = std::env::args_os().nth(1) {
        let bytes = std::fs::read(path)?;
        let mut budget = Budget::new(1 << 31, &|| false);
        let start = Instant::now();
        let image = decode(&bytes, None, &mut budget).ok_or(io::ErrorKind::InvalidData)?;
        let elapsed = start.elapsed().as_nanos();
        println!(
            "{} {} {} {}",
            elapsed,
            image.samples.len(),
            budget.left(),
            image.samples.iter().map(|&x| x as u64).sum::<u64>()
        );
    } else {
        let mut output = io::BufWriter::new(io::stdout().lock());
        for line in io::stdin().lock().lines() {
            let line = line?;
            let mut parts = line.split(' ');
            let transform = parts.next().and_then(|s| s.parse().ok());
            let limit: usize = parts.next().and_then(|s| s.parse().ok()).ok_or(io::ErrorKind::InvalidData)?;
            let stop: usize = parts.next().and_then(|s| s.parse().ok()).ok_or(io::ErrorKind::InvalidData)?;
            let hex = parts.next().ok_or(io::ErrorKind::InvalidData)?;
            let mut bytes = Vec::with_capacity(hex.len() / 2);
            for part in hex.as_bytes().as_chunks::<2>().0 {
                let value = std::str::from_utf8(part)
                    .ok()
                    .and_then(|s| u8::from_str_radix(s, 16).ok())
                    .ok_or(io::ErrorKind::InvalidData)?;
                bytes.push(value);
            }
            let looks = Cell::new(0);
            let cancelled = || {
                looks.set(looks.get() + 1);
                looks.get() == stop
            };
            let mut budget = Budget::new(limit, &cancelled);
            let image = decode(&bytes, transform, &mut budget);
            write!(output, "{} {} {} ", looks.get(), budget.left(), budget.data())?;
            if let Some(picture) = image {
                write!(output, "{} {} {} ", picture.width, picture.height, picture.components)?;
                for byte in picture.samples {
                    write!(output, "{byte:02x}")?
                }
                writeln!(output)?;
            } else {
                writeln!(output, "-")?
            }
        }
    }
    Ok(())
}
