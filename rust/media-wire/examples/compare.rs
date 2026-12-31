//! Reads requests from standard input (kind, length, bytes; big endian) and prints what each one is.
//! With `bench` or `rewrite` and a number of turns it prints the nanoseconds of one reading or writing of every
//! request. With `write` it reads lines of kind, numbers and bytes and prints the length and hash of each request.

use std::hint::black_box;
use std::io::{Read, Write};
use std::time::Instant;
use telegram_media_wire::{Command, Format, Kind, Pictures, Sounds, command};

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
        Command::Open { stream, size, audio, hardware, ignore_edit_list, edit_pixels } => {
            format!("open {stream} {size} {audio} {hardware} {ignore_edit_list} {edit_pixels}")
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

fn written(text: &str) -> Vec<u8> {
    let mut fields = text.split(' ');
    let kind = Kind::new(fields.next().unwrap().parse().unwrap()).unwrap();
    let n: Vec<i64> = fields.next().unwrap().split(',').map(|n| n.parse().unwrap()).collect();
    let bytes: Option<Vec<u8>> = fields
        .next()
        .unwrap()
        .strip_prefix('x')
        .map(|hex| (0..hex.len()).step_by(2).map(|i| u8::from_str_radix(&hex[i..i + 2], 16).unwrap()).collect());
    let int = |i: usize| n[i] as i32;
    let command = match kind {
        Kind::WarmUp => Command::WarmUp,
        Kind::Open => Command::Open {
            stream: n[0],
            size: n[1],
            audio: n[2] != 0,
            hardware: n[3] != 0,
            ignore_edit_list: n[4] != 0,
            edit_pixels: int(5),
        },
        Kind::Read => Command::Read { stream: n[0], released: n[1..].to_vec() },
        Kind::Supply => Command::Supply { stream: n[0], offset: n[1], bytes: bytes.as_deref() },
        Kind::Seek => Command::Seek { stream: n[0], value: n[1], timescale: int(2), released: n[3..].to_vec() },
        Kind::Release => Command::Release { stream: n[0], frames: n[1..].to_vec() },
        Kind::Close => Command::Close { stream: n[0] },
        Kind::FirstFrame => Command::FirstFrame { stream: n[0], size: n[1], width: int(2), height: int(3) },
        Kind::Timing => Command::Timing { fragment: n[0] != 0 },
        Kind::Metadata => Command::Metadata { file_extension: std::str::from_utf8(bytes.as_deref().unwrap()).unwrap() },
        Kind::Artwork => Command::Artwork,
        Kind::Encode if n[1] != 0 => Command::Encode {
            stream: n[0],
            format: Format::Pictures(Pictures {
                width: int(2),
                height: int(3),
                thousandths_of_frame_rate: int(4),
                key_frame_interval: int(5),
                timescale: int(6),
                bit_rate: int(7),
                is_bt601: n[8] != 0,
                is_full_range: n[9] != 0,
            }),
        },
        Kind::Encode => Command::Encode {
            stream: n[0],
            format: Format::Sounds(Sounds {
                input_rate: int(2),
                input_channels: int(3),
                rate: int(4),
                channels: int(5),
                bit_rate: int(6),
            }),
        },
        Kind::Write => Command::Write { stream: n[0], time: n[1], bytes: bytes.as_deref().unwrap() },
        Kind::Finish => Command::Finish { stream: n[0] },
    };
    command.data().unwrap()
}

fn main() -> std::io::Result<()> {
    let mut input = Vec::new();
    std::io::stdin().read_to_end(&mut input)?;
    let arguments: Vec<String> = std::env::args().collect();
    let turns: u32 = arguments.get(2).and_then(|turns| turns.parse().ok()).unwrap_or(0);
    let mut out = std::io::BufWriter::new(std::io::stdout().lock());
    if arguments.get(1).is_some_and(|mode| mode == "write") {
        for text in String::from_utf8_lossy(&input).lines() {
            let data = written(text);
            writeln!(out, "{} {:x}", data.len(), hash(&data))?;
        }
        return Ok(());
    }
    let mut rest = input.as_slice();
    while let Some((head, tail)) = rest.split_first_chunk::<8>() {
        let kind = u32::from_be_bytes([head[0], head[1], head[2], head[3]]);
        let count = u32::from_be_bytes([head[4], head[5], head[6], head[7]]) as usize;
        let (data, tail) = tail.split_at(count);
        rest = tail;
        if turns == 0 {
            writeln!(out, "{}", line(kind, data))?;
        } else if arguments[1] == "rewrite" {
            let command = Kind::new(kind).and_then(|kind| command(kind, data));
            if let Some(command) = command {
                let start = Instant::now();
                for _ in 0..turns {
                    black_box(black_box(&command).data());
                }
                writeln!(out, "{}", start.elapsed().as_secs_f64() * 1e9 / f64::from(turns))?;
            }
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
