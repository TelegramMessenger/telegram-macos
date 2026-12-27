#![forbid(unsafe_code)]

use std::{
    env, fs,
    hint::black_box,
    io::{self, Write},
    time::Instant,
};
use telegram_pixel_buffer::mirror_frame_rows;

struct Frame {
    width: usize,
    height: usize,
    stride: usize,
    bytes: Vec<u8>,
}

fn load(mut input: &[u8]) -> Vec<Frame> {
    let mut frames = Vec::new();
    while !input.is_empty() {
        let mut number = || {
            let (word, rest) = input.split_first_chunk::<4>().unwrap();
            input = rest;
            u32::from_le_bytes(*word) as usize
        };
        let (width, height, stride, length) = (number(), number(), number(), number());
        let (pixels, rest) = input.split_at(length);
        frames.push(Frame { width, height, stride, bytes: pixels.to_vec() });
        input = rest;
    }
    frames
}

#[inline(never)]
fn stamp(pixels: &[u8], width: usize) -> u64 {
    pixels.len() as u64 + u64::from(pixels[0]) + u64::from(pixels[4 * (width - 1)])
}

#[inline(never)]
fn draw<const COPIES: usize>(frame: &mut Frame, result: impl FnOnce(&[u8]) -> u64) -> u64 {
    let Frame { width, height, stride, bytes } = frame;
    if COPIES == 0 {
        mirror_frame_rows(bytes, *width, *height, *stride);
        result(bytes)
    } else {
        let mut work = black_box(bytes.clone());
        mirror_frame_rows(&mut work, *width, *height, *stride);
        if COPIES == 2 { result(&black_box(work.clone())) } else { result(&work) }
    }
}

#[inline(never)]
fn run<const COPIES: usize>(frames: &mut [Frame]) -> u64 {
    let mut total = 0_u64;
    for frame in frames {
        let width = frame.width;
        total = total.wrapping_add(draw::<COPIES>(frame, |p| stamp(p, width)));
    }
    total
}

fn bench<const COPIES: usize>(frames: &mut [Frame], loops: u64, rounds: usize) {
    let expected = run::<COPIES>(frames).wrapping_mul(loops);
    for _ in 0..rounds {
        let mut total = 0_u64;
        let start = Instant::now();
        for _ in 0..loops {
            total = total.wrapping_add(run::<COPIES>(black_box(frames)));
        }
        let elapsed = start.elapsed().as_nanos();
        assert_eq!(total, expected);
        println!("{elapsed} {total}");
    }
}

fn main() -> io::Result<()> {
    let args: Vec<_> = env::args().collect();
    let mut frames = load(&fs::read(&args[1])?);
    if args.len() == 3 {
        let mut output = Vec::new();
        for frame in &mut frames {
            draw::<2>(frame, |p| {
                output.extend_from_slice(p);
                0
            });
            let last = &output[output.len() - frame.bytes.len()..];
            draw::<1>(frame, |p| {
                assert!(p == last);
                0
            });
            draw::<0>(frame, |p| {
                assert!(p == last);
                0
            });
        }
        return fs::write(&args[2], output);
    }
    let loops = args[2].parse().unwrap();
    let rounds = args[3].parse().unwrap();
    match args[4].as_str() {
        "inplace" => bench::<0>(&mut frames, loops, rounds),
        "copy" => bench::<1>(&mut frames, loops, rounds),
        "twice" => bench::<2>(&mut frames, loops, rounds),
        _ => unreachable!(),
    }
    if args.len() > 5 {
        io::stdout().flush()?;
        io::stdin().read_line(&mut String::new())?;
    }
    Ok(())
}
