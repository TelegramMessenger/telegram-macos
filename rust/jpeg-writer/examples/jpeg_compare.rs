#[path = "../tests/cases/mod.rs"]
mod cases;
use std::fs::File;
use std::io::{self, BufWriter, Write};

fn main() -> io::Result<()> {
    if std::env::args_os().nth(1).as_deref() != Some(std::ffi::OsStr::new("corpus")) {
        return Err(io::Error::other("expected corpus"));
    }
    let mut inputs = BufWriter::new(File::create("pixels")?);
    let mut desc = BufWriter::new(File::create("cases")?);
    let mut results = BufWriter::new(File::create("rust.bin")?);
    for case in cases::corpus() {
        let pixels = case.pixels();
        let profile = case.profile();
        let custom = if matches!(case.mode, cases::Mode::Custom) { &profile[..] } else { &[] };
        writeln!(
            desc,
            "{} {} {} {} {} {}",
            case.width,
            case.height,
            case.quality,
            case.mode as u8,
            pixels.len(),
            custom.len()
        )?;
        inputs.write_all(&pixels)?;
        inputs.write_all(custom)?;
        let bytes = case.write(&pixels, &profile).unwrap_or_default();
        results.write_all(&(bytes.len() as u32).to_le_bytes())?;
        results.write_all(&bytes)?;
    }
    inputs.flush()?;
    desc.flush()?;
    results.flush()
}
