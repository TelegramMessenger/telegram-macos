use std::cmp::Ordering;

use crate::finder::{Corners, FinderPattern, Runs};
use crate::message::QrMessage;
use crate::picture::QrPicture;
use crate::projection::{Line, Projection};
use crate::version::QrVersion;
use crate::{QrPoint, swift_max_f64, swift_min_f64};

const PARALLEL_MODULES: usize = 1 << 14;
const PIXELS_PER_MODULE: f64 = 4.0;
const MINIMUM_TIMING: f64 = 0.55;
const MINIMUM_ALIGNMENT_EDGES: usize = 13;
const ALIGNMENT_EDGES: [(f64, f64); 8] =
    [(0.5, 0.0), (1.5, -1.0), (1.5, 0.0), (1.5, 1.0), (-0.5, 0.0), (-1.5, -1.0), (-1.5, 0.0), (-1.5, 1.0)];
const SAMPLE_OFFSETS: [QrPoint; 5] = [
    QrPoint::new(0.5, 0.5),
    QrPoint::new(0.3, 0.5),
    QrPoint::new(0.7, 0.5),
    QrPoint::new(0.5, 0.3),
    QrPoint::new(0.5, 0.7),
];

pub(crate) struct Grid<'a> {
    version: QrVersion,
    picture: &'a QrPicture,
    is_light: bool,
    modules: Projection,
    places: Projection,
    shifts: Vec<QrPoint>,
    finders: [QrPoint; 3],
}

pub(crate) struct Footprint {
    modules: Projection,
    size: f64,
}

impl Footprint {
    pub(crate) fn contains(&self, place: QrPoint) -> bool {
        let module = self.modules.apply(place);
        module.x > 0.0 && module.y > 0.0 && module.x < self.size && module.y < self.size
    }
}

struct Ring {
    edges: Vec<(QrPoint, f64)>,
    module: f64,
}

impl Ring {
    fn new(pattern: FinderPattern, along: QrPoint, beside: QrPoint, picture: &QrPicture) -> Option<Self> {
        let step = along.mul_scalar(pattern.module / 4.0);
        let neg_step = step.neg();
        let mut edges = Vec::with_capacity(18);
        let mut modules_sum = 0.0f64;
        let mut modules_count = 0usize;
        for offset in [-0.7, 0.0, 0.7] {
            let start = pattern.center.add(beside.mul_scalar(offset * pattern.module));
            let Some(after) = picture_edges_from(picture, start, step, pattern.is_light) else {
                continue;
            };
            let Some(before) = picture_edges_from(picture, start, neg_step, pattern.is_light) else {
                continue;
            };
            let Some(runs) = Runs::new((-before.2, -before.1, -before.0, after.0, after.1, after.2)) else {
                continue;
            };
            modules_sum += (runs.module * pattern.module) / 4.0;
            modules_count += 1;
            for (distance, edge_offset) in [
                (-before.2, -3.5),
                (-before.1, -2.5),
                (-before.0, -1.5),
                (after.0, 1.5),
                (after.1, 2.5),
                (after.2, 3.5),
            ] {
                edges.push((start.add(step.mul_scalar(distance)), edge_offset));
            }
        }
        if modules_count == 0 {
            return None;
        }
        Some(Self { edges, module: modules_sum / modules_count as f64 })
    }
}

fn picture_edges_from(picture: &QrPicture, start: QrPoint, step: QrPoint, is_light: bool) -> Option<(f64, f64, f64)> {
    let mut previous = picture.difference_point(start);
    if (previous < 0.0) == is_light {
        return None;
    }
    let mut count = 0usize;
    let mut found = (0.0f64, 0.0, 0.0);
    let max_x = picture.width as f64 * picture.scale;
    let max_y = picture.height() as f64 * picture.scale;
    for index in 1..=40 {
        let place = start.add(step.mul_scalar(index as f64));
        if !(place.x >= 0.0 && place.y >= 0.0 && place.x < max_x && place.y < max_y) {
            return if count == 2 { Some((found.1, found.2, index as f64 - 0.5)) } else { None };
        }
        let next = picture.difference_point(place);
        if (next < 0.0) != (previous < 0.0) {
            let denom = swift_max_f64(1e-9, previous.abs() + next.abs());
            found = (found.1, found.2, (index - 1) as f64 + previous.abs() / denom);
            count += 1;
            if count == 3 {
                return Some(found);
            }
        }
        previous = next;
    }
    None
}

impl<'a> Grid<'a> {
    pub(crate) fn version(&self) -> &QrVersion {
        &self.version
    }

    pub(crate) fn new(corners: Corners, levels: &'a [QrPicture]) -> Option<Self> {
        let patterns = [corners.first, corners.right, corners.below];
        let module = swift_min_f64(swift_min_f64(patterns[0].module, patterns[1].module), patterns[2].module);
        let is_light = corners.first.is_light;
        let picture =
            levels.iter().rfind(|level| level.scale * PIXELS_PER_MODULE <= module).or_else(|| levels.first())?;
        let across = corners.right.center.sub(corners.first.center);
        let down = corners.below.center.sub(corners.first.center);
        let width = across.norm_sq().sqrt();
        let height = down.norm_sq().sqrt();
        let across_unit = across.div_scalar(width);
        let down_unit = down.div_scalar(height);
        let mut rings: Vec<(Ring, Ring)> = Vec::with_capacity(3);
        for pattern in patterns {
            let rx = Ring::new(pattern, across_unit, down_unit, picture)?;
            let ry = Ring::new(pattern, down_unit, across_unit, picture)?;
            rings.push((rx, ry));
        }
        let columns = width / (rings[0].0.module * rings[1].0.module).sqrt();
        let rows = height / (rings[0].1.module * rings[2].1.module).sqrt();
        if !(10.0..=200.0).contains(&columns)
            || !(10.0..=200.0).contains(&rows)
            || !(swift_max_f64(columns, rows) < 1.4 * swift_min_f64(columns, rows))
        {
            return None;
        }
        let estimate = ((columns + rows) / 2.0 - 10.0) / 4.0;
        let nearest = estimate.round() as isize;
        let reach = 1 + nearest / 16;
        let mut numbers: Vec<isize> = (nearest - reach..=nearest + reach).collect();
        numbers.sort_by(|&a, &b| {
            let da = (a as f64 - estimate).abs();
            let db = (b as f64 - estimate).abs();
            da.partial_cmp(&db).unwrap_or(Ordering::Equal)
        });
        let mut lines = Vec::with_capacity(108);
        let mut best: Option<(Self, f64)> = None;
        for number in numbers {
            if number < 1 {
                continue;
            }
            let Some(version) = QrVersion::new(number as usize) else {
                continue;
            };
            let near = 3.5;
            let far = version.size() as f64 - near;
            lines.clear();
            for ((rx, _), center) in rings.iter().zip([near, far, near]) {
                for &(place, offset) in &rx.edges {
                    lines.push(Line { place, is_across: true, position: center + offset });
                }
            }
            for ((_, ry), center) in rings.iter().zip([near, near, far]) {
                for &(place, offset) in &ry.edges {
                    lines.push(Line { place, is_across: false, position: center + offset });
                }
            }
            let Some(candidate) = Self::from_lines(version, &lines, picture, is_light) else {
                continue;
            };
            let score = candidate.timing();
            if best.as_ref().is_none_or(|&(_, best_score)| score > best_score) {
                best = Some((candidate, score));
            }
        }
        let (mut grid, score) = best?;
        if !(score >= MINIMUM_TIMING) {
            return None;
        }
        grid.finders = patterns.map(|pattern| pattern.center);
        grid.align();
        Some(grid)
    }

    fn from_lines(version: QrVersion, lines: &[Line], picture: &'a QrPicture, is_light: bool) -> Option<Self> {
        let modules = Projection::from_lines(lines, version.size())?;
        let places = modules.inverse();
        let s = version.size() as f64;
        let depths = [
            places.depth(QrPoint::new(0.0, 0.0)),
            places.depth(QrPoint::new(s, 0.0)),
            places.depth(QrPoint::new(0.0, s)),
            places.depth(QrPoint::new(s, s)),
        ];
        if !(depths.iter().all(|&d| d > 0.0) || depths.iter().all(|&d| d < 0.0)) {
            return None;
        }
        Some(Self { version, picture, is_light, modules, places, shifts: Vec::new(), finders: [QrPoint::ZERO; 3] })
    }

    pub(crate) fn corner(&self, x: f64, y: f64) -> QrPoint {
        let module = QrPoint::new(x, y).mul_scalar(self.version.size() as f64);
        self.places.apply(module.add(self.shift(self.span(module.x), self.span(module.y))))
    }

    pub(crate) fn footprint(&self) -> Footprint {
        Footprint { modules: self.modules, size: self.version.size() as f64 }
    }

    #[inline(always)]
    fn value(&self, x: f64, y: f64) -> f64 {
        self.picture.value(self.places.apply(QrPoint::new(x, y)))
    }

    fn timing(&self) -> f64 {
        let size = self.version.size();
        let len = size - 14;
        let mut shares = [0.0f64; 2];
        for (dir, is_across) in [true, false].into_iter().enumerate() {
            let mut prev2 = if is_across { self.value(7.5, 6.5) } else { self.value(6.5, 7.5) };
            let mut prev1 = if is_across { self.value(8.5, 6.5) } else { self.value(6.5, 8.5) };
            let mut right = 0usize;
            for idx in 1..len - 1 {
                let pos = (7 + idx + 1) as f64 + 0.5;
                let next = if is_across { self.value(pos, 6.5) } else { self.value(6.5, pos) };
                let around = (prev2 + next) / 2.0;
                let ok = if (idx & 1) == usize::from(!self.is_light) { prev1 < around } else { prev1 > around };
                if ok {
                    right += 1;
                }
                prev2 = prev1;
                prev1 = next;
            }
            shares[dir] = right as f64 / (len - 2) as f64;
        }
        (shares[0] + shares[1]) / 4.0 + swift_max_f64(shares[0], shares[1]) / 2.0
    }

    fn align(&mut self) {
        let count = self.version.centers().len();
        self.shifts = Vec::with_capacity(count * count);
        for index in 0..count * count {
            let x = self.version.centers()[index % count];
            let y = self.version.centers()[index / count];
            let center = QrPoint::new(x as f64 + 0.5, y as f64 + 0.5);
            let left = if index % count > 0 { Some(self.shifts[index - 1]) } else { None };
            let above = if index >= count { Some(self.shifts[index - count]) } else { None };
            let near = left.or(above).unwrap_or(QrPoint::ZERO);
            let start = near.add(above.unwrap_or(near)).div_scalar(2.0);
            let shift = if self.version.is_corner(x, y) {
                QrPoint::ZERO
            } else {
                self.alignment_shift(center, start).unwrap_or(start)
            };
            self.shifts.push(shift);
        }
    }

    fn alignment_shift(&self, center: QrPoint, start: QrPoint) -> Option<QrPoint> {
        const REACH: usize = 4;
        const SIDE: usize = 2 * REACH + 9;
        let corner = center.add(start).add_scalar(-((REACH + 4) as f64) / 2.0);
        let mut values = [0.0f64; SIDE * SIDE];
        for (i, slot) in values.iter_mut().enumerate() {
            let offset = QrPoint::new((i % SIDE) as f64 / 2.0, (i / SIDE) as f64 / 2.0);
            *slot = self.picture.value(self.places.apply(corner.add(offset)));
        }
        let mut best_score = 6.0f64;
        let mut best_shift = start;
        let sign = if self.is_light { -1.0 } else { 1.0 };
        for y in 0..=2 * REACH {
            for x in 0..=2 * REACH {
                let mut light = 0.0f64;
                let mut dark = 0.0f64;
                for row in -2isize..=2 {
                    let row_base = (y as isize + row * 2 + 4) as usize * SIDE;
                    for col in -2isize..=2 {
                        let v = values[row_base + (x as isize + col * 2 + 4) as usize];
                        if row.abs().max(col.abs()) == 1 {
                            light += v;
                        } else {
                            dark += v;
                        }
                    }
                }
                let dist = ((x as isize - REACH as isize).abs() + (y as isize - REACH as isize).abs()) as f64 / 2.0;
                let score = (light / 8.0 - dark / 17.0) * sign - dist;
                if score > best_score {
                    best_score = score;
                    best_shift = start.add(QrPoint::new(
                        (x as isize - REACH as isize) as f64 / 2.0,
                        (y as isize - REACH as isize) as f64 / 2.0,
                    ));
                }
            }
        }
        let middle = center.add(best_shift);
        let mut offsets = QrPoint::ZERO;
        let mut count = 0usize;
        for (axis, beside) in
            [(QrPoint::new(1.0, 0.0), QrPoint::new(0.0, 1.0)), (QrPoint::new(0.0, 1.0), QrPoint::new(1.0, 0.0))]
        {
            let mut sum = 0.0f64;
            let mut found = 0usize;
            for &(distance, side) in &ALIGNMENT_EDGES {
                let place = middle.add(axis.mul_scalar(distance)).add(beside.mul_scalar(side));
                if let Some(offset) = self.edge_offset(place, axis, distance == 0.5 || distance == -1.5) {
                    sum += offset;
                    found += 1;
                }
            }
            count += found;
            offsets = offsets.add(axis.mul_scalar(sum / found.max(1) as f64));
        }
        if count >= MINIMUM_ALIGNMENT_EDGES { Some(best_shift.add(offsets)) } else { None }
    }

    fn edge_offset(&self, middle: QrPoint, axis: QrPoint, is_rising: bool) -> Option<f64> {
        let mut values = [0.0f64; 5];
        for (slot, &d) in values.iter_mut().zip([-0.5, -0.25, 0.0, 0.25, 0.5].iter()) {
            *slot = self.picture.value(self.places.apply(middle.add(axis.mul_scalar(d))));
        }
        let rise = values[4] - values[0];
        let target = (values[0] + values[4]) / 2.0;
        let signed_rise = if is_rising != self.is_light { rise } else { -rise };
        if !(signed_rise > 4.0) {
            return None;
        }
        for step in 1..=4 {
            if (values[step - 1] < target) != (values[step] < target) {
                let share = (target - values[step - 1]) / (values[step] - values[step - 1]);
                return Some(((step as f64 - 3.0) + share) / 4.0);
            }
        }
        None
    }

    fn span(&self, place: f64) -> (usize, f64) {
        let centers = self.version.centers();
        if centers.is_empty() {
            return (0, 0.0);
        }
        let next = (1..centers.len() - 1).find(|&i| centers[i] as f64 > place).unwrap_or(centers.len() - 1);
        let prev = centers[next - 1] as f64;
        let frac = ((place - 0.5) - prev) / (centers[next] - centers[next - 1]) as f64;
        (next, frac)
    }

    fn shift(&self, (column, across): (usize, f64), (row, down): (usize, f64)) -> QrPoint {
        let count = self.version.centers().len();
        if count == 0 {
            return QrPoint::ZERO;
        }
        let u0 = self.shifts[(row - 1) * count + column - 1];
        let u1 = self.shifts[(row - 1) * count + column];
        let l0 = self.shifts[row * count + column - 1];
        let l1 = self.shifts[row * count + column];
        let upper = u0.mul_scalar(1.0 - across).add(u1.mul_scalar(across));
        let lower = l0.mul_scalar(1.0 - across).add(l1.mul_scalar(across));
        upper.mul_scalar(1.0 - down).add(lower.mul_scalar(down))
    }

    pub(crate) fn message(&mut self) -> Option<(QrMessage, bool)> {
        let found = self.read();
        if found.is_some() || !self.version.centers().is_empty() {
            return found;
        }
        self.places = Projection::parallelogram(self.finders, self.version.size());
        self.modules = self.places.inverse();
        self.read()
    }

    fn read(&self) -> Option<(QrMessage, bool)> {
        let values = self.samples();
        if let Some(decoded) = self.decode_samples(&values) {
            return Some(decoded);
        }
        let sharp = self.sharpened(&values);
        self.decode_samples(&sharp)
    }

    fn decode_samples(&self, values: &[u8]) -> Option<(QrMessage, bool)> {
        let size = self.version.size();
        let thresholds = QrPicture::thresholds(values, size, None);
        let columns = size.div_ceil(4);
        let total = size * size;
        let mut is_dark = vec![false; total];
        for (y, (row, dark)) in values.chunks_exact(size).zip(is_dark.chunks_exact_mut(size)).enumerate() {
            let limits = &thresholds[(y >> 2) * columns..][..columns];
            for ((block, dest), &limit) in row.chunks(4).zip(dark.chunks_mut(4)).zip(limits) {
                for (&value, bit) in block.iter().zip(dest) {
                    *bit = (value < limit) != self.is_light;
                }
            }
        }
        if let Some(message) = self.version.message(&is_dark) {
            return Some((message, false));
        }
        let mut transposed = vec![false; total];
        for (y, row) in transposed.chunks_exact_mut(size).enumerate() {
            for (bit, source) in row.iter_mut().zip(is_dark.chunks_exact(size)) {
                *bit = source[y];
            }
        }
        self.version.message(&transposed).map(|m| (m, true))
    }

    fn samples(&self) -> Vec<u8> {
        let size = self.version.size();
        let mut out = vec![0; size * size];
        let spans: Vec<_> = (0..size).map(|i| self.span(i as f64 + 0.5)).collect();
        let sample = |(y, row): (usize, &mut [u8])| {
            let vertical = spans[y];
            for (x, (value, &horizontal)) in row.iter_mut().zip(&spans).enumerate() {
                let corner = QrPoint::new(x as f64, y as f64);
                let module = corner.add(self.shift(horizontal, vertical));
                let mut sum = 0.0f64;
                for &offset in &SAMPLE_OFFSETS {
                    sum += self.picture.value(self.places.apply(module.add(offset)));
                }
                *value = (sum / 5.0) as u8;
            }
        };
        let workers = if out.len() >= PARALLEL_MODULES {
            std::thread::available_parallelism().map_or(1, usize::from).min(4)
        } else {
            1
        };
        if workers == 1 {
            out.chunks_exact_mut(size).enumerate().for_each(sample);
        } else {
            let rows = size.div_ceil(workers);
            crate::parts::share(out.chunks_mut(rows * size).enumerate(), |(part, band)| {
                (part * rows..).zip(band.chunks_exact_mut(size)).for_each(sample);
            });
        }
        out
    }

    fn sharpened(&self, samples: &[u8]) -> Vec<u8> {
        let size = self.version.size();
        let seen: Vec<i64> = samples.iter().map(|&v| i64::from(v) << 4).collect();
        let low = seen.iter().copied().min().unwrap_or(0);
        let high = seen.iter().copied().max().unwrap_or(0);
        let mut result = seen.clone();
        let mut blurred = vec![0i64; seen.len()];
        let mut scratch = vec![0i64; seen.len()];
        for _ in 0..8 {
            blurred.copy_from_slice(&result);
            QrPicture::spread_in_place(&mut blurred, &mut scratch, size, 2);
            for i in 0..result.len() {
                result[i] = ((result[i] + seen[i]) - (blurred[i] >> 4)).clamp(low, high);
            }
        }
        result.into_iter().map(|v| (v >> 4) as u8).collect()
    }
}
