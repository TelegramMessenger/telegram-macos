#[path = "../tests/cases/mod.rs"]
mod cases;

use std::fs::File;
use std::io::{self, BufWriter, Write};

fn main() -> io::Result<()> {
    if std::env::args_os().nth(1).as_deref() != Some(std::ffi::OsStr::new("corpus")) {
        return Err(io::Error::other("expected corpus"));
    }
    let mut inputs = BufWriter::new(File::create("pixels")?);
    let mut description = BufWriter::new(File::create("cases")?);
    let mut output = BufWriter::new(File::create("rust.bin")?);
    for case in cases::corpus() {
        let pixels = case.pixels();
        writeln!(description, "{} {} {} {}", case.width, case.height, case.compressed as u8, pixels.len())?;
        inputs.write_all(&pixels)?;
        let bytes = case.write(&pixels).unwrap_or_default();
        output.write_all(&(bytes.len() as u32).to_le_bytes())?;
        output.write_all(&bytes)?;
    }
    inputs.flush()?;
    description.flush()?;
    output.flush()
}
