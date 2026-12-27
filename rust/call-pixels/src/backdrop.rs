use crate::{Frame, Order, Size, Turn};
use std::array::from_fn;

const SIDE: usize = 128;
const BYTES: usize = SIDE * SIDE * 4;
type Pixel = [u8; 4];

#[derive(Default)]
pub struct Backdrop {
    scratch: Vec<u8>,
    planes: Vec<[f32; SIDE]>,
}

impl Backdrop {
    pub const SIDE: usize = SIDE;

    pub fn frame(&mut self, frame: &Frame, output: &mut [u8]) -> bool {
        if output.len() != BYTES {
            return false;
        }
        let scale = (SIDE as f64 / frame.size.width.min(frame.size.height) as f64).min(1.0);
        let edge = |length| (length as f64 * scale).ceil() as usize;
        let size = Size { width: edge(frame.size.width), height: edge(frame.size.height) };
        self.scratch.resize(size.bytes().max(BYTES), 0);
        let picture = &mut self.scratch[..size.bytes()];
        if !frame.paint(size, Turn::new(0.0, false, false).unwrap(), Order::Bgra, picture) {
            return false;
        }
        downscale(picture, size, output);
        self.finish(output);
        true
    }

    pub fn bitmap(&mut self, size: Size, picture: &[u8], output: &mut [u8]) -> bool {
        if output.len() != BYTES || picture.is_empty() || picture.len() != size.bytes() {
            return false;
        }
        downscale(picture, size, output);
        self.finish(output);
        true
    }

    fn finish(&mut self, output: &mut [u8]) {
        let pixels = output.as_chunks_mut::<4>().0.as_chunks_mut::<SIDE>().0;
        self.planes.resize(6 * SIDE, [0.0; SIDE]);
        let (first, second) = self.planes.as_chunks_mut::<SIDE>().0.split_at_mut(3);
        for (y, row) in pixels.iter().enumerate() {
            for (x, pixel) in row.iter().enumerate() {
                for i in 0..3 {
                    first[i][x][y] = f32::from(pixel[i]);
                }
            }
        }
        let taps = blur_taps();
        blur(first, second, &taps);
        blur_down(second, first, &taps);
        for (y, row) in pixels.iter_mut().enumerate() {
            tone([&first[0][y], &first[1][y], &first[2][y]], row);
        }
    }
}

type Samples = [[(usize, u32); 8]; SIDE];

fn samples(length: usize) -> Samples {
    from_fn(|at| {
        let mut points = [(0, 0); 8];
        for (tap, pair) in points.as_chunks_mut::<2>().0.iter_mut().enumerate() {
            let position = ((8 * at + 2 * tap + 1) * length).saturating_sub(512);
            let first = position / 1024;
            let far = (position % 1024) as u32;
            pair[0] = (first, 1024 - far);
            pair[1] = ((first + 1).min(length - 1), far);
        }
        points
    })
}

type Line = [[u32; SIDE]; 3];
type Plane = [[f32; SIDE]; SIDE];

fn shrink(line: &[Pixel], columns: &Samples) -> Line {
    let mut parts = [[0; SIDE]; 3];
    for (at, points) in columns.iter().enumerate() {
        let mut part = [0u32; 3];
        for &(x, wx) in points {
            let pixel = line[x];
            for i in 0..3 {
                part[i] += u32::from(pixel[i]) * wx;
            }
        }
        for i in 0..3 {
            parts[i][at] = part[i];
        }
    }
    parts
}

fn downscale(picture: &[u8], size: Size, output: &mut [u8]) {
    let source = picture.as_chunks::<4>().0;
    let columns = samples(size.width);
    let mut kept = [(usize::MAX, [[0u32; SIDE]; 3]); 8];
    for (row, rows) in output.as_chunks_mut::<{ SIDE * 4 }>().0.iter_mut().zip(samples(size.height)) {
        let mut sums = [[0u32; SIDE]; 3];
        for (y, wy) in rows {
            if wy == 0 {
                continue;
            }
            let (place, parts) = &mut kept[y % 8];
            if *place != y {
                *parts = shrink(&source[y * size.width..][..size.width], &columns);
                *place = y;
            }
            for (sums, parts) in sums.iter_mut().zip(parts) {
                for (sum, part) in sums.iter_mut().zip(parts) {
                    *sum += *part * wy;
                }
            }
        }
        for (at, pixel) in row.as_chunks_mut::<4>().0.iter_mut().enumerate() {
            let [a, b, c] = [0, 1, 2].map(|i| ((sums[i][at] + (1 << 23)) >> 24) as u8);
            *pixel = [a, b, c, 0];
        }
    }
}

const KERNEL: [(f64, f64); 7] = [
    (-5.227545617192816, 0.015167713616041436),
    (-3.3147990233346842, 0.10117053983645591),
    (-1.4174297935376852, 0.2894431725427234),
    (0.47225076494548685, 0.3570581167968804),
    (2.364576440741639, 0.19014435646109845),
    (4.268941421369995, 0.0435647539906345),
    (6.0, 0.0034513467561660305),
];

type Taps = [[[(usize, f64); 2]; 7]; SIDE];

fn blur_taps() -> Taps {
    from_fn(|at| {
        KERNEL.map(|(offset, weight)| {
            let position = at as f64 + offset - 0.5;
            let first = position.floor();
            let far = position - first;
            let index = |v: f64| (v as usize).min(SIDE - 1);
            let scale = 0.65 * weight;
            [(index(first), 0.5 * (1.0 - far) * scale), (index(first + 1.0), 0.5 * far * scale)]
        })
    })
}

fn blur(source: &[Plane], target: &mut [Plane], taps: &Taps) {
    for (source, target) in source.iter().zip(target) {
        for (across, taps) in taps.iter().enumerate() {
            let mut sums = [0.0f64; SIDE];
            for &[(a, near), (b, far)] in taps {
                let (a, b) = (&source[a], &source[b]);
                sums[0] = (((sums[0] + f64::from(a[0]) * near) + f64::from(b[0]) * far) + f64::from(a[0]) * near)
                    + f64::from(b[0]) * far;
                for at in 1..SIDE {
                    sums[at] = (((sums[at] + f64::from(a[at - 1]) * near) + f64::from(b[at - 1]) * far)
                        + f64::from(a[at]) * near)
                        + f64::from(b[at]) * far;
                }
            }
            for at in 0..SIDE {
                target[at][across] = byte(sums[at]);
            }
        }
    }
}

fn blur_down(source: &[Plane], target: &mut [Plane], taps: &Taps) {
    for (source, target) in source.iter().zip(target) {
        for (row, taps) in target.iter_mut().zip(taps) {
            let mut sums = [0.0f64; SIDE];
            for &[(a, near), (b, far)] in taps {
                let (a, b) = (&source[a], &source[b]);
                sums[0] = (((sums[0] + f64::from(a[0]) * near) + f64::from(a[0]) * near) + f64::from(b[0]) * far)
                    + f64::from(b[0]) * far;
                for at in 1..SIDE {
                    sums[at] = (((sums[at] + f64::from(a[at - 1]) * near) + f64::from(a[at]) * near)
                        + f64::from(b[at - 1]) * far)
                        + f64::from(b[at]) * far;
                }
            }
            for at in 0..SIDE {
                row[at] = byte(sums[at]);
            }
        }
    }
}

#[inline(always)]
fn byte(value: f64) -> f32 {
    let value = value.clamp(0.0, 255.0);
    let whole = value as i32;
    let whole = whole + i32::from(value - f64::from(whole) >= 0.5);
    whole.min(255) as f32
}

fn tone(colors: [&[f32; SIDE]; 3], pixels: &mut [Pixel; SIDE]) {
    let mut toned = [[0i32; SIDE]; 3];
    for at in 0..SIDE {
        let [a, b, c] = [0, 1, 2].map(|i| f64::from(colors[i][at]) / 255.0);
        let high = if b > a { b } else { a };
        let high = if c > high { c } else { high };
        let low = if b < a { b } else { a };
        let low = if c < low { c } else { low };
        let value = high * 0.7;
        let chroma = (high - low) / if high > 0.0 { high } else { 1.0 } * 1.3;
        let chroma = if chroma < 1.0 { chroma } else { 1.0 };
        let span = if high > low { high - low } else { 1.0 };
        for (i, v) in [a, b, c].into_iter().enumerate() {
            let distance = (high - v) / span;
            toned[i][at] = byte((value * (1.0 - chroma * distance) + 0.2) * 255.0) as i32;
        }
    }
    for (at, pixel) in pixels.iter_mut().enumerate() {
        *pixel = [toned[0][at] as u8, toned[1][at] as u8, toned[2][at] as u8, 255];
    }
}
