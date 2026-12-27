use std::error::Error;
use std::fs;
use std::hint::black_box;
use std::io::{Write, stdout};
use std::time::Instant;

use telegram_canvas_strokes::manipulation::{
    Placement, Resize, magnified, minimum_side, moved, resized, tail, turned,
};

fn answer(c: &[f64; 13]) -> [f64; 17] {
    let [op, a, b, d, e, f, g, h, i, j, k, l, m] = *c;
    let placement = Placement {
        origin: [a, b],
        view_scale: d,
        position: [e, f],
        rotation: g,
        scale: h,
    };
    let mut out = [0.0; 17];
    let mut put = |values: &[f64]| out[..values.len()].copy_from_slice(values);
    match op as u8 {
        0 => put(&placement.apply([i, j])),
        1 => put(placement.edge_handles([i, j], k).as_flattened()),
        2 => put(placement
            .resize_handles([i, j])
            .map(|(_, point)| point)
            .as_flattened()),
        3 => put(&placement.tail_handle([i, j], [k, l], m != 0.0)),
        4 => put(&placement.outline([i, j], k)),
        5 => put(&[minimum_side([a, b])]),
        6 => {
            let found = moved([a, b], [d, e], [f, g], h, i);
            put(&[
                found.position[0],
                found.position[1],
                f64::from(found.snaps_x),
                f64::from(found.snaps_y),
            ]);
        }
        7 => {
            let found = turned(a, b, [d, e], [f, g], [h, i]);
            put(&[found.scale, found.rotation, f64::from(found.snaps)]);
        }
        8 => {
            let resize = Resize {
                handle: [d as i8, e as i8],
                delta: [f, g],
                scale: h,
                rotation: i,
                minimum: j,
                keeps_aspect: k != 0.0,
            };
            let (size, shift) = resized([a, b], resize);
            put(&[size[0], size[1], shift[0], shift[1]]);
        }
        9 => put(&magnified([a, b], d, e)),
        _ => put(&tail([a, b], [d, e])),
    }
    out.map(|value| if value.is_nan() { f64::NAN } else { value })
}

fn read(path: &str) -> Result<Vec<[f64; 13]>, Box<dyn Error>> {
    let numbers: Vec<f64> = fs::read(path)?
        .as_chunks::<8>()
        .0
        .iter()
        .map(|bytes| f64::from_le_bytes(*bytes))
        .collect();
    Ok(numbers.as_chunks::<13>().0.to_vec())
}

fn main() -> Result<(), Box<dyn Error>> {
    let mut output = stdout().lock();
    let arguments: Vec<String> = std::env::args().skip(1).collect();
    match arguments.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["answers", path] => {
            for value in read(path)?.iter().flat_map(answer) {
                output.write_all(&value.to_le_bytes())?;
            }
        }
        ["time", path] => {
            let cases = read(path)?;
            let start = Instant::now();
            for _ in 0..200 {
                for case in &cases {
                    black_box(answer(black_box(case)));
                }
            }
            writeln!(
                output,
                "{}",
                start.elapsed().as_nanos() as f64 / (200 * cases.len()) as f64
            )?;
        }
        _ => return Err("answers FILE or time FILE".into()),
    }
    Ok(())
}
