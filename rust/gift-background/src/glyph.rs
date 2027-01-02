use std::ops::Range;

use crate::geometry::{Canvas, ceil, covering, floor};
use crate::paint::Tint;
use crate::{Glyph, Pattern, Rect};

const GROUP: usize = 4;
const BAND: usize = 8;
const SMALLEST_FRAME: f64 = 1e-6;

struct Source {
    width: usize,
    height: usize,
    stride: usize,
    columns: Vec<f32>,
    filled: Vec<Range<usize>>,
}

impl Source {
    fn new(glyph: &Glyph) -> Option<Self> {
        let (width, height) = (glyph.width, glyph.height);
        if width.checked_mul(height) != Some(glyph.alpha.len()) || glyph.alpha.iter().all(|alpha| *alpha == 0) {
            return None;
        }
        let stride = height.next_multiple_of(BAND);
        let mut columns = vec![0.0; width * stride];
        let mut filled = vec![stride..0; width];
        let empty = vec![0; width];
        for (band, bytes) in glyph.alpha.chunks(BAND * width).enumerate() {
            let rows: [&[u8]; BAND] = std::array::from_fn(|row| bytes.get(row * width..(row + 1) * width).unwrap_or(&empty));
            let top = band * BAND;
            for (x, (column, filled)) in columns.chunks_exact_mut(stride).zip(&mut filled).enumerate() {
                let values = rows.map(|row| row[x]);
                if values != [0; BAND] {
                    column[top..][..BAND].copy_from_slice(&values.map(f32::from));
                    *filled = filled.start.min(top)..top + BAND;
                }
            }
        }
        Some(Self { width, height, stride, columns, filled })
    }

    fn rows(&self, columns: Range<usize>, within: &Range<usize>) -> Range<usize> {
        let rows = self.filled[columns]
            .iter()
            .fold(within.end..within.start, |rows, filled| rows.start.min(filled.start)..rows.end.max(filled.end));
        rows.start.max(within.start)..rows.end.min(within.end)
    }

    fn add(&self, line: &mut [f32], rows: &Range<usize>, start: usize, weights: &[f32]) {
        for (first, weights) in (start..).step_by(BAND).zip(weights.chunks(BAND)) {
            let rows = self.rows(first..first + weights.len(), rows);
            if rows.is_empty() {
                continue;
            }
            let columns = &self.columns[first * self.stride + rows.start..];
            let sums = &mut line[rows];
            match weights.len() {
                1 => add_columns::<1>(sums, columns, self.stride, weights),
                2 => add_columns::<2>(sums, columns, self.stride, weights),
                3 => add_columns::<3>(sums, columns, self.stride, weights),
                4 => add_columns::<4>(sums, columns, self.stride, weights),
                5 => add_columns::<5>(sums, columns, self.stride, weights),
                6 => add_columns::<6>(sums, columns, self.stride, weights),
                7 => add_columns::<7>(sums, columns, self.stride, weights),
                _ => add_columns::<8>(sums, columns, self.stride, weights),
            }
        }
    }
}

#[derive(Default)]
struct Taps {
    count: usize,
    spans: Vec<(f64, i64, i64)>,
    starts: Vec<usize>,
    weights: Vec<f32>,
}

impl Taps {
    fn fill(&mut self, start: f64, length: f64, size: usize, pixels: &Range<usize>) {
        let ratio = size as f64 / length;
        let reach = ratio.max(1.0);
        self.spans.clear();
        self.spans.extend(pixels.clone().map(|pixel| {
            let center = (pixel as f64 + 0.5 - start) * ratio - 0.5;
            (center, ceil(center - reach), floor(center + reach))
        }));
        let most = self.spans.iter().map(|(_, lower, upper)| upper - lower + 1).max().unwrap_or(1);
        self.count = (most.max(1) as usize).min(size);
        self.starts.clear();
        self.weights.clear();
        self.weights.resize(pixels.len() * self.count, 0.0);
        for ((center, lower, upper), weights) in self.spans.iter().zip(self.weights.chunks_exact_mut(self.count)) {
            let weight = |source: i64| reach - (source as f64 - center).abs();
            let total = (*lower..=*upper).fold(0.0, |sum, source| sum + weight(source));
            let first = (*lower).clamp(0, (size - self.count) as i64);
            self.starts.push(first as usize);
            if total > 0.0 {
                for (source, slot) in (first..).zip(weights) {
                    if (*lower..=*upper).contains(&source) {
                        *slot = (weight(source) / total) as f32;
                    }
                }
            }
        }
    }
}

struct Placed {
    left: f64,
    top: f64,
    width: f64,
    height: f64,
    columns: Range<usize>,
    rows: Range<usize>,
}

impl Placed {
    fn new(frame: &Rect, tint: &Tint, canvas: &Canvas) -> Option<Self> {
        let [left, top, width, height] = [frame.x, frame.y, frame.width, frame.height].map(|value| value * canvas.scale);
        if !(left.is_finite()
            && top.is_finite()
            && width.is_finite()
            && height.is_finite()
            && width > SMALLEST_FRAME
            && height > SMALLEST_FRAME)
        {
            return None;
        }
        let area = &tint.field.area;
        let columns = covering(left, left + width, canvas.width);
        let rows = covering(top, top + height, canvas.height);
        let columns = columns.start.max(area.columns.start)..columns.end.min(area.columns.end);
        let rows = rows.start.max(area.rows.start)..rows.end.min(area.rows.end);
        (!columns.is_empty() && !rows.is_empty()).then_some(Self { left, top, width, height, columns, rows })
    }

    fn overlaps(&self, other: &Self) -> bool {
        let meet = |a: &Range<usize>, b: &Range<usize>| a.start < b.end && b.start < a.end;
        meet(&self.columns, &other.columns) && meet(&self.rows, &other.rows)
    }
}

struct Mask {
    columns: Range<usize>,
    rows: Range<usize>,
    stride: usize,
    values: Vec<f32>,
}

impl Mask {
    fn reset(&mut self, glyphs: &[Placed]) {
        let first = &glyphs[0];
        (self.columns, self.rows) = glyphs.iter().fold((first.columns.clone(), first.rows.clone()), |(columns, rows), glyph| {
            (
                columns.start.min(glyph.columns.start)..columns.end.max(glyph.columns.end),
                rows.start.min(glyph.rows.start)..rows.end.max(glyph.rows.end),
            )
        });
        self.stride = self.columns.len() + GROUP;
        self.values.clear();
        self.values.resize(self.stride * self.rows.len(), 0.0);
    }
}

#[derive(Default)]
struct Resampler {
    horizontal: Taps,
    vertical: Taps,
    lines: Vec<f32>,
    group: Vec<[f32; GROUP]>,
}

impl Resampler {
    fn screen(&mut self, source: &Source, glyph: &Placed, alpha: f32, mask: &mut Mask) {
        self.horizontal.fill(glyph.left, glyph.width, source.width, &glyph.columns);
        self.vertical.fill(glyph.top, glyph.height, source.height, &glyph.rows);
        let column = source.stride;
        self.lines.resize(column * GROUP, 0.0);
        self.group.resize(column, [0.0; GROUP]);
        let left = glyph.columns.start - mask.columns.start;
        let stride = mask.stride;
        let mask = &mut mask.values[(glyph.rows.start - mask.rows.start) * stride..];
        let (Some(top), Some(bottom)) = (self.vertical.starts.first(), self.vertical.starts.last()) else { return };
        let needed = *top..*bottom + self.vertical.count;
        let count = self.horizontal.count;
        for (index, (starts, weights)) in
            self.horizontal.starts.chunks(GROUP).zip(self.horizontal.weights.chunks(GROUP * count)).enumerate()
        {
            let rows = source.rows(starts[0]..starts[starts.len() - 1] + count, &needed);
            if rows.is_empty() {
                continue;
            }
            for line in self.lines.chunks_exact_mut(column) {
                line[rows.clone()].fill(0.0);
            }
            for ((start, weights), line) in starts.iter().zip(weights.chunks_exact(count)).zip(self.lines.chunks_exact_mut(column)) {
                source.add(line, &rows, *start, weights);
            }
            join(&mut self.group, &self.lines, &rows);
            screen_rows(&self.group, &rows, &self.vertical, alpha, mask, stride, left + index * GROUP);
        }
    }
}

fn join(group: &mut [[f32; GROUP]], lines: &[f32], rows: &Range<usize>) {
    let [a, b, c, d]: [&[f32]; GROUP] = std::array::from_fn(|line| &lines[line * group.len()..][rows.clone()]);
    for ((((group, a), b), c), d) in group[rows.clone()].iter_mut().zip(a).zip(b).zip(c).zip(d) {
        *group = [a / 255.0, b / 255.0, c / 255.0, d / 255.0];
    }
}

fn screen_rows(group: &[[f32; GROUP]], rows: &Range<usize>, taps: &Taps, alpha: f32, mask: &mut [f32], stride: usize, first: usize) {
    for ((start, weights), line) in taps.starts.iter().zip(taps.weights.chunks_exact(taps.count)).zip(mask.chunks_exact_mut(stride)) {
        let filled = rows.start.max(*start)..rows.end.min(start + taps.count);
        if filled.is_empty() {
            continue;
        }
        let mut sums = [0.0; GROUP];
        for (group, weight) in group[filled.clone()].iter().zip(&weights[filled.start - start..]) {
            for lane in 0..GROUP {
                sums[lane] += group[lane] * weight;
            }
        }
        if let Some(values) = line[first..].first_chunk_mut::<GROUP>() {
            for lane in 0..GROUP {
                values[lane] += sums[lane] * alpha * (1.0 - values[lane]);
            }
        }
    }
}

fn add_columns<const N: usize>(sums: &mut [f32], columns: &[f32], stride: usize, weights: &[f32]) {
    let rows = sums.len();
    let lines: [&[f32]; N] = std::array::from_fn(|tap| &columns[tap * stride..][..rows]);
    let weights: [f32; N] = std::array::from_fn(|tap| weights[tap]);
    for (row, slot) in sums.iter_mut().enumerate() {
        let mut sum = *slot;
        for tap in 0..N {
            sum += lines[tap][row] * weights[tap];
        }
        *slot = sum;
    }
}

fn group_overlapping(glyphs: &mut [Placed]) -> Vec<Range<usize>> {
    let mut visited = vec![false; glyphs.len()];
    let mut order = Vec::with_capacity(glyphs.len());
    let mut ranges = Vec::new();
    let mut stack = Vec::new();
    for start in 0..glyphs.len() {
        if visited[start] {
            continue;
        }
        let begin = order.len();
        visited[start] = true;
        stack.push(start);
        while let Some(current) = stack.pop() {
            order.push(current);
            for next in 0..glyphs.len() {
                if !visited[next] && glyphs[current].overlaps(&glyphs[next]) {
                    visited[next] = true;
                    stack.push(next);
                }
            }
        }
        order[begin..].sort_unstable();
        ranges.push(begin..order.len());
    }
    if ranges.len() == 1 {
        return ranges;
    }
    let mut placed: Vec<Option<Placed>> = glyphs.iter().map(|g| Some(Placed {
        left: g.left,
        top: g.top,
        width: g.width,
        height: g.height,
        columns: g.columns.clone(),
        rows: g.rows.clone(),
    })).collect();
    for (slot, index) in glyphs.iter_mut().zip(order) {
        if let Some(item) = placed[index].take() {
            *slot = item;
        }
    }
    ranges
}

pub fn pattern(bgra: &mut [u8], bytes_per_row: usize, canvas: &Canvas, pattern: &Pattern, tint: &Tint) {
    let Some(source) = Source::new(&pattern.glyph) else { return };
    let mut glyphs: Vec<Placed> = pattern.frames.iter().filter_map(|frame| Placed::new(frame, tint, canvas)).collect();
    if glyphs.is_empty() {
        return;
    }
    let overlapping = glyphs.iter().enumerate().any(|(index, glyph)| glyphs[..index].iter().any(|other| glyph.overlaps(other)));
    let mut resampler = Resampler::default();
    let mut mask = Mask { columns: 0..0, rows: 0..0, stride: 0, values: Vec::new() };
    let mut steps = Vec::new();
    let ranges: Vec<Range<usize>> = if overlapping { group_overlapping(&mut glyphs) } else { Vec::new() };
    let range_count = if overlapping { ranges.len() } else { glyphs.len() };
    for idx in 0..range_count {
        let range = if overlapping { ranges[idx].clone() } else { idx..idx + 1 };
        let group = &glyphs[range];
        mask.reset(group);
        for glyph in group {
            resampler.screen(&source, glyph, pattern.glyph_alpha as f32, &mut mask);
        }
        let col_start = mask.columns.start;
        let col_end = mask.columns.end;
        for (row, coverage) in mask.rows.clone().zip(mask.values.chunks_exact_mut(mask.stride)) {
            let corners = canvas.corners.row(row);
            let part = tint.field.area.row(row, &corners);
            if part.vertical == 0.0 {
                continue;
            }
            if part.solid.start > col_start || part.solid.end < col_end {
                let left_end = part.solid.start.min(col_end);
                let right_start = part.solid.end.max(col_start);
                for column in (col_start..left_end).chain(right_start..col_end) {
                    let value = &mut coverage[column - col_start];
                    *value = *value * part.vertical * corners.coverage(column) * tint.field.area.horizontal(column);
                }
            }
            let Some(first) = coverage.iter().position(|value| *value > 0.0) else { continue };
            let last = coverage.iter().rposition(|value| *value > 0.0).unwrap_or(first);
            let start = col_start + first;
            let count = (last + 1 - first).next_multiple_of(GROUP).min(coverage.len() - first).min(canvas.width - start);
            let (pixels, _) = bgra[row * bytes_per_row..][..canvas.width * 4].as_chunks_mut::<4>();
            tint.blend(&mut pixels[start..start + count], start, tint.field.square(row), &coverage[first..first + count], &mut steps);
        }
    }
}
