#![forbid(unsafe_code)]

use std::{env, fs, hint::black_box, time::Instant};
use telegram_canvas_strokes::{CanvasTransform, Point, dense_points, mid_point, normalized_mid};

fn main() {
    let args: Vec<String> = env::args().collect();
    if args[1] == "bench" {
        return bench();
    }
    let mut out = String::new();
    for line in fs::read_to_string(&args[1]).unwrap().lines() {
        let mut words = line.split(' ');
        let op = words.next().unwrap();
        let n: Vec<f64> = words
            .map(|w| f64::from_bits(u64::from_str_radix(w, 16).unwrap()))
            .collect();
        let point = |i: usize| [n[i], n[i + 1]];
        let result: Vec<f64> = match op {
            "transform" => {
                let t = CanvasTransform::new(n[0], n[1], n[2], n[3] != 0.0);
                let [x, y] = t.apply(point(4));
                vec![t.width, t.height, t.radians, x, y]
            }
            "mid" => mid_point(point(0), point(2), point(4)).to_vec(),
            "normalized" => normalized_mid(point(0), point(2), point(4)).to_vec(),
            _ => {
                let points: Vec<Point> = n.chunks(2).map(|p| [p[0], p[1]]).collect();
                dense_points(&points).concat()
            }
        };
        let words: Vec<String> = result
            .iter()
            .map(|v| {
                if v.is_nan() {
                    "nan".into()
                } else {
                    format!("{:x}", v.to_bits())
                }
            })
            .collect();
        out.push_str(&words.join(" "));
        out.push('\n');
    }
    print!("{out}");
}

fn line(count: usize) -> Vec<Point> {
    (0..count)
        .map(|i| {
            let t = i as f64;
            [20.0 + 4.0 * t, 300.0 + 16.0 * (t * 0.7).sin()]
        })
        .collect()
}

fn time(name: &str, mut run: impl FnMut()) {
    let mut times: Vec<f64> = (0..15)
        .map(|_| {
            let start = Instant::now();
            for _ in 0..200 {
                run();
            }
            start.elapsed().as_secs_f64() / 200.0 * 1e6
        })
        .collect();
    times.sort_by(f64::total_cmp);
    println!("{name}\t{:.3}", times[7]);
}

fn bench() {
    for count in [8, 100, 4096] {
        let points = line(count);
        time(&format!("dense {count}"), || {
            black_box(dense_points(black_box(&points)));
        });
        time(&format!("transform {count}"), || {
            let t = CanvasTransform::new(4032.0, 3024.0, black_box(30.0), true);
            for &p in black_box(&points) {
                black_box(t.apply(p));
            }
        });
    }
    let p = [[10.0, 20.0], [400.0, 90.0], [0.5, 0.25]];
    time("mid", || {
        let [a, b, c] = black_box(p);
        black_box(mid_point(a, b, c));
    });
}
