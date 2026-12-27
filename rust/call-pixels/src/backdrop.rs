use crate::{Frame, Order, Size, Turn};
use std::array::from_fn;

const SIDE: usize = 128;
const BYTES: usize = SIDE * SIDE * 4;
type Pixel = [u8; 4];

#[derive(Default)]
pub struct Backdrop {
    scratch: Vec<u8>,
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
        self.scratch.resize(BYTES, 0);
        self.finish(output);
        true
    }

    fn finish(&mut self, output: &mut [u8]) {
        let scratch = self.scratch[..BYTES].as_chunks_mut::<4>().0;
        let pixels = output.as_chunks_mut::<4>().0;
        let taps = blur_taps();
        blur::<true>(pixels, scratch, &taps);
        blur::<false>(scratch, pixels, &taps);
        for pixel in pixels {
            *pixel = tone(*pixel);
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

fn downscale(picture: &[u8], size: Size, output: &mut [u8]) {
    let source = picture.as_chunks::<4>().0;
    let columns = samples(size.width);
    for (row, rows) in output.as_chunks_mut::<{ SIDE * 4 }>().0.iter_mut().zip(samples(size.height)) {
        let mut sums = [[0u32; 4]; SIDE];
        for (y, wy) in rows {
            let line = &source[y * size.width..][..size.width];
            for (sum, points) in sums.iter_mut().zip(&columns) {
                let mut part = [0u32; 4];
                for &(x, wx) in points {
                    let pixel = line[x];
                    for i in 0..3 {
                        part[i] += u32::from(pixel[i]) * wx;
                    }
                }
                for i in 0..3 {
                    sum[i] += part[i] * wy;
                }
            }
        }
        for (pixel, sum) in row.as_chunks_mut::<4>().0.iter_mut().zip(sums) {
            *pixel = sum.map(|v| ((v + (1 << 23)) >> 24) as u8);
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

fn byte(value: f64) -> u8 {
    let whole = value as u8;
    whole.saturating_add(u8::from(value - f64::from(whole) >= 0.5))
}

fn blur<const ACROSS: bool>(source: &[Pixel], target: &mut [Pixel], taps: &Taps) {
    for (y, row) in target.as_chunks_mut::<SIDE>().0.iter_mut().enumerate() {
        for (x, pixel) in row.iter_mut().enumerate() {
            let mut sum = [0.0; 4];
            let mut add = |row: usize, column: usize, weight: f64| {
                let pixel = source[row * SIDE + column];
                for i in 0..3 {
                    sum[i] += f64::from(pixel[i]) * weight;
                }
            };
            for &[(a, near), (b, far)] in &taps[if ACROSS { x } else { y }] {
                if ACROSS {
                    for row in [y.saturating_sub(1), y] {
                        add(row, a, near);
                        add(row, b, far);
                    }
                } else {
                    for (row, weight) in [(a, near), (b, far)] {
                        add(row, x.saturating_sub(1), weight);
                        add(row, x, weight);
                    }
                }
            }
            *pixel = sum.map(byte);
        }
    }
}

fn tone(pixel: Pixel) -> Pixel {
    let [a, b, c, _] = pixel.map(|v| f64::from(v) / 255.0);
    let high = a.max(b).max(c);
    let low = a.min(b).min(c);
    let value = high * 0.7;
    let chroma = if high > 0.0 { ((high - low) / high * 1.3).min(1.0) } else { 0.0 };
    let channel = |v| {
        let distance = if high > low { (high - v) / (high - low) } else { 0.0 };
        byte((value * (1.0 - chroma * distance) + 0.2) * 255.0)
    };
    [channel(a), channel(b), channel(c), 255]
}
