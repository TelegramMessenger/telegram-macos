#![forbid(unsafe_code)]

use std::{env, fs, io, time::Instant};
use telegram_jpeg_2000::{Image, Limits};

struct Free;
impl Limits for Free {
    fn spend(&mut self, _: usize) -> bool {
        true
    }
    fn hold(&mut self, _: usize) -> bool {
        true
    }
}

fn main() -> io::Result<()> {
    let mut args = env::args().skip(1);
    let bytes = fs::read(args.next().ok_or(io::ErrorKind::InvalidInput)?)?;
    let halvings = args.next().and_then(|n| n.parse().ok()).unwrap_or(0);
    let output = args.next();
    let start = Instant::now();
    let planes = Image::open(&bytes).and_then(|image| image.planes(halvings, &mut Free));
    let time = start.elapsed().as_nanos();
    let Some(planes) = planes else {
        println!("{time} none");
        return Ok(());
    };
    let sizes: Vec<_> = planes.iter().map(|plane| (plane.width(), plane.height())).collect();
    println!("{time} {sizes:?}");
    if let Some(output) = output {
        fs::write(output, planes.iter().flat_map(|p| &p.samples).flat_map(|v| v.to_le_bytes()).collect::<Vec<_>>())?;
    }
    Ok(())
}
