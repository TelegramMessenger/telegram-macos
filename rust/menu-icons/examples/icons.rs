#![forbid(unsafe_code)]

use std::{
    env, fs,
    hint::black_box,
    io::{self, Write},
    time::Instant,
};
use telegram_menu_icons::{BLACK_TEMPLATE, Layout, Pixels};

struct Icon<'a> {
    layout: Layout,
    data: &'a [u8],
}

fn read_icons(mut input: &[u8]) -> Vec<Icon<'_>> {
    let mut icons = Vec::new();
    while !input.is_empty() {
        let mut number = || {
            let (word, rest) = input.split_first_chunk::<4>().unwrap();
            input = rest;
            u32::from_le_bytes(*word) as usize
        };
        let (w, h, stride) = (number(), number(), number());
        let (data, rest) = input.split_at(h * stride);
        icons.push(Icon {
            layout: Layout::new(w, h, stride).unwrap(),
            data,
        });
        input = rest;
    }
    icons
}

fn payload(pixels: &Pixels) -> (u8, &[u8]) {
    match pixels {
        Pixels::Mask(color) => (1, color),
        Pixels::Bytes(bytes) => (0, bytes),
    }
}

fn consume(bytes: &[u8]) -> u64 {
    let n = bytes.len();
    n as u64 + u64::from(bytes[0]) + u64::from(bytes[n / 2]) + u64::from(bytes[n - 1])
}

#[inline(never)]
fn capture<const COPY: bool>(icon: &Icon<'_>) -> (Vec<u8>, Pixels) {
    if COPY {
        let input = black_box(icon.data.to_vec());
        let packed = icon.layout.capture(&input).unwrap();
        black_box(packed.clone())
    } else {
        icon.layout.capture(icon.data).unwrap()
    }
}

fn expand<const COPY: bool>(
    layout: Layout,
    plane: &[u8],
    pixels: &Pixels,
    mut receive: impl FnMut(&[u8]),
) {
    if COPY {
        let shared = black_box(plane.to_vec());
        let packed = black_box(pixels.clone());
        let output = layout.bytes(&packed, &shared).unwrap();
        receive(&black_box(output.to_vec()));
    } else {
        receive(&layout.bytes(pixels, plane).unwrap());
    }
}

#[inline(never)]
fn run<const COPY: bool>(icons: &[Icon<'_>], op: &str, cache: &[(Vec<u8>, Pixels)]) -> u64 {
    let mut total = 0_u64;
    if op == "capture" {
        for icon in icons {
            let (plane, pixels) = capture::<COPY>(icon);
            let (flag, bytes) = payload(&pixels);
            total = total
                .wrapping_add(consume(&plane))
                .wrapping_add(consume(bytes))
                .wrapping_add(u64::from(flag));
        }
    } else {
        let black = op == "template";
        for (icon, (plane, pixels)) in icons.iter().zip(cache) {
            let target = if black { &BLACK_TEMPLATE } else { pixels };
            expand::<COPY>(icon.layout, plane, target, |bytes| {
                total = total.wrapping_add(consume(bytes))
            });
        }
    }
    total
}

fn main() -> io::Result<()> {
    let mut args: Vec<_> = env::args().collect();
    if args.last().is_some_and(|s| s == "--copy") {
        args.pop();
        execute::<true>(&args)
    } else {
        execute::<false>(&args)
    }
}

fn execute<const COPY: bool>(args: &[String]) -> io::Result<()> {
    let input = fs::read(&args[1])?;
    let icons = read_icons(&input);
    if args.len() == 3 {
        let mut out = Vec::new();
        for icon in &icons {
            let (plane, pixels) = capture::<COPY>(icon);
            let (flag, bytes) = payload(&pixels);
            out.extend(&plane);
            out.push(flag);
            out.extend(bytes);
            for variant in [&pixels, &BLACK_TEMPLATE] {
                expand::<COPY>(icon.layout, &plane, variant, |bytes| out.extend(bytes));
            }
        }
        return fs::write(&args[2], out);
    }
    let loops: u64 = args[2].parse().unwrap();
    let rounds: usize = args[3].parse().unwrap();
    let op = &args[4];
    let cache: Vec<_> = if op == "capture" {
        Vec::new()
    } else {
        icons.iter().map(capture::<false>).collect()
    };
    let expected = run::<COPY>(&icons, op, &cache).wrapping_mul(loops);
    for _ in 0..rounds {
        let mut total = 0_u64;
        let start = Instant::now();
        for _ in 0..loops {
            total = total.wrapping_add(run::<COPY>(black_box(&icons), op, &cache));
        }
        let ns = start.elapsed().as_nanos();
        assert_eq!(total, expected);
        println!("{ns} {total}");
    }
    if args.len() > 5 {
        io::stdout().flush()?;
        io::stdin().read_line(&mut String::new())?;
    }
    Ok(())
}
