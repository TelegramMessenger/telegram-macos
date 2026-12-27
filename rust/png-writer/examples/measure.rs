use std::error::Error;
use std::time::Instant;
use telegram_png_writer::{encode, encode_with_workers};

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    let [description, input, output, rest @ ..] = args.as_slice() else {
        return Err("expected description, input and time or output file".into());
    };
    let fields = std::fs::read_to_string(description)?;
    let mut fields = fields.split_whitespace();
    let width = fields.next().ok_or("width")?.parse()?;
    let height = fields.next().ok_or("height")?.parse()?;
    let compressed = match fields.next() {
        Some("0") => false,
        Some("1") => true,
        _ => return Err("expected 0 or 1".into()),
    };
    let pixels = std::fs::read(input)?;
    let workers = rest.first().map(|n| n.to_string_lossy().parse::<usize>()).transpose()?;
    let start = Instant::now();
    let png = match workers {
        Some(n) => encode_with_workers(width, height, &pixels, compressed, n),
        None => encode(width, height, &pixels, compressed),
    }
    .ok_or("encoding failed")?;
    let ns = start.elapsed().as_nanos();
    if output == "time" {
        println!("{} {}", ns, png.len())
    } else {
        std::fs::write(output, png)?;
    }
    Ok(())
}
