use std::ops::Range;

const MOST_LINES: usize = 257;
const SHIFT: u32 = 63;
const TINY_SHIFT: u32 = 24;
const TINY_LIMIT: usize = 256;
const FAST_SHIFT: u32 = 40;
const FAST_LIMIT: usize = 65_663;

type Sum = [u64; 4];

pub struct Scaler {
    source: (usize, usize),
    target: (usize, usize),
    widths: Vec<usize>,
    sums: Vec<Sum>,
    output: Vec<u8>,
    line: usize,
}

#[derive(Default)]
pub struct Part {
    line: Vec<u8>,
    columns: Vec<[u16; 4]>,
    begun: Vec<Sum>,
    rows: Vec<u8>,
    ended: Vec<Sum>,
}

impl Scaler {
    pub fn new(source: (usize, usize), target: (usize, usize)) -> Self {
        let edge = |column: usize| column * source.0 / target.0;
        let kept = if source == target { 0 } else { target.0 };
        Self {
            source,
            target,
            widths: (0..kept).map(|column| edge(column + 1) - edge(column)).collect(),
            sums: vec![[0; 4]; kept],
            output: vec![0; kept * 4],
            line: 0,
        }
    }

    pub fn is_whole(&self) -> bool {
        self.source == self.target
    }

    fn row(&self, line: usize) -> Range<usize> {
        let (source, target) = (self.source.1, self.target.1);
        let row = ((line + 1) * target - 1) / source;
        row * source / target..(row + 1) * source / target
    }

    pub fn shrink(&self, lines: Range<usize>, part: &mut Part, mut draw: impl FnMut(usize, &mut [u8])) {
        let Part { line, columns, begun, rows, ended } = part;
        line.resize(self.source.0 * 4, 0);
        columns.resize(self.source.0, [0; 4]);
        begun.clear();
        rows.clear();
        ended.clear();
        let mut next = lines.start;
        while next < lines.end {
            let row = self.row(next);
            let end = row.end.min(lines.end);
            let is_begun = row.start < next;
            if !is_begun && row.end == end && end - next <= MOST_LINES {
                draw(next, line);
                accumulate_first(columns, line);
                for index in next + 1..end {
                    draw(index, line);
                    accumulate_next(columns, line);
                }
                let from = rows.len();
                rows.resize(from + self.target.0 * 4, 0);
                self.gather_divide(columns, row.len(), &mut rows[from..]);
                next = end;
                continue;
            }
            let sums = if is_begun { &mut *begun } else { &mut *ended };
            sums.resize(self.target.0, [0; 4]);
            while next < end {
                let last = end.min(next + MOST_LINES);
                draw(next, line);
                accumulate_first(columns, line);
                for index in next + 1..last {
                    draw(index, line);
                    accumulate_next(columns, line);
                }
                self.gather(columns, sums);
                next = last;
            }
            if !is_begun && row.end == end {
                let from = rows.len();
                rows.resize(from + self.target.0 * 4, 0);
                self.divide(ended, row.len(), &mut rows[from..]);
                ended.clear();
            }
        }
    }

    pub fn join(&mut self, lines: usize, part: &Part, mut emit: impl FnMut(&[u8])) {
        let row = self.row(self.line);
        self.line += lines;
        self.add(&part.begun);
        if !part.begun.is_empty() && row.end <= self.line {
            let mut output = std::mem::take(&mut self.output);
            self.divide(&self.sums, row.len(), &mut output);
            self.sums.fill([0; 4]);
            emit(&output);
            self.output = output;
        }
        part.rows.chunks_exact(self.target.0 * 4).for_each(emit);
        self.add(&part.ended);
    }

    fn add(&mut self, sums: &[Sum]) {
        for (sum, &value) in self.sums.as_flattened_mut().iter_mut().zip(sums.as_flattened()) {
            *sum += value;
        }
    }

    fn gather(&self, columns: &[[u16; 4]], sums: &mut [Sum]) {
        if self.source.0 == self.target.0 {
            for (sum, pixel) in sums.iter_mut().zip(columns) {
                sum[0] += u64::from(pixel[0]);
                sum[1] += u64::from(pixel[1]);
                sum[2] += u64::from(pixel[2]);
                sum[3] += u64::from(pixel[3]);
            }
            return;
        }
        let mut rest = columns;
        for (sum, &width) in sums.iter_mut().zip(&self.widths) {
            let (pixels, tail) = rest.split_at(width);
            rest = tail;
            let mut row = [0_u32; 4];
            for pixel in pixels {
                row[0] += u32::from(pixel[0]);
                row[1] += u32::from(pixel[1]);
                row[2] += u32::from(pixel[2]);
                row[3] += u32::from(pixel[3]);
            }
            sum[0] += u64::from(row[0]);
            sum[1] += u64::from(row[1]);
            sum[2] += u64::from(row[2]);
            sum[3] += u64::from(row[3]);
        }
    }

    fn gather_divide(&self, columns: &[[u16; 4]], lines: usize, output: &mut [u8]) {
        let narrow = self.source.0 / self.target.0;
        let out = output.as_chunks_mut::<4>().0;
        if self.source.0 == self.target.0 {
            if lines == 1 {
                for (dst, &src) in output.iter_mut().zip(columns.as_flattened()) {
                    *dst = src as u8;
                }
            } else if lines <= TINY_LIMIT {
                let share = tiny_share(lines);
                for (dst, &src) in output.iter_mut().zip(columns.as_flattened()) {
                    *dst = ((u32::from(src) * share) >> TINY_SHIFT) as u8;
                }
            } else if lines <= FAST_LIMIT {
                let share = fast_share(lines);
                for (dst, &src) in output.iter_mut().zip(columns.as_flattened()) {
                    *dst = ((u64::from(src) * share) >> FAST_SHIFT) as u8;
                }
            } else {
                let share = wide_share(lines);
                for (dst, &src) in output.iter_mut().zip(columns.as_flattened()) {
                    *dst = ((u128::from(src) * share) >> SHIFT) as u8;
                }
            }
            return;
        }
        let uniform = self.source.0 % self.target.0 == 0;
        let widest = narrow + usize::from(!uniform);
        if widest.saturating_mul(lines) <= TINY_LIMIT {
            let shares = [tiny_share(narrow * lines), tiny_share((narrow + 1) * lines)];
            if uniform {
                let share = shares[0];
                if narrow == 2 {
                    for (pixel, chunk) in out.iter_mut().zip(columns.as_chunks::<2>().0) {
                        *pixel = [0, 1, 2, 3].map(|c| {
                            (((u32::from(chunk[0][c]) + u32::from(chunk[1][c])) * share) >> TINY_SHIFT) as u8
                        });
                    }
                } else if narrow == 4 {
                    for (pixel, chunk) in out.iter_mut().zip(columns.as_chunks::<4>().0) {
                        *pixel = [0, 1, 2, 3].map(|c| {
                            let s = u32::from(chunk[0][c])
                                + u32::from(chunk[1][c])
                                + u32::from(chunk[2][c])
                                + u32::from(chunk[3][c]);
                            ((s * share) >> TINY_SHIFT) as u8
                        });
                    }
                } else {
                    for (pixel, chunk) in out.iter_mut().zip(columns.chunks_exact(narrow)) {
                        let row = sum_chunk_u32(chunk);
                        *pixel = row.map(|value| ((value * share) >> TINY_SHIFT) as u8);
                    }
                }
            } else if narrow == 1 {
                let (share0, share1) = (shares[0], shares[1]);
                let mut rest = columns;
                for (pixel, &width) in out.iter_mut().zip(&self.widths) {
                    if width == 1 {
                        let [first, tail @ ..] = rest else { break };
                        rest = tail;
                        *pixel = first.map(|value| ((u32::from(value) * share0) >> TINY_SHIFT) as u8);
                    } else {
                        let [first, second, tail @ ..] = rest else { break };
                        rest = tail;
                        *pixel = [0, 1, 2, 3].map(|c| {
                            (((u32::from(first[c]) + u32::from(second[c])) * share1) >> TINY_SHIFT) as u8
                        });
                    }
                }
            } else {
                let mut rest = columns;
                for (pixel, &width) in out.iter_mut().zip(&self.widths) {
                    let (chunk, tail) = rest.split_at(width);
                    rest = tail;
                    let row = sum_chunk_u32(chunk);
                    let share = shares[usize::from(width > narrow)];
                    *pixel = row.map(|value| ((value * share) >> TINY_SHIFT) as u8);
                }
            }
            return;
        }
        if widest.saturating_mul(lines) <= FAST_LIMIT {
            let shares = [fast_share(narrow * lines), fast_share((narrow + 1) * lines)];
            if uniform {
                let share = shares[0];
                for (pixel, chunk) in out.iter_mut().zip(columns.chunks_exact(narrow)) {
                    let row = sum_chunk_u32(chunk);
                    *pixel = row.map(|value| ((u64::from(value) * share) >> FAST_SHIFT) as u8);
                }
                return;
            }
            let mut rest = columns;
            for (pixel, &width) in out.iter_mut().zip(&self.widths) {
                let (chunk, tail) = rest.split_at(width);
                rest = tail;
                let row = sum_chunk_u32(chunk);
                let share = shares[usize::from(width > narrow)];
                *pixel = row.map(|value| ((u64::from(value) * share) >> FAST_SHIFT) as u8);
            }
            return;
        }
        let shares = [wide_share(narrow * lines), wide_share((narrow + 1) * lines)];
        let mut rest = columns;
        for (pixel, &width) in out.iter_mut().zip(&self.widths) {
            let (chunk, tail) = rest.split_at(width);
            rest = tail;
            let mut row = [0_u64; 4];
            for src in chunk {
                row[0] += u64::from(src[0]);
                row[1] += u64::from(src[1]);
                row[2] += u64::from(src[2]);
                row[3] += u64::from(src[3]);
            }
            let share = shares[usize::from(width > narrow)];
            *pixel = row.map(|value| ((u128::from(value) * share) >> SHIFT) as u8);
        }
    }

    fn divide(&self, sums: &[Sum], lines: usize, output: &mut [u8]) {
        let narrow = self.source.0 / self.target.0;
        let widest = narrow + usize::from(self.source.0 % self.target.0 != 0);
        if widest.saturating_mul(lines) <= FAST_LIMIT {
            let shares = [fast_share(narrow * lines), fast_share((narrow + 1) * lines)];
            for ((pixel, sum), &width) in output.as_chunks_mut::<4>().0.iter_mut().zip(sums).zip(&self.widths) {
                let share = shares[usize::from(width > narrow)];
                *pixel = sum.map(|sum| ((sum * share) >> FAST_SHIFT) as u8);
            }
            return;
        }
        let shares = [wide_share(narrow * lines), wide_share((narrow + 1) * lines)];
        for ((pixel, sum), &width) in output.as_chunks_mut::<4>().0.iter_mut().zip(sums).zip(&self.widths) {
            let share = shares[usize::from(width > narrow)];
            *pixel = sum.map(|sum| ((u128::from(sum) * share) >> SHIFT) as u8);
        }
    }
}

#[inline(always)]
fn sum_chunk_u32(chunk: &[[u16; 4]]) -> [u32; 4] {
    let mut row = [0_u32; 4];
    for src in chunk {
        row[0] += u32::from(src[0]);
        row[1] += u32::from(src[1]);
        row[2] += u32::from(src[2]);
        row[3] += u32::from(src[3]);
    }
    row
}

#[inline(always)]
fn tiny_share(count: usize) -> u32 {
    (1_u32 << TINY_SHIFT) / count.max(1) as u32 + 1
}

#[inline(always)]
fn fast_share(count: usize) -> u64 {
    (1_u64 << FAST_SHIFT) / count.max(1) as u64 + 1
}

#[inline(always)]
fn wide_share(count: usize) -> u128 {
    u128::from((1_u64 << SHIFT) / count.max(1) as u64 + 1)
}

fn accumulate_first(columns: &mut [[u16; 4]], line: &[u8]) {
    for (sum, &value) in columns.as_flattened_mut().iter_mut().zip(line) {
        *sum = u16::from(value);
    }
}

fn accumulate_next(columns: &mut [[u16; 4]], line: &[u8]) {
    for (sum, &value) in columns.as_flattened_mut().iter_mut().zip(line) {
        *sum += u16::from(value);
    }
}

#[cfg(test)]
mod tests {
    use super::{FAST_LIMIT, FAST_SHIFT, Part, TINY_LIMIT, TINY_SHIFT, Scaler, fast_share, tiny_share};

    fn pixel(x: usize, y: usize) -> [u8; 4] {
        let light = if y < 600 { 255 } else { (x * 31 + y * 17) as u8 };
        [light, (x * y) as u8, (x ^ y) as u8, 255]
    }

    fn mean(source: (usize, usize), target: (usize, usize), x: usize, y: usize) -> [u8; 4] {
        let columns = x * source.0 / target.0..(x + 1) * source.0 / target.0;
        let lines = y * source.1 / target.1..(y + 1) * source.1 / target.1;
        let count = columns.len() * lines.len();
        let pixels = || lines.clone().flat_map(|y| columns.clone().map(move |x| pixel(x, y)));
        std::array::from_fn(|channel| (pixels().map(|pixel| usize::from(pixel[channel])).sum::<usize>() / count) as u8)
    }

    #[test]
    fn reciprocal_shares_match_integer_division_at_boundaries() {
        for count in 1..=TINY_LIMIT {
            let share = tiny_share(count);
            for whole in 0..=255 {
                let low = (whole * count) as u32;
                let high = low + (count - 1) as u32;
                assert_eq!((low * share) >> TINY_SHIFT, whole as u32, "tiny low {count} {whole}");
                if whole < 255 {
                    assert_eq!((high * share) >> TINY_SHIFT, whole as u32, "tiny high {count} {whole}");
                }
            }
        }
        for count in [1, 2, 256, 257, 1024, 4096, 16_384, FAST_LIMIT - 1, FAST_LIMIT] {
            let share = fast_share(count);
            for whole in [0, 1, 127, 254, 255] {
                let low = (whole * count) as u64;
                assert_eq!((low * share) >> FAST_SHIFT, whole as u64, "fast low {count} {whole}");
                if whole < 255 {
                    let high = low + (count - 1) as u64;
                    assert_eq!((high * share) >> FAST_SHIFT, whole as u64, "fast high {count} {whole}");
                }
            }
        }
    }

    #[test]
    fn a_pixel_is_the_mean_of_its_part_wherever_the_lines_are_cut() {
        let sizes = [
            ((40, 700), (13, 1)),
            ((40, 700), (40, 2)),
            ((41, 700), (1, 333)),
            ((33, 90), (32, 89)),
            ((16, 16), (8, 8)),
            ((16, 16), (4, 4)),
            ((16, 16), (16, 4)),
            ((15, 16), (10, 8)),
            ((10, 10), (10, 10)),
        ];
        for (source, target) in sizes {
            let places = (0..target.1).flat_map(|y| (0..target.0).map(move |x| (x, y)));
            let expected: Vec<[u8; 4]> = places.map(|(x, y)| mean(source, target, x, y)).collect();
            for each in [1, 2, 7, 128, 700] {
                let mut scaler = Scaler::new(source, target);
                let mut part = Part::default();
                let mut output = Vec::new();
                for first in (0..source.1).step_by(each) {
                    let lines = first..source.1.min(first + each);
                    scaler.shrink(lines.clone(), &mut part, |y, line| {
                        for (x, output) in line.as_chunks_mut().0.iter_mut().enumerate() {
                            *output = pixel(x, y);
                        }
                    });
                    scaler.join(lines.len(), &part, |row| output.extend_from_slice(row));
                }
                assert!(output == expected.as_flattened(), "{source:?} {target:?} {each}");
            }
        }
    }
}
