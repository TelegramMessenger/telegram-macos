#![forbid(unsafe_code)]

use std::{
    env, fs,
    io::{self, Write},
    time::Instant,
};
use telegram_canvas_strokes::{Point, arrow_head, marker_stamps};

struct Stroke {
    arrow: bool,
    points: Vec<Point>,
    weight: f64,
    width: f64,
    height: f64,
}

fn read_strokes(mut data: &[u8]) -> Vec<Stroke> {
    let mut strokes = Vec::new();
    while !data.is_empty() {
        let mut word = || {
            let (bytes, rest) = data.split_first_chunk::<8>().unwrap();
            data = rest;
            u64::from_le_bytes(*bytes)
        };
        let arrow = word() != 0;
        let count = word();
        let mut number = || f64::from_bits(word());
        let weight = number();
        let width = number();
        let height = number();
        let points = (0..count).map(|_| [number(), number()]).collect();
        strokes.push(Stroke {
            arrow,
            points,
            weight,
            width,
            height,
        });
    }
    strokes
}

fn visit<const COPY: bool>(strokes: &[Stroke], mut result: impl FnMut(Option<&[Point]>)) {
    for s in strokes {
        let owned = COPY.then(|| std::hint::black_box(s.points.clone()));
        let points = owned.as_deref().unwrap_or(&s.points);
        let mut output = |p: Option<&[Point]>| {
            if COPY {
                let copy = p.map(<[Point]>::to_vec);
                result(std::hint::black_box(copy.as_deref()));
            } else {
                result(p);
            }
        };
        if s.arrow {
            let head = arrow_head(points, s.weight, s.width, s.height);
            output(head.as_ref().map(|h| h.as_slice()));
        } else {
            output(Some(&marker_stamps(points, s.weight)));
        }
    }
}

#[inline(never)]
fn run<const COPY: bool>(strokes: &[Stroke]) -> u64 {
    let mut total = 0_u64;
    visit::<COPY>(strokes, |points| {
        if let Some(points) = points {
            total = total.wrapping_add(points.len() as u64);
            if let (Some(first), Some(last)) = (points.first(), points.last()) {
                total = total
                    .wrapping_add(first[0].to_bits())
                    .wrapping_add(last[1].to_bits());
            }
        } else {
            total = total.wrapping_add(1);
        }
    });
    total
}

fn main() -> io::Result<()> {
    let mut args: Vec<_> = env::args().collect();
    if args.last().is_some_and(|arg| arg == "--copy") {
        args.pop();
        execute::<true>(&args)
    } else {
        execute::<false>(&args)
    }
}

fn execute<const COPY: bool>(args: &[String]) -> io::Result<()> {
    let input = fs::read(&args[1])?;
    let strokes = read_strokes(&input);
    if args.len() == 3 {
        let mut bytes = Vec::new();
        visit::<COPY>(&strokes, |points| {
            let count = points.map_or(u64::MAX, |p| p.len() as u64);
            bytes.extend(count.to_le_bytes());
            for [x, y] in points.unwrap_or_default() {
                bytes.extend(x.to_le_bytes());
                bytes.extend(y.to_le_bytes());
            }
        });
        return fs::write(&args[2], bytes);
    }
    let loops: u64 = args[2].parse().unwrap();
    let rounds: u64 = args[3].parse().unwrap();
    let expected = run::<COPY>(&strokes).wrapping_mul(loops);
    for _ in 0..rounds {
        let mut total = 0_u64;
        let start = Instant::now();
        for _ in 0..loops {
            total = total.wrapping_add(run::<COPY>(std::hint::black_box(&strokes)));
        }
        let ns = start.elapsed().as_nanos();
        assert_eq!(total, expected);
        println!("{ns} {total}");
    }
    if args.len() > 4 {
        io::stdout().flush()?;
        io::stdin().read_line(&mut String::new())?;
    }
    Ok(())
}
