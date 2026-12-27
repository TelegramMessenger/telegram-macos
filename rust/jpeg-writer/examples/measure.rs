use std::error::Error;
use std::time::Instant;
use telegram_jpeg_writer::{
    encode,
    photo::{self, Layout},
};

fn main() -> Result<(), Box<dyn Error>> {
    let args: Vec<_> = std::env::args_os().skip(1).collect();
    let [description, pixels, mode] = args.as_slice() else {
        return Err("expected description pixels time or file".into());
    };
    let text = std::fs::read_to_string(description)?;
    let mut fields = text.split_whitespace();
    let w = fields.next().ok_or("width")?.parse()?;
    let h = fields.next().ok_or("height")?.parse()?;
    let quality: f64 = fields.next().ok_or("quality")?.parse()?;
    let layout = fields.next().unwrap_or("1");
    let rgba = std::fs::read(pixels)?;
    let start = Instant::now();
    let file = match layout {
        "0" => photo::encode(w, h, &rgba, quality as f32, Layout::Bgrx),
        "1" => photo::encode(w, h, &rgba, quality as f32, Layout::PremultipliedRgba),
        "2" => encode(w, h, &rgba, quality, None),
        _ => return Err("expected layout 0, 1 or 2".into()),
    }
    .ok_or("encoding failed")?;
    let ns = start.elapsed().as_nanos();
    if mode == "time" {
        println!("{} {}", ns, file.len())
    } else {
        std::fs::write(mode, file)?
    }
    Ok(())
}
