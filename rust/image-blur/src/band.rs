use std::sync::Mutex;
use std::thread::Builder;

use crate::number::Number;

const LINES: usize = 4;
const BLOCK: usize = 32;

pub struct Picture {
    pub width: usize,
    pub height: usize,
    pub row_bytes: usize,
    pub half: usize,
}

struct Band<'a> {
    first: usize,
    rows: &'a mut [u8],
    before: Vec<u8>,
    after: Vec<u8>,
}

impl Picture {
    pub fn blur<Column, Sum>(&self, rows: &mut [u8], mean: impl Fn(Sum) -> u8 + Copy + Send + Sync)
    where
        Column: Number + From<u8>,
        Sum: Number + From<Column>,
    {
        let threads = crate::threads(self);
        let lines = self.height.div_ceil(threads).next_multiple_of(LINES);
        let mut bands: Vec<Band> = Vec::with_capacity(threads);
        for first in (0..self.height).step_by(lines) {
            let end = (first + lines).min(self.height);
            let mut before = vec![0; self.kept() * self.width * 4];
            for line in first.saturating_sub(self.half)..first {
                before[self.place(line)..][..self.width * 4].copy_from_slice(self.line(rows, line));
            }
            let mut after = Vec::with_capacity((self.height - end).min(self.half) * self.width * 4);
            for line in end..(end + self.half).min(self.height) {
                after.extend_from_slice(self.line(rows, line));
            }
            bands.push(Band { first, rows: &mut [], before, after });
        }
        for (band, rows) in bands.iter_mut().zip(rows.chunks_mut(lines * self.row_bytes)) {
            band.rows = rows;
        }
        let helpers = bands.len() - 1;
        let bands = Mutex::new(bands);
        let work = || {
            while let Some(mut band) = bands.lock().ok().and_then(|mut bands| bands.pop()) {
                self.blur_band::<Column, Sum>(&mut band, mean);
            }
        };
        std::thread::scope(|scope| {
            let _ = (0..helpers).try_for_each(|_| Builder::new().spawn_scoped(scope, work).map(drop));
            work();
        });
    }

    fn kept(&self) -> usize {
        self.half.min(self.height) + LINES
    }

    fn place(&self, line: usize) -> usize {
        line % self.kept() * self.width * 4
    }

    fn line<'a>(&self, rows: &'a [u8], line: usize) -> &'a [u8] {
        &rows[line * self.row_bytes..][..self.width * 4]
    }

    fn source<'a>(&self, band: &'a Band, written: usize, line: usize) -> &'a [u8] {
        let end = band.first + band.rows.len().div_ceil(self.row_bytes);
        if line < written {
            &band.before[self.place(line)..][..self.width * 4]
        } else if line < end {
            self.line(band.rows, line - band.first)
        } else {
            &band.after[(line - end) * self.width * 4..][..self.width * 4]
        }
    }

    fn blur_band<Column, Sum>(&self, band: &mut Band, mean: impl Fn(Sum) -> u8 + Copy)
    where
        Column: Number + From<u8>,
        Sum: Number + From<Column>,
    {
        let (row, half, last) = (self.width * 4, self.half, self.height - 1);
        let end = band.first + band.rows.len().div_ceil(self.row_bytes);
        let mut columns = vec![Column::ZERO; row * (LINES + 1)];
        let first = band.first;
        let mut add = |line: usize, count: usize| {
            for (column, &byte) in columns.iter_mut().zip(self.source(band, first, line)) {
                *column = column.plus(Column::from(byte).times(count));
            }
        };
        if half > first {
            add(0, half - first);
        }
        for line in first.saturating_sub(half)..=(first + half).min(last) {
            add(line, 1);
        }
        if first + half > last {
            add(last, first + half - last);
        }
        for top in (first..end).step_by(LINES) {
            let count = LINES.min(end - top);
            for index in 0..count {
                let line = top + index;
                if line + 1 == end {
                    break;
                }
                let entering = self.source(band, top, (line + half + 1).min(last));
                let leaving = self.source(band, top, line.saturating_sub(half));
                let (now, next) = columns[index * row..].split_at_mut(row);
                for (((next, now), &entering), &leaving) in next.iter_mut().zip(now).zip(entering).zip(leaving) {
                    *next = now.plus(Column::from(entering)).minus(Column::from(leaving));
                }
            }
            for line in top..top + count {
                let place = self.place(line);
                let source = &band.rows[(line - first) * self.row_bytes..][..row];
                band.before[place..place + row].copy_from_slice(source);
            }
            let rows = &mut band.rows[(top - first) * self.row_bytes..];
            for index in 0..count {
                let line = &mut rows[index * self.row_bytes..][..row];
                self.slide::<Column, Sum>(&columns[index * row..][..row], line, mean);
            }
            columns.copy_within(count * row.., 0);
        }
    }

    fn slide<Column, Sum>(&self, columns: &[Column], out: &mut [u8], mean: impl Fn(Sum) -> u8 + Copy)
    where
        Column: Number,
        Sum: Number + From<Column>,
    {
        let (columns, out) = (columns.as_chunks::<4>().0, out.as_chunks_mut::<4>().0);
        let (half, last) = (self.half, self.width - 1);
        let mut sum = [Sum::ZERO; 4];
        let mut add = |x: usize, count: usize| {
            for (sum, &column) in sum.iter_mut().zip(&columns[x]) {
                *sum = sum.plus(Sum::from(column).times(count));
            }
        };
        add(0, half + 1);
        for x in 1..=half.min(last) {
            add(x, 1);
        }
        add(last, half.saturating_sub(last));
        let mut sums = [[Sum::ZERO; 4]; BLOCK];
        let left = self.width.min(half);
        let right = last.saturating_sub(half).max(left);
        let (prefix, rest) = out.split_at_mut(left);
        let (middle, suffix) = rest.split_at_mut(right - left);
        for (x, out) in prefix.iter_mut().enumerate() {
            *out = sum.map(mean);
            let entering = &columns[(x + half + 1).min(last)];
            for channel in 0..4 {
                sum[channel] = sum[channel].plus(Sum::from(entering[channel])).minus(Sum::from(columns[0][channel]));
            }
        }
        for (block, out) in middle.chunks_mut(BLOCK).enumerate() {
            let (start, count) = (left + block * BLOCK, out.len());
            let (entering, leaving) = (&columns[start + half + 1..][..count], &columns[start - half..][..count]);
            let sums = &mut sums[..count];
            for ((step, entering), leaving) in sums.iter_mut().zip(entering).zip(leaving) {
                for channel in 0..4 {
                    step[channel] = Sum::from(entering[channel]).minus(Sum::from(leaving[channel]));
                }
            }
            for step in sums.iter_mut() {
                let next = [0, 1, 2, 3].map(|channel| sum[channel].plus(step[channel]));
                *step = std::mem::replace(&mut sum, next);
            }
            for (out, &sum) in out.as_flattened_mut().iter_mut().zip(sums.as_flattened()) {
                *out = mean(sum);
            }
        }
        for (x, out) in (right..).zip(suffix) {
            *out = sum.map(mean);
            let leaving = &columns[x - half];
            for channel in 0..4 {
                sum[channel] = sum[channel].plus(Sum::from(columns[last][channel])).minus(Sum::from(leaving[channel]));
            }
        }
    }
}
