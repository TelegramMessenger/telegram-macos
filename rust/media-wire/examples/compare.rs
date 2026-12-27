//! Reads requests from standard input (kind, length, bytes; big endian) and prints what each one is.
//! With `bench` and a number of turns it prints the nanoseconds of one reading for every request.

use std::hint::black_box;
use std::io::{Read, Write};
use std::time::Instant;
use telegram_media_wire::{Command, Format, Kind, command};

fn hash(bytes: &[u8]) -> u64 {
    bytes.iter().fold(0xcbf29ce484222325, |hash, &byte| (hash ^ u64::from(byte)).wrapping_mul(0x100000001b3))
}

fn borrowed(bytes: &[u8], data: &[u8]) -> String {
    format!("{}+{} {:x}", bytes.as_ptr() as usize - data.as_ptr() as usize, bytes.len(), hash(bytes))
}

pub fn line(kind: u32, data: &[u8]) -> String {
    let Some(command) = Kind::new(kind).and_then(|kind| command(kind, data)) else { return "-".into() };
    match command {
        Command::WarmUp => "warmUp".into(),
        Command::Open { stream, size, audio, hardware, ignore_edit_list } => {
            format!("open {stream} {size} {audio} {hardware} {ignore_edit_list}")
        }
        Command::Read { stream, released } => format!("read {stream} {released:?}"),
        Command::Supply { stream, offset, bytes } => {
            let bytes = bytes.map_or("nil".into(), |bytes| borrowed(bytes, data));
            format!("supply {stream} {offset} {bytes}")
        }
        Command::Seek { stream, value, timescale, released } => {
            format!("seek {stream} {value} {timescale} {released:?}")
        }
        Command::Release { stream, frames } => format!("release {stream} {frames:?}"),
        Command::Close { stream } => format!("close {stream}"),
        Command::FirstFrame { stream, size, width, height } => format!("firstFrame {stream} {size} {width} {height}"),
        Command::Timing { fragment } => format!("timing {fragment}"),
        Command::Metadata { file_extension } => format!("metadata {}", borrowed(file_extension.as_bytes(), data)),
        Command::Artwork => "artwork".into(),
        Command::Encode { stream, format: Format::Pictures(p) } => format!(
            "pictures {stream} {} {} {} {} {} {} {} {}",
            p.width,
            p.height,
            p.thousandths_of_frame_rate,
            p.key_frame_interval,
            p.timescale,
            p.bit_rate,
            p.is_bt601,
            p.is_full_range
        ),
        Command::Encode { stream, format: Format::Sounds(s) } => {
            format!("sounds {stream} {} {} {} {} {}", s.input_rate, s.input_channels, s.rate, s.channels, s.bit_rate)
        }
        Command::Write { stream, time, bytes } => format!("write {stream} {time} {}", borrowed(bytes, data)),
        Command::Finish { stream } => format!("finish {stream}"),
    }
}

fn main() -> std::io::Result<()> {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input)?;
    let arguments: Vec<String> = std::env::args().collect();
    let turns: u32 = arguments.get(2).and_then(|turns| turns.parse().ok()).unwrap_or(0);
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    let mut rest = input.as_slice();
    while let Some((head, tail)) = rest.split_first_chunk::<8>() {
        let kind = u32::from_be_bytes([head[0], head[1], head[2], head[3]]);
        let count = u32::from_be_bytes([head[4], head[5], head[6], head[7]]) as usize;
        let (data, tail) = tail.split_at(count);
        rest = tail;
        if turns == 0 {
            writeln!(out, "{}", line(kind, data))?;
        } else if let Some(kind) = Kind::new(kind) {
            let start = Instant::now();
            for _ in 0..turns {
                black_box(command(black_box(kind), black_box(data)));
            }
            writeln!(out, "{}", start.elapsed().as_secs_f64() * 1e9 / f64::from(turns))?;
        }
    }
    Ok(())
}
