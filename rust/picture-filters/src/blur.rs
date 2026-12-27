use crate::parts::share;
use crate::{BYTE_TO_F32, Ink, rgba_to_ink, thread_count, valid_rgba_layout};

const BLOCK: usize = 32;
const COLUMNS: usize = 8;

type Block = [f32; BLOCK];

#[derive(Clone, Debug)]
pub struct Gaussian {
    width: usize,
    height: usize,
    step: usize,
    border: usize,
    weights: Vec<f32>,
}

impl Gaussian {
    pub fn new(
        width: usize,
        height: usize,
        sigma: f64,
        cost: usize,
        mut reserve: impl FnMut(usize, usize) -> bool,
    ) -> Option<Self> {
        if width == 0 || height == 0 || !(sigma > 0.0 && sigma <= 128.0) {
            return None;
        }
        let padding = |step: usize| -> usize {
            if step == 1 {
                0
            } else if step == 2 {
                1
            } else {
                2
            }
        };
        let mut chosen = None;
        for step in [1usize, 2, 4, 8, 16] {
            let scaled = sigma / step as f64;
            if scaled > 64.0 || (step != 1 && scaled < 1.5) {
                continue;
            }
            let edges = 2 * padding(step);
            let Some(columns) = width.checked_add(step - 1).map(|v| v / step).and_then(|v| v.checked_add(edges)) else {
                continue;
            };
            let Some(rows) = height.checked_add(step - 1).map(|v| v / step).and_then(|v| v.checked_add(edges)) else {
                continue;
            };
            let Some(count) = rows.checked_mul(columns) else { continue };
            let Some(samples) = (if step == 1 {
                Some(count)
            } else {
                rows.checked_add(1)
                    .and_then(|r| columns.checked_add(1).and_then(|c| r.checked_mul(c)))
                    .and_then(|v| v.checked_mul(step))
                    .and_then(|v| v.checked_mul(step))
            }) else {
                continue;
            };
            let tap_count = 1usize.checked_add((3.0 * scaled).ceil() as usize)?;
            let Some(work) = samples.checked_mul(cost).and_then(|base| {
                count.checked_mul(2).and_then(|c| c.checked_mul(tap_count)).and_then(|k| base.checked_add(k))
            }) else {
                continue;
            };
            let Some(bytes) = count.checked_mul(16) else { continue };
            if reserve(bytes, work) {
                chosen = Some((step, padding(step), columns, rows));
                break;
            }
        }
        let (step, border, g_width, g_height) = chosen?;
        let resampling_variance = (4 * step * step - 1) as f64 / 12.0;
        let scaled = if step == 1 { sigma } else { (sigma * sigma - resampling_variance).sqrt() / step as f64 };
        let radius = (3.0 * scaled).ceil() as usize;
        let mut taps = Vec::with_capacity(radius + 1);
        for offset in 0..=radius {
            let x = offset as f64 / scaled;
            taps.push((-0.5 * x * x).exp());
        }
        let tail_sum = taps[1..].iter().copied().fold(0.0_f64, |acc, v| acc + v);
        let total = 1.0 + 2.0 * tail_sum;
        let weights = taps.iter().map(|&t| (t / total) as f32).collect();
        Some(Self { width: g_width, height: g_height, step, border, weights })
    }

    pub fn width(&self) -> usize {
        self.width
    }

    pub fn height(&self) -> usize {
        self.height
    }

    pub fn step(&self) -> usize {
        self.step
    }

    pub fn border(&self) -> usize {
        self.border
    }

    pub fn weights(&self) -> &[f32] {
        &self.weights
    }

    pub fn apply(&self, mut pixel: impl FnMut(isize, isize) -> Ink) -> Vec<Ink> {
        let mut output = vec![[0.0; 4]; self.width * self.height];
        if self.step > 1 {
            self.downsample(&mut pixel, &mut output);
        } else {
            for (y, line) in output.chunks_exact_mut(self.width).enumerate() {
                for (x, ink) in line.iter_mut().enumerate() {
                    *ink = pixel(x as isize, y as isize);
                }
            }
        }
        self.smooth_inks(&mut output);
        output
    }

    pub fn apply_slice(&self, source: &[Ink], src_width: usize, src_height: usize) -> Option<Vec<Ink>> {
        if src_width == 0 || src_height == 0 || source.len() != src_width.checked_mul(src_height)? {
            return None;
        }
        let (right, bottom) = (src_width as isize - 1, src_height as isize - 1);
        Some(self.apply(|x, y| source[y.clamp(0, bottom) as usize * src_width + x.clamp(0, right) as usize]))
    }

    pub fn blur_rgba(&self, pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(pixels.len(), width, height, row_bytes) {
            return false;
        }
        let pixels = &mut pixels[..height * row_bytes];
        if self.step > 1 || self.width != width || self.height != height {
            let mut grid = self.reduced(pixels, width, height, row_bytes);
            self.smooth_inks(&mut grid);
            self.enlarge(&grid, pixels, width, height, row_bytes);
        } else if pixels.chunks_exact(row_bytes).all(|line| is_opaque(&line[..width * 4])) {
            self.smooth_bytes::<3>(pixels, row_bytes, read_opaque, write_opaque);
        } else {
            self.smooth_bytes::<4>(pixels, row_bytes, read, write);
        }
        true
    }

    pub fn blur_rgba_into(&self, src: &[u8], dst: &mut [u8], width: usize, height: usize, row_bytes: usize) -> bool {
        if !valid_rgba_layout(src.len(), width, height, row_bytes)
            || !valid_rgba_layout(dst.len(), width, height, row_bytes)
        {
            return false;
        }
        for (new, old) in dst.chunks_exact_mut(row_bytes).zip(src.chunks_exact(row_bytes)).take(height) {
            new[..width * 4].copy_from_slice(&old[..width * 4]);
        }
        self.blur_rgba(dst, width, height, row_bytes)
    }

    fn smooth_inks(&self, inks: &mut [Ink]) {
        let (radius, height, stride) = (self.weights.len() - 1, self.height, self.width * 4);
        let threads = thread_count(self.width * height, height);
        share(inks.chunks_mut(height.div_ceil(threads) * self.width), |band| {
            let mut line = self.line::<4>();
            let mut output = vec![0.0; stride.next_multiple_of(BLOCK)];
            for inks in band.chunks_exact_mut(self.width) {
                self.along::<4>(&mut line, &mut output, |middle| middle.copy_from_slice(inks.as_flattened()));
                inks.as_flattened_mut().copy_from_slice(&output[..stride]);
            }
        });
        let floats = inks.as_flattened_mut();
        let starts: Vec<usize> = (0..stride).step_by(BLOCK).collect();
        let mut finished = vec![[0.0; BLOCK]; (COLUMNS * threads).min(starts.len()) * height];
        for starts in starts.chunks(COLUMNS * threads) {
            let source = &*floats;
            let parts = finished[..starts.len() * height].chunks_mut(COLUMNS * height);
            share(parts.enumerate(), |(index, output)| {
                let mut column = vec![[0.0; BLOCK]; height + 2 * radius];
                for (start, output) in starts[index * COLUMNS..].iter().zip(output.chunks_exact_mut(height)) {
                    for (y, block) in (-(radius as isize)..).zip(&mut column) {
                        let row = y.clamp(0, height as isize - 1) as usize * stride;
                        let line = &source[row + start..row + stride];
                        let count = line.len().min(BLOCK);
                        block[..count].copy_from_slice(&line[..count]);
                    }
                    self.down(&column, output);
                }
            });
            for (start, column) in starts.iter().zip(finished.chunks_exact(height)) {
                for (line, block) in floats.chunks_exact_mut(stride).zip(column) {
                    let line = &mut line[*start..];
                    let count = line.len().min(BLOCK);
                    line[..count].copy_from_slice(&block[..count]);
                }
            }
        }
    }

    fn smooth_bytes<const CHANNELS: usize>(
        &self,
        pixels: &mut [u8],
        stride: usize,
        read: fn(&[u8], &mut [f32]),
        write: fn(&[f32], &mut [u8]),
    ) {
        let (radius, height) = (self.weights.len() - 1, self.height);
        let length = (self.width * CHANNELS).next_multiple_of(BLOCK);
        let rows = height.div_ceil(thread_count(self.width * height, height));
        let strip = (radius / 2).clamp(16, 48).min(rows);
        let halos: Vec<[Vec<u8>; 2]> = (0..height)
            .step_by(rows)
            .map(|first| {
                let last = (first + rows).min(height);
                let copied = |from: usize, to: usize| pixels[from * stride..to * stride].to_vec();
                [copied(first.saturating_sub(radius), first), copied(last, (last + radius).min(height))]
            })
            .collect();
        share(pixels.chunks_mut(rows * stride).enumerate(), |(index, band)| {
            let ([above, below], first, count) = (&halos[index], index * rows, band.len() / stride);
            let before = above.len() / stride;
            let kept = strip + 2 * radius;
            let mut line = self.line::<CHANNELS>();
            let mut lines = vec![0.0; kept * length];
            let mut column = vec![[0.0; BLOCK]; kept];
            let mut output = vec![[0.0; BLOCK]; strip];
            let mut finished = vec![0.0; strip * length];
            let mut next = first - before;
            for start in (first..first + count).step_by(strip) {
                let stop = (start + strip).min(first + count);
                for y in next..(stop + radius).min(height) {
                    let (source, at) = match y {
                        _ if y < first => (&above[..], y + before - first),
                        _ if y < first + count => (&band[..], y - first),
                        _ => (&below[..], y - first - count),
                    };
                    let bytes = &source[at * stride..(at + 1) * stride];
                    let output = &mut lines[y % kept * length..][..length];
                    self.along::<CHANNELS>(&mut line, output, |middle| read(bytes, middle));
                }
                next = (stop + radius).min(height);
                let (column, output) = (&mut column[..stop - start + 2 * radius], &mut output[..stop - start]);
                for at in (0..length).step_by(BLOCK) {
                    for (y, block) in (start as isize - radius as isize..).zip(&mut *column) {
                        let y = y.clamp(0, height as isize - 1) as usize;
                        *block = *part(&lines, y % kept * length + at);
                    }
                    self.down(column, output);
                    for (line, block) in finished.chunks_exact_mut(length).zip(&*output) {
                        line[at..at + BLOCK].copy_from_slice(block);
                    }
                }
                for (y, line) in (start - first..stop - first).zip(finished.chunks_exact(length)) {
                    write(&line[..self.width * CHANNELS], &mut band[y * stride..(y + 1) * stride]);
                }
            }
        });
    }

    fn line<const CHANNELS: usize>(&self) -> Vec<f32> {
        vec![0.0; (self.width * CHANNELS).next_multiple_of(BLOCK) + 2 * (self.weights.len() - 1) * CHANNELS]
    }

    fn along<const CHANNELS: usize>(&self, line: &mut [f32], output: &mut [f32], fill: impl FnOnce(&mut [f32])) {
        let side = (self.weights.len() - 1) * CHANNELS;
        let (left, rest) = line.split_at_mut(side);
        let (middle, right) = rest.split_at_mut(self.width * CHANNELS);
        fill(middle);
        left.as_chunks_mut::<CHANNELS>().0.fill(*middle.first_chunk().unwrap());
        right[..side].as_chunks_mut::<CHANNELS>().0.fill(*middle.last_chunk().unwrap());
        self.across::<CHANNELS>(line, output);
    }

    #[inline(never)]
    fn across<const CHANNELS: usize>(&self, line: &[f32], output: &mut [f32]) {
        let side = (self.weights.len() - 1) * CHANNELS;
        for (index, output) in output.as_chunks_mut().0.iter_mut().enumerate() {
            let at = side + index * BLOCK;
            let pairs = (1..self.weights.len()).map(|k| (part(line, at - k * CHANNELS), part(line, at + k * CHANNELS)));
            *output = self.sum(part(line, at), pairs);
        }
    }

    #[inline(never)]
    fn down(&self, column: &[Block], output: &mut [Block]) {
        let radius = self.weights.len() - 1;
        for (blocks, output) in column.windows(2 * radius + 1).zip(output) {
            let pairs = blocks[..radius].iter().rev().zip(&blocks[radius + 1..]);
            *output = self.sum(&blocks[radius], pairs);
        }
    }

    #[inline(always)]
    fn sum<'a>(&self, center: &Block, pairs: impl Iterator<Item = (&'a Block, &'a Block)>) -> Block {
        let mut sum = [0.0; BLOCK];
        for index in 0..BLOCK {
            sum[index] = center[index] * self.weights[0];
        }
        for (weight, (one, other)) in self.weights[1..].iter().zip(pairs) {
            for index in 0..BLOCK {
                sum[index] += (one[index] + other[index]) * weight;
            }
        }
        sum
    }

    fn ramp(&self) -> Vec<f32> {
        let denom = (2 * self.step * self.step) as f32;
        (0..self.step).map(|k| (2 * k + 1) as f32 / denom).collect()
    }

    pub fn downsample(&self, pixel: &mut impl FnMut(isize, isize) -> Ink, output: &mut [Ink]) {
        self.downsample_rows(0, pixel, output);
    }

    fn downsample_rows(&self, first: usize, pixel: &mut impl FnMut(isize, isize) -> Ink, output: &mut [Ink]) {
        let ramp = self.ramp();
        let (step, border, rows) = (self.step as isize, self.border as isize, output.len() / self.width);
        for row in 0..=rows {
            for dy in 0..self.step {
                let y = (first as isize + row as isize - 1 - border) * step + step / 2 + dy as isize;
                let mut carry = [0.0; 4];
                for column in 0..=self.width {
                    let left = (column as isize - 1 - border) * step + step / 2;
                    let mut sum = carry;
                    carry = [0.0; 4];
                    for dx in 0..self.step {
                        let sample = pixel(left + dx as isize, y);
                        sum = added(sum, sample, ramp[self.step - 1 - dx]);
                        carry = added(carry, sample, ramp[dx]);
                    }
                    if column == 0 {
                        continue;
                    }
                    if row > 0 {
                        let ink = &mut output[(row - 1) * self.width + column - 1];
                        *ink = added(*ink, sum, ramp[self.step - 1 - dy]);
                    }
                    if row < rows {
                        let ink = &mut output[row * self.width + column - 1];
                        *ink = added(*ink, sum, ramp[dy]);
                    }
                }
            }
        }
    }

    fn reduced(&self, pixels: &[u8], width: usize, height: usize, row_bytes: usize) -> Vec<Ink> {
        let (right, bottom) = (width as isize - 1, height as isize - 1);
        let mut grid = vec![[0.0; 4]; self.width * self.height];
        let rows = self.height.div_ceil(thread_count(width * height, self.height));
        share(grid.chunks_mut(rows * self.width).enumerate(), |(index, part)| {
            self.downsample_rows(
                index * rows,
                &mut |x, y| {
                    let at = (bottom - y.clamp(0, bottom)) as usize * row_bytes + x.clamp(0, right) as usize * 4;
                    rgba_to_ink(pixels[at], pixels[at + 1], pixels[at + 2], pixels[at + 3])
                },
                part,
            );
        });
        grid
    }

    fn enlarge(&self, grid: &[Ink], pixels: &mut [u8], width: usize, height: usize, row_bytes: usize) {
        let place = |index: usize, count: usize| {
            let value = ((index as f64 + 0.5) / self.step as f64 + self.border as f64 - 0.5).max(0.0);
            let low = (value as usize).min(count - 1);
            (low, (low + 1).min(count - 1), (value - low as f64) as f32)
        };
        let places: Vec<_> = (0..width).map(|x| place(x, self.width)).collect();
        let rows = height.div_ceil(thread_count(width * height, height));
        share(pixels.chunks_mut(rows * row_bytes).enumerate(), |(index, band)| {
            let mut lines = [(usize::MAX, vec![[0.0; 4]; width]), (usize::MAX, vec![[0.0; 4]; width])];
            for (offset, output) in band.chunks_exact_mut(row_bytes).enumerate() {
                let (top, bottom, part) = place(height - 1 - index * rows - offset, self.height);
                if lines[0].0 == bottom || lines[1].0 == top {
                    lines.swap(0, 1);
                }
                for ((known, line), row) in lines.iter_mut().zip([top, bottom]) {
                    if *known != row {
                        *known = row;
                        let source = &grid[row * self.width..(row + 1) * self.width];
                        for (ink, &(left, right, part)) in line.iter_mut().zip(&places) {
                            *ink = between(&source[left], &source[right], part);
                        }
                    }
                }
                let [(_, low), (_, high)] = &lines;
                for ((pixel, low), high) in output.as_chunks_mut().0.iter_mut().zip(low).zip(high) {
                    *pixel = between(low, high, part).map(level);
                }
            }
        });
    }
}

#[inline(always)]
fn part(line: &[f32], at: usize) -> &Block {
    line[at..at + BLOCK].first_chunk().unwrap()
}

#[inline(always)]
fn added(sum: Ink, ink: Ink, weight: f32) -> Ink {
    std::array::from_fn(|channel| sum[channel] + ink[channel] * weight)
}

#[inline(always)]
fn between(from: &Ink, to: &Ink, part: f32) -> Ink {
    std::array::from_fn(|channel| from[channel] + (to[channel] - from[channel]) * part)
}

#[inline(always)]
fn level(value: f32) -> u8 {
    const WHOLE: f32 = 8_388_608.0;
    let value = (value * 255.0).clamp(0.0, 255.0);
    let even = value + WHOLE - WHOLE;
    let nearest = if value - even == 0.5 { even + 1.0 } else { even };
    (nearest + WHOLE).to_bits() as u8
}

fn is_opaque(line: &[u8]) -> bool {
    line.as_chunks::<4>().0.iter().fold(255, |all, pixel| all & pixel[3]) == 255
}

fn read(bytes: &[u8], line: &mut [f32]) {
    for (ink, &[red, green, blue, alpha]) in line.as_chunks_mut().0.iter_mut().zip(bytes.as_chunks().0) {
        *ink = rgba_to_ink(red, green, blue, alpha);
    }
}

fn read_opaque(bytes: &[u8], line: &mut [f32]) {
    for (color, &[red, green, blue, _]) in line.as_chunks_mut().0.iter_mut().zip(bytes.as_chunks().0) {
        *color = [red, green, blue].map(|byte| BYTE_TO_F32[usize::from(byte)]);
    }
}

fn write(line: &[f32], bytes: &mut [u8]) {
    for (pixel, ink) in bytes.as_chunks_mut::<4>().0.iter_mut().zip(line.as_chunks().0) {
        *pixel = ink.map(level);
    }
}

fn write_opaque(line: &[f32], bytes: &mut [u8]) {
    for (pixel, &[red, green, blue]) in bytes.as_chunks_mut().0.iter_mut().zip(line.as_chunks().0) {
        *pixel = [level(red), level(green), level(blue), 255];
    }
}
