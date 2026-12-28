use crate::block;
use crate::{Frame, Order, Size, Turn};
use std::array::from_fn;

const SIDE: usize = 128;
const BYTES: usize = SIDE * SIDE * 4;
type Pixel = [u8; 4];

#[derive(Default)]
pub struct Backdrop {
    scratch: Vec<u8>,
    planes: Vec<[u8; SIDE]>,
    columns: Columns,
    kept: Vec<(usize, Line)>,
    pairs: Vec<[f32; SIDE]>,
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
        downscale(picture, size, output, &mut self.columns, &mut self.kept);
        self.finish(output);
        true
    }

    pub fn bitmap(&mut self, size: Size, picture: &[u8], output: &mut [u8]) -> bool {
        if output.len() != BYTES || picture.is_empty() || picture.len() != size.bytes() {
            return false;
        }
        downscale(picture, size, output, &mut self.columns, &mut self.kept);
        self.finish(output);
        true
    }

    fn finish(&mut self, output: &mut [u8]) {
        let pixels = output.as_chunks_mut::<4>().0.as_chunks_mut::<SIDE>().0;
        self.planes.resize(6 * SIDE, [0; SIDE]);
        let planes = self.planes.as_chunks_mut::<SIDE>().0;
        self.pairs.resize(SIDE, [0.0; SIDE]);
        let (first, second) = planes.split_at_mut(3);
        for (y, row) in pixels.iter().enumerate() {
            for (i, plane) in second.iter_mut().enumerate() {
                for (to, pixel) in plane[y].iter_mut().zip(row) {
                    *to = pixel[i];
                }
            }
        }
        let taps = blur_taps();
        for (first, second) in first.iter_mut().zip(second) {
            transpose(second, first);
            blur(first, second, taps, &mut self.pairs, false);
            transpose(second, first);
            blur(first, second, taps, &mut self.pairs, true);
        }
        let [blue, green, red] = &planes[3..] else { return };
        for (y, row) in pixels.iter_mut().enumerate() {
            tone([&blue[y], &green[y], &red[y]], row);
        }
    }
}

#[derive(Default)]
struct Columns {
    width: usize,
    samples: Vec<Sample>,
}

type Sample = ([(usize, u32); 8], usize);

fn samples(length: usize) -> impl Iterator<Item = Sample> {
    (0..SIDE).map(move |at| {
        let (mut points, mut count) = ([(0, 0); 8], 0);
        for tap in 0..4 {
            let position = ((8 * at + 2 * tap + 1) * length).saturating_sub(512);
            let first = position / 1024;
            let far = (position % 1024) as u32;
            for (place, weight) in [(first, 1024 - far), ((first + 1).min(length - 1), far)] {
                match points[..count].iter_mut().find(|point| point.0 == place) {
                    Some(point) => point.1 += weight,
                    None => {
                        points[count] = (place, weight);
                        count += 1;
                    }
                }
            }
        }
        (points, count)
    })
}

type Line = [[u32; 4]; SIDE];
type Plane = [[u8; SIDE]; SIDE];

fn shrink(line: &[Pixel], columns: &[Sample], parts: &mut Line) {
    for (part, (points, count)) in parts.iter_mut().zip(columns) {
        let mut sum = [0; 4];
        for &(x, wx) in &points[..*count] {
            let pixel = line[x];
            for i in 0..4 {
                sum[i] += u32::from(pixel[i]) * wx;
            }
        }
        *part = sum;
    }
}

fn downscale(picture: &[u8], size: Size, output: &mut [u8], columns: &mut Columns, kept: &mut Vec<(usize, Line)>) {
    let source = picture.as_chunks::<4>().0;
    if columns.width != size.width {
        columns.samples.clear();
        columns.samples.extend(samples(size.width));
        columns.width = size.width;
    }
    let columns = &columns.samples;
    kept.resize(8, (usize::MAX, [[0; 4]; SIDE]));
    for (place, _) in &mut *kept {
        *place = usize::MAX;
    }
    for (row, (rows, count)) in output.as_chunks_mut::<{ SIDE * 4 }>().0.iter_mut().zip(samples(size.height)) {
        let mut sums = [1u32 << 23; SIDE * 4];
        for (y, wy) in rows[..count].iter().copied() {
            if wy == 0 {
                continue;
            }
            let (place, parts) = &mut kept[y % 8];
            if *place != y {
                shrink(&source[y * size.width..][..size.width], columns, parts);
                *place = y;
            }
            for (sum, part) in sums.iter_mut().zip(parts.as_flattened()) {
                *sum += *part * wy;
            }
        }
        for (byte, sum) in row.iter_mut().zip(sums) {
            *byte = (sum >> 24) as u8;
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

type Tap = [(usize, f64); 2];
type Taps = [[Tap; 7]];

fn blur_taps() -> &'static Taps {
    static TAPS: std::sync::OnceLock<Vec<[Tap; 7]>> = std::sync::OnceLock::new();
    TAPS.get_or_init(|| {
        (0..SIDE)
            .map(|at| {
                KERNEL.map(|(offset, weight)| {
                    let position = at as f64 + offset - 0.5;
                    let first = position.floor();
                    let far = position - first;
                    let index = |v: f64| (v as usize).min(SIDE - 1);
                    let scale = 0.65 * weight;
                    [(index(first), 0.5 * (1.0 - far) * scale), (index(first + 1.0), 0.5 * far * scale)]
                })
            })
            .collect()
    })
}

const LANES: usize = 16;
const WHOLE: f32 = (1u32 << 23) as f32;
const SURE: f32 = 0.5 - 1.0 / 4096.0;

fn transpose(source: &Plane, target: &mut Plane) {
    for (top, rows) in source.as_chunks::<LANES>().0.iter().enumerate() {
        for left in 0..SIDE / LANES {
            let block = block::transposed(&from_fn(|row| rows[row].as_chunks().0[left]));
            for (target, line) in target[left * LANES..].iter_mut().zip(block) {
                target.as_chunks_mut().0[top] = line;
            }
        }
    }
}

fn blur(source: &Plane, target: &mut Plane, taps: &Taps, pairs: &mut [[f32; SIDE]], down: bool) {
    for (pairs, line) in pairs.iter_mut().zip(source) {
        pairs[0] = f32::from(line[0]) + f32::from(line[0]);
        for ((pair, &a), &b) in pairs[1..].iter_mut().zip(line).zip(&line[1..]) {
            *pair = f32::from(u16::from(a) + u16::from(b));
        }
    }
    for (row, taps) in target.iter_mut().zip(taps) {
        for (at, bytes) in row.as_chunks_mut::<LANES>().0.iter_mut().enumerate() {
            let distances = blur_block(pairs, at, taps, bytes);
            if distances.iter().any(|&distance| distance > SURE) {
                for (lane, (byte, distance)) in bytes.iter_mut().zip(distances).enumerate() {
                    if distance > SURE {
                        *byte = blur_pixel(source, at * LANES + lane, taps, down);
                    }
                }
            }
        }
    }
}

#[inline(always)]
fn blur_block(pairs: &[[f32; SIDE]], at: usize, taps: &[Tap; 7], bytes: &mut [u8; LANES]) -> [f32; LANES] {
    let mut sums = [0.0; LANES];
    for &(line, weight) in taps.as_flattened() {
        let (pairs, weight) = (&pairs[line].as_chunks::<LANES>().0[at], weight as f32);
        for (sum, pair) in sums.iter_mut().zip(pairs) {
            *sum += pair * weight;
        }
    }
    round(&sums, bytes)
}

fn blur_pixel(source: &Plane, at: usize, taps: &[Tap; 7], down: bool) -> u8 {
    let mut sum = 0.0;
    for &[(a, near), (b, far)] in taps {
        let [a, c] = [at.saturating_sub(1), at].map(|at| f64::from(source[a][at]) * near);
        let [b, d] = [at.saturating_sub(1), at].map(|at| f64::from(source[b][at]) * far);
        sum = if down { (((sum + a) + c) + b) + d } else { (((sum + a) + b) + c) + d };
    }
    byte(sum)
}

fn tone(colors: [&[u8; SIDE]; 3], pixels: &mut [Pixel; SIDE]) {
    let colors = colors.map(|color| color.as_chunks::<LANES>().0);
    for (at, pixels) in pixels.as_chunks_mut::<LANES>().0.iter_mut().enumerate() {
        let colors = colors.map(|color| &color[at]);
        let (mut most, mut least) = (*colors[0], *colors[0]);
        for color in &colors[1..] {
            for lane in 0..LANES {
                most[lane] = most[lane].max(color[lane]);
                least[lane] = least[lane].min(color[lane]);
            }
        }
        let [mut slopes, mut starts] = [[0.0; LANES]; 2];
        for lane in 0..LANES {
            let (most, least) = (f32::from(most[lane]), f32::from(least[lane]));
            let span = most - least;
            let (is_pale, steep) = (1.3 * span < most, 0.7 * most / if span > 0.0 { span } else { 1.0 });
            slopes[lane] = if is_pale { 0.91 } else { steep };
            starts[lane] = 51.0 - if is_pale { 0.21 * most } else { steep * least };
        }
        let mut toned = [[0; LANES]; 3];
        let mut farthest = [0.0; LANES];
        for (toned, color) in toned.iter_mut().zip(colors) {
            let mut values = [0.0; LANES];
            for lane in 0..LANES {
                values[lane] = f32::from(color[lane]) * slopes[lane] + starts[lane];
            }
            for (farthest, distance) in farthest.iter_mut().zip(round(&values, toned)) {
                *farthest = if distance > *farthest { distance } else { *farthest };
            }
        }
        for lane in 0..LANES {
            pixels[lane] = [toned[0][lane], toned[1][lane], toned[2][lane], 255];
        }
        for lane in 0..LANES {
            if farthest[lane] > SURE {
                pixels[lane] = tone_pixel(colors.map(|color| color[lane]));
            }
        }
    }
}

#[inline(always)]
fn round(values: &[f32; LANES], bytes: &mut [u8; LANES]) -> [f32; LANES] {
    let mut distances = [0.0; LANES];
    for lane in 0..LANES {
        let rounded = values[lane] + WHOLE;
        bytes[lane] = rounded.to_bits() as u8;
        distances[lane] = (values[lane] - (rounded - WHOLE)).abs();
    }
    distances
}

fn tone_pixel(color: [u8; 3]) -> Pixel {
    let [a, b, c] = color.map(|value| f64::from(value) / 255.0);
    let high = a.max(b).max(c);
    let low = a.min(b).min(c);
    let value = high * 0.7;
    let chroma = ((high - low) / if high > 0.0 { high } else { 1.0 } * 1.3).min(1.0);
    let span = if high > low { high - low } else { 1.0 };
    let [a, b, c] = [a, b, c].map(|v| byte((value * (1.0 - chroma * ((high - v) / span)) + 0.2) * 255.0));
    [a, b, c, 255]
}

fn byte(value: f64) -> u8 {
    let value = value.clamp(0.0, 255.0);
    let whole = value as u8;
    whole + u8::from(value - f64::from(whole) >= 0.5)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_color_is_toned_like_a_single_pixel() {
        let mut colors = [[0; SIDE]; 3];
        let (mut count, mut left) = (0, 256 * 257 * 258 / 6);
        for most in 0..=255 {
            for least in 0..=most {
                for value in least..=most {
                    for (color, value) in colors.iter_mut().zip([most, value, least]) {
                        color[count] = value;
                    }
                    (count, left) = (count + 1, left - 1);
                    if count == SIDE || left == 0 {
                        let mut pixels = [[0; 4]; SIDE];
                        tone(colors.each_ref(), &mut pixels);
                        for (at, pixel) in pixels.iter().enumerate().take(count) {
                            let color = [0, 1, 2].map(|i| colors[i][at]);
                            assert_eq!(*pixel, tone_pixel(color), "{color:?}");
                        }
                        count = 0;
                    }
                }
            }
        }
        assert_eq!(left, 0);
    }

    #[test]
    fn lines_are_blurred_like_single_pixels() {
        let taps = blur_taps();
        let mut pairs = [[0.0; SIDE]; SIDE];
        let mut random = 4493u32;
        for kind in 0..12 {
            let source: Plane = from_fn(|line| {
                from_fn(|at| {
                    random = random.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                    match kind {
                        0..3 => (random >> 24) as u8,
                        3..6 => (line * kind / 2) as u8,
                        6..9 => (at * (kind - 5)) as u8,
                        _ => [10, 250, 0][kind - 9],
                    }
                })
            });
            for down in [false, true] {
                let mut target = [[0; SIDE]; SIDE];
                blur(&source, &mut target, taps, &mut pairs, down);
                for (row, taps) in target.iter().zip(taps) {
                    assert_eq!(*row, from_fn(|at| blur_pixel(&source, at, taps, down)), "{kind} {down}");
                }
            }
        }
    }
}
