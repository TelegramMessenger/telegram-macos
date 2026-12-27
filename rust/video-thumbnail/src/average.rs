use crate::geometry::Layout;
use crate::{Format, Frame};
use std::borrow::Cow;
use std::ops::AddAssign;

const NARROW_LINES: usize = (u16::MAX / u8::MAX as u16) as usize;

pub struct Planes<'a> {
    pub luma: Cow<'a, [u8]>,
    pub chroma: Cow<'a, [u8]>,
    pub alpha: Cow<'a, [u8]>,
}

struct Source<'a> {
    bytes: &'a [u8],
    width: usize,
    height: usize,
}

pub fn planes<'a>(frame: &Frame<'a>, layout: &Layout, parallel: bool) -> Planes<'a> {
    let (luma, rest) = frame.bytes.split_at(frame.width * frame.height);
    let half = (frame.width.div_ceil(2), frame.height.div_ceil(2));
    let (chroma, alpha) = rest.split_at(half.0 * half.1 * 2);
    let full = |bytes| Source { bytes, width: frame.width, height: frame.height };
    let size = (layout.width, layout.height);
    let halved = (layout.width.div_ceil(2), layout.height.div_ceil(2));
    let chroma = || plane::<2>(&Source { bytes: chroma, width: half.0, height: half.1 }, halved, layout, 128);
    let primary = || {
        let luma = plane::<1>(&full(luma), size, layout, 0);
        let alpha = match frame.format {
            Format::VideoRangeAlpha => plane::<1>(&full(alpha), size, layout, 0),
            _ => Cow::default(),
        };
        (luma, alpha)
    };
    if parallel {
        return std::thread::scope(|scope| {
            let other = std::thread::Builder::new().spawn_scoped(scope, chroma);
            let (luma, alpha) = primary();
            let chroma = match other {
                Ok(thread) => thread.join().unwrap(),
                Err(_) => chroma(),
            };
            Planes { luma, chroma, alpha }
        });
    }
    let (luma, alpha) = primary();
    Planes { luma, chroma: chroma(), alpha }
}

fn plane<'a, const E: usize>(
    source: &Source<'a>,
    (columns, rows): (usize, usize),
    layout: &Layout,
    outside: u8,
) -> Cow<'a, [u8]> {
    let ratio = (source.width * source.height) as f64 / (columns * rows) as f64;
    let grid = (ratio.sqrt().round() as usize).max(1);
    if layout.is_separable() {
        separable::<E>(source, (columns, rows), layout, grid)
    } else {
        slanted::<E>(source, (columns, rows), layout, grid, outside).into()
    }
}

fn part(sample: usize, grid: usize) -> f64 {
    (sample / grid) as f64 + ((sample % grid) as f64 + 0.5) / grid as f64
}

fn index(fraction: f64, length: usize) -> usize {
    ((fraction * length as f64) as usize).min(length - 1)
}

fn separable<'a, const E: usize>(
    source: &Source<'a>,
    (columns, rows): (usize, usize),
    layout: &Layout,
    grid: usize,
) -> Cow<'a, [u8]> {
    let turned = layout.is_turned();
    let across: Vec<usize> = (0..columns * grid)
        .map(|sample| {
            let (u, v) = layout.place(layout.across(part(sample, grid), columns), 0.0);
            if turned { index(v, source.height) } else { index(u, source.width) }
        })
        .collect();
    let down: Vec<usize> = (0..rows * grid)
        .map(|sample| {
            let (u, v) = layout.place(0.0, layout.down(part(sample, grid), rows));
            if turned { index(u, source.width) } else { index(v, source.height) }
        })
        .collect();
    let (lines, places) = if turned { (across, down) } else { (down, across) };
    let straight = !turned && places.iter().copied().eq(0..source.width);
    if straight && grid == 1 && lines.iter().copied().eq(0..source.height) {
        return Cow::Borrowed(source.bytes);
    }
    let shape = Shape { grid, turned, columns };
    let mut result = vec![0; columns * rows * E];
    if straight && grid == 2 {
        let pixels = source.bytes.as_chunks::<E>().0.as_chunks::<2>().0;
        let row = |y: usize| &pixels[y * columns..][..columns];
        let output = result.as_chunks_mut::<E>().0;
        for (&[a, b], target) in lines.as_chunks::<2>().0.iter().zip(output.chunks_exact_mut(columns)) {
            for ((top, bottom), pixel) in row(a).iter().zip(row(b)).zip(target) {
                for i in 0..E {
                    let sum =
                        u16::from(top[0][i]) + u16::from(top[1][i]) + u16::from(bottom[0][i]) + u16::from(bottom[1][i]);
                    pixel[i] = ((sum + 2) / 4) as u8;
                }
            }
        }
    } else if places.len() < source.width / 2 {
        gathered::<E>(source, &lines, &places, &shape, &mut result);
    } else if grid <= NARROW_LINES {
        summed::<u16, E>(source, &lines, &places, &shape, &mut result);
    } else {
        summed::<u32, E>(source, &lines, &places, &shape, &mut result);
    }
    result.into()
}

struct Shape {
    grid: usize,
    turned: bool,
    columns: usize,
}

impl Shape {
    fn put<const E: usize>(&self, result: &mut [u8], line: usize, place: usize, sum: [u32; E]) {
        let at = if self.turned { place * self.columns + line } else { line * self.columns + place };
        let count = (self.grid * self.grid) as u32;
        for (byte, sum) in result[at * E..][..E].iter_mut().zip(sum) {
            *byte = ((sum + count / 2) / count) as u8;
        }
    }
}

fn summed<T, const E: usize>(source: &Source, lines: &[usize], places: &[usize], shape: &Shape, result: &mut [u8])
where
    T: Copy + Default + AddAssign + From<u8> + Into<u32>,
{
    let stride = source.width * E;
    let mut column = vec![T::default(); stride];
    for (line, group) in lines.chunks_exact(shape.grid).enumerate() {
        column.fill(T::default());
        for &row in group {
            for (sum, &byte) in column.iter_mut().zip(&source.bytes[row * stride..][..stride]) {
                *sum += T::from(byte);
            }
        }
        let pixels = column.as_chunks::<E>().0;
        for (place, group) in places.chunks_exact(shape.grid).enumerate() {
            let mut sum = [0; E];
            for &x in group {
                for (sum, &value) in sum.iter_mut().zip(&pixels[x]) {
                    *sum += value.into();
                }
            }
            shape.put(result, line, place, sum);
        }
    }
}

fn gathered<const E: usize>(source: &Source, lines: &[usize], places: &[usize], shape: &Shape, result: &mut [u8]) {
    let pixels = source.bytes.as_chunks::<E>().0;
    let mut sums = vec![[0u32; E]; places.len() / shape.grid];
    for (line, group) in lines.chunks_exact(shape.grid).enumerate() {
        sums.fill([0; E]);
        for &row in group {
            let pixels = &pixels[row * source.width..][..source.width];
            for (sum, group) in sums.iter_mut().zip(places.chunks_exact(shape.grid)) {
                for &x in group {
                    for (sum, &value) in sum.iter_mut().zip(&pixels[x]) {
                        *sum += u32::from(value);
                    }
                }
            }
        }
        for (place, &sum) in sums.iter().enumerate() {
            shape.put(result, line, place, sum);
        }
    }
}

fn slanted<const E: usize>(
    source: &Source,
    (columns, rows): (usize, usize),
    layout: &Layout,
    grid: usize,
    outside: u8,
) -> Vec<u8> {
    let pixels = source.bytes.as_chunks::<E>().0;
    let offset = |sample: usize| ((sample % grid) as f64 + 0.5) / grid as f64;
    let across: Vec<(f64, f64)> = (0..columns * grid)
        .map(|sample| layout.across_terms(layout.across((sample / grid) as f64 + offset(sample), columns)))
        .collect();
    let down: Vec<(f64, f64)> = (0..rows * grid)
        .map(|sample| layout.down_terms(layout.down((sample / grid) as f64 + offset(sample), rows)))
        .collect();
    let mut result = Vec::with_capacity(columns * rows * E);
    let inside = 0.0..1.0;
    for down in down.chunks_exact(grid) {
        for across in across.chunks_exact(grid) {
            let (mut sum, mut count) = ([0u32; E], 0u32);
            for &down in down {
                for &across in across {
                    let (u, v) = layout.meet(across, down);
                    if !(inside.contains(&u) && inside.contains(&v)) {
                        continue;
                    }
                    let pixel = pixels[index(v, source.height) * source.width + index(u, source.width)];
                    for (sum, value) in sum.iter_mut().zip(pixel) {
                        *sum += u32::from(value);
                    }
                    count += 1;
                }
            }
            result.extend(sum.map(|sum| (sum + count / 2).checked_div(count).map_or(outside, |mean| mean as u8)));
        }
    }
    result
}
