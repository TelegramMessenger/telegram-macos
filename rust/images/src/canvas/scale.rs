use std::ops::Range;

const MOST_LINES: usize = 257;
const SHIFT: u32 = 63;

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
            let sums = if is_begun { &mut *begun } else { &mut *ended };
            sums.resize(self.target.0, [0; 4]);
            while next < end {
                let last = end.min(next + MOST_LINES);
                for index in next..last {
                    draw(index, line);
                    let pixels = columns.as_flattened_mut().iter_mut().zip(&*line);
                    if index == next {
                        pixels.for_each(|(sum, &value)| *sum = u16::from(value));
                    } else {
                        pixels.for_each(|(sum, &value)| *sum += u16::from(value));
                    }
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
        let mut rest = columns;
        for (sum, &width) in sums.iter_mut().zip(&self.widths) {
            let (pixels, tail) = rest.split_at(width);
            rest = tail;
            let mut row = [0_u32; 4];
            for pixel in pixels {
                for (row, &value) in row.iter_mut().zip(pixel) {
                    *row += u32::from(value);
                }
            }
            for (sum, row) in sum.iter_mut().zip(row) {
                *sum += u64::from(row);
            }
        }
    }

    fn divide(&self, sums: &[Sum], lines: usize, output: &mut [u8]) {
        let narrow = self.source.0 / self.target.0;
        let shares = [narrow, narrow + 1].map(|width| u128::from((1 << SHIFT) / (width * lines) as u64 + 1));
        for ((pixel, sum), &width) in output.as_chunks_mut::<4>().0.iter_mut().zip(sums).zip(&self.widths) {
            let share = shares[usize::from(width > narrow)];
            *pixel = sum.map(|sum| ((u128::from(sum) * share) >> SHIFT) as u8);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Part, Scaler};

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
    fn a_pixel_is_the_mean_of_its_part_wherever_the_lines_are_cut() {
        let sizes = [((40, 700), (13, 1)), ((40, 700), (40, 2)), ((41, 700), (1, 333)), ((33, 90), (32, 89))];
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
