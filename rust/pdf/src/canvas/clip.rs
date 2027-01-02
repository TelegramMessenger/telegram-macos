use super::{Area, Canvas, Covers, bounds};
use crate::budget::{Budget, Hold};
use path_raster::{Contours, Point};
use std::sync::Arc;

#[derive(Clone, Default)]
pub(crate) struct Clip {
    pub left: usize,
    pub top: usize,
    pub right: usize,
    pub bottom: usize,
    mask: Option<Arc<Mask>>,
}

struct Mask {
    data: Data,
    _hold: Hold,
}

struct Run {
    left: u32,
    right: u32,
    alpha: u8,
}

enum Data {
    Dense(Vec<u8>),
    Runs { rows: Vec<u32>, spans: Vec<Run> },
}

#[derive(Clone, Copy)]
pub(super) enum Opacity<'a> {
    Level(u8),
    Samples(&'a [u8]),
}

fn run_end(row: &[u8], start: usize, alpha: u8) -> usize {
    let mut right = start + 1;
    for _ in 0..4 {
        if right >= row.len() || row[right] != alpha {
            return right;
        }
        right += 1;
    }
    let target = u128::from_le_bytes([alpha; 16]);
    while let Some(chunk) = row[right..].first_chunk::<16>() {
        let diff = u128::from_le_bytes(*chunk) ^ target;
        if diff != 0 {
            return right + (diff.trailing_zeros() >> 3) as usize;
        }
        right += 16;
    }
    while right < row.len() && row[right] == alpha {
        right += 1;
    }
    right
}

impl Data {
    fn pack(bytes: Vec<u8>, width: usize) -> Self {
        if width < 64 {
            return Self::Dense(bytes);
        }
        let mut rows = Vec::with_capacity(bytes.len() / width + 1);
        let mut spans = Vec::new();
        rows.push(0);
        for row in bytes.chunks_exact(width) {
            let mut left = 0;
            while left < width {
                let alpha = row[left];
                let right = run_end(row, left, alpha);
                if alpha != 0 {
                    spans.push(Run { left: left as u32, right: right as u32, alpha });
                    if spans.len() > bytes.len() / 24 {
                        return Self::Dense(bytes);
                    }
                }
                left = right;
            }
            rows.push(spans.len() as u32);
        }
        Self::Runs { rows, spans }
    }
}

impl Clip {
    pub fn new(left: usize, top: usize, right: usize, bottom: usize) -> Self {
        Self { left, top, right: right.max(left), bottom: bottom.max(top), mask: None }
    }

    pub fn width(&self) -> usize {
        self.right - self.left
    }

    pub fn is_empty(&self) -> bool {
        self.left >= self.right || self.top >= self.bottom
    }

    pub(super) fn masked(&self) -> bool {
        self.mask.is_some()
    }

    pub(super) fn segments(&self, x: usize, y: usize, len: usize, mut visit: impl FnMut(usize, usize, Opacity<'_>)) {
        let Some(mask) = &self.mask else {
            visit(0, len, Opacity::Level(255));
            return;
        };
        let (left, row) = (x - self.left, y - self.top);
        match &mask.data {
            Data::Dense(bytes) => {
                let at = row * self.width() + left;
                visit(0, len, Opacity::Samples(&bytes[at..at + len]));
            }
            Data::Runs { rows, spans } => {
                let runs = &spans[rows[row] as usize..rows[row + 1] as usize];
                let first = runs.partition_point(|run| run.right as usize <= left);
                for run in &runs[first..] {
                    if run.left as usize >= left + len {
                        break;
                    }
                    let from = (run.left as usize).max(left);
                    let to = (run.right as usize).min(left + len);
                    visit(from - left, to - from, Opacity::Level(run.alpha));
                }
            }
        }
    }

    fn with_mask(mut self, bytes: Vec<u8>, hold: Hold) -> Self {
        self.mask = Some(Arc::new(Mask { data: Data::pack(bytes, self.width()), _hold: hold }));
        self
    }

    fn meeting(&self, area: Area, budget: &mut Budget<'_>) -> Self {
        let part = Self::new(
            self.left.max(area.left),
            self.top.max(area.top),
            self.right.min(area.right),
            self.bottom.min(area.bottom),
        );
        if !self.masked() || part.is_empty() {
            return part;
        }
        let width = part.width();
        let size = width * (part.bottom - part.top);
        let Some(hold) = budget.hold(size) else { return Self::default() };
        if !budget.spend(size) {
            return Self::default();
        }
        let mut bytes = vec![0; size];
        for (y, row) in (part.top..part.bottom).zip(bytes.chunks_exact_mut(width)) {
            self.segments(part.left, y, width, |offset, len, alpha| {
                let out = &mut row[offset..offset + len];
                match alpha {
                    Opacity::Level(value) => out.fill(value),
                    Opacity::Samples(values) => out.copy_from_slice(values),
                }
            });
        }
        part.with_mask(bytes, hold)
    }
}

fn axis_box(points: &[Point]) -> Option<[f64; 4]> {
    let &[a, b, c, d, ref rest @ ..] = points else { return None };
    if !(rest.is_empty() || rest == [a]) {
        return None;
    }
    let near = |a: f64, b: f64| (a - b).abs() < 1e-6;
    if !(near(a[1], b[1]) && near(b[0], c[0]) && near(c[1], d[1]) && near(d[0], a[0])
        || near(a[0], b[0]) && near(b[1], c[1]) && near(c[0], d[0]) && near(d[1], a[1]))
    {
        return None;
    }
    let mut sides = [a[0], a[1], a[0], a[1]];
    for [x, y] in [b, c, d] {
        sides[0] = sides[0].min(x);
        sides[1] = sides[1].min(y);
        sides[2] = sides[2].max(x);
        sides[3] = sides[3].max(y);
    }
    Some(sides)
}

impl Canvas {
    pub fn clip(&mut self, polygons: &Contours, even_odd: bool, clip: &Clip, budget: &mut Budget<'_>) -> Clip {
        let Some(area) = bounds(polygons, clip) else { return Clip::default() };
        let part = clip.meeting(area, budget);
        if polygons.len() == 1
            && let Some([left, top, right, bottom]) = axis_box(polygons.points())
        {
            return part.meeting(
                Area {
                    left: ((left + 0.01).floor() as usize).min(self.width),
                    top: ((top + 0.01).floor() as usize).min(self.height),
                    right: ((right - 0.01).ceil() as usize).min(self.width),
                    bottom: ((bottom - 0.01).ceil() as usize).min(self.height),
                },
                budget,
            );
        }
        let size = part.width() * (part.bottom - part.top);
        if part.is_empty() {
            return Clip::default();
        }
        let Some(hold) = budget.hold(size) else { return Clip::default() };
        if !budget.spend(size) {
            return Clip::default();
        }
        let mut values = vec![0; size];
        self.raster.scan(polygons, even_odd, area, 0, budget, |span, _| {
            let start = (span.y - part.top) * part.width() + span.x - part.left;
            part.segments(span.x, span.y, span.len, |offset, len, alpha| {
                let out = &mut values[start + offset..start + offset + len];
                if let (Covers::Uniform(cover), Opacity::Level(value)) = (span.covers, alpha) {
                    out.fill((cover.min(1.0) * f32::from(value)).round() as u8);
                } else {
                    for (i, byte) in out.iter_mut().enumerate() {
                        let cover = match span.covers {
                            Covers::Uniform(cover) => cover,
                            Covers::Cells(cells) => cells[offset + i],
                        };
                        let value = match alpha {
                            Opacity::Level(value) => value,
                            Opacity::Samples(samples) => samples[i],
                        };
                        *byte = (cover.min(1.0) * f32::from(value)).round() as u8;
                    }
                }
            });
        });
        part.with_mask(values, hold)
    }
}

#[cfg(test)]
mod tests {
    use super::{Data, Run, run_end};

    fn pack_reference(bytes: &[u8], width: usize) -> Result<(Vec<u32>, Vec<(u32, u32, u8)>), &[u8]> {
        if width < 64 {
            return Err(bytes);
        }
        let mut rows = Vec::with_capacity(bytes.len() / width + 1);
        let mut spans = Vec::new();
        rows.push(0);
        for row in bytes.chunks_exact(width) {
            let mut left = 0;
            while left < width {
                let alpha = row[left];
                let mut right = left + 1;
                while right < width && row[right] == alpha {
                    right += 1;
                }
                if alpha != 0 {
                    spans.push((left as u32, right as u32, alpha));
                    if spans.len() > bytes.len() / 24 {
                        return Err(bytes);
                    }
                }
                left = right;
            }
            rows.push(spans.len() as u32);
        }
        Ok((rows, spans))
    }

    #[test]
    fn run_end_and_pack_match_byte_scan_across_prefix_chunk_and_tail_boundaries() {
        for alpha in [0u8, 1, 127, 254, 255] {
            let other = alpha.wrapping_add(1);
            for len in 1..=64 {
                let full = vec![alpha; len];
                assert_eq!(run_end(&full, 0, alpha), len, "full alpha={alpha} len={len}");
                for run_len in 1..=len {
                    let mut row = vec![alpha; len];
                    if run_len < len {
                        row[run_len] = other;
                    }
                    assert_eq!(run_end(&row, 0, alpha), run_len, "alpha={alpha} len={len} run={run_len}");
                    if run_len + 1 < len {
                        row[run_len + 1] = alpha;
                        assert_eq!(run_end(&row, 0, alpha), run_len, "gap alpha={alpha} len={len} run={run_len}");
                    }
                }
            }
        }
        let mut masks = vec![
            (63, vec![255u8; 63 * 4]),
            (64, vec![0u8; 64 * 8]),
            (64, vec![255u8; 64 * 8]),
            (103, {
                let mut v = vec![0u8; 103 * 16];
                for y in 0..16 {
                    let row = &mut v[y * 103..(y + 1) * 103];
                    row[..y].fill(0);
                    let mid = y + 1 + (y * 3) % 45;
                    row[y..mid].fill(1 + (y as u8).wrapping_mul(17) % 254);
                    let tail = (mid + y % 12).min(103);
                    row[mid..tail].fill(255);
                }
                v
            }),
            (128, (0..128 * 8).map(|i| if i % 2 == 0 { 1 } else { 255 }).collect()),
        ];
        masks.push((
            97,
            (0..97 * 20)
                .map(|i| {
                    let x = i % 97;
                    let y = i / 97;
                    if x < 10 || x >= 87 {
                        0
                    } else if x == 10 + (y % 5) {
                        (y * 13 + 7) as u8
                    } else {
                        255
                    }
                })
                .collect(),
        ));
        for (width, bytes) in masks {
            let expected = pack_reference(&bytes, width);
            match (Data::pack(bytes.clone(), width), expected) {
                (Data::Dense(actual), Err(expected)) => assert_eq!(actual.as_slice(), expected, "width={width}"),
                (Data::Runs { rows, spans }, Ok((exp_rows, exp_spans))) => {
                    let actual_spans: Vec<_> =
                        spans.into_iter().map(|Run { left, right, alpha }| (left, right, alpha)).collect();
                    assert_eq!(rows, exp_rows, "rows width={width}");
                    assert_eq!(actual_spans, exp_spans, "spans width={width}");
                }
                _ => panic!("variant mismatch for width={width}"),
            }
        }
    }
}
