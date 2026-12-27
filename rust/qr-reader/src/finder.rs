use crate::parts::share as run_parts;
use std::cmp::Ordering;

use crate::picture::QrPicture;
use crate::{QrPoint, swift_max_f64, swift_min_f64};

const MAXIMUM_PATTERNS: usize = 256;
const MAXIMUM_FINDS: usize = 1 << 16;
const ROW_STEP: usize = 2;
const NEIGHBOURS: usize = 8;
const MAXIMUM_GROUPS: usize = 1024;

#[derive(Clone, Copy, Debug)]
pub(crate) struct FinderPattern {
    pub center: QrPoint,
    pub module: f64,
    pub is_light: bool,
    pub deviation: f64,
}

impl FinderPattern {
    fn is_same(&self, other: &Self) -> bool {
        let offset = self.center.sub(other.center);
        let near = swift_min_f64(self.module, other.module) * 1.5;
        self.is_light == other.is_light
            && offset.x.abs() < near
            && offset.y.abs() < near
            && swift_max_f64(self.module, other.module) < 2.0 * swift_min_f64(self.module, other.module)
    }
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Runs {
    pub module: f64,
    pub middle: f64,
    pub deviation: f64,
}

impl Runs {
    #[inline(always)]
    pub(crate) fn new(edges: (f64, f64, f64, f64, f64, f64)) -> Option<Self> {
        let (a, b, c, d, e, f) = edges;
        let module = (((e - a) + f) - b) / 12.0;
        let narrow = swift_max_f64(((c - a) - module * 2.0).abs(), ((f - d) - module * 2.0).abs());
        let wide = swift_max_f64(((e - c) - module * 4.0).abs(), ((d - b) - module * 4.0).abs());
        let min_gap = swift_min_f64(swift_min_f64(swift_min_f64(b - a, c - b), e - d), f - e);
        let ok = (module > 0.8)
            & (narrow < module * 0.6)
            & (wide < module * 0.8)
            & ((d - c) > module * 1.8)
            & (min_gap > module * 0.15);
        if !ok {
            return None;
        }
        Some(Self { module, middle: (((((a + b) + c) + d) + e) + f) / 6.0, deviation: (narrow + wide) / module })
    }
}

#[inline(always)]
fn share(previous: i32, next: i32) -> f64 {
    let ap = previous.abs();
    let an = next.abs();
    f64::from(ap) / f64::from((ap + an).max(1))
}

#[inline(always)]
fn cmp_f64(a: f64, b: f64) -> Ordering {
    a.partial_cmp(&b).unwrap_or(Ordering::Equal)
}

pub(crate) fn finder_patterns_in(levels: &[QrPicture]) -> Vec<FinderPattern> {
    let mut result: Vec<FinderPattern> = Vec::new();
    let mut owners: Vec<i32> = Vec::new();
    for level in levels {
        for pattern in finder_patterns_in_picture(level, &mut owners) {
            if !result.iter().any(|existing| pattern.is_same(existing)) {
                result.push(pattern);
            }
        }
    }
    result.sort_by(|a, b| cmp_f64(a.deviation, b.deviation));
    result.truncate(MAXIMUM_PATTERNS);
    result
}

fn scan_row_candidates(picture: &QrPicture, y: usize, out: &mut Vec<(QrPoint, FinderPattern)>, overflowed: &mut bool) {
    let width = picture.width;
    let columns = picture.columns();
    let mut edges = (0.0f64, 0.0, 0.0, 0.0, 0.0, 0.0);
    let row_offset = picture.offsets[y];
    let gray_row = &picture.gray[row_offset..row_offset + width];
    let thresh_row = &picture.thresholds[(y >> 3) * columns..(y >> 3) * columns + columns];
    let mut previous = i32::from(gray_row[0]) - i32::from(thresh_row[0]);
    for (column, &threshold_u8) in thresh_row.iter().enumerate() {
        let start = column << 3;
        let end = width.min(start + 8);
        if threshold_u8 == 0 && previous >= 0 {
            previous = i32::from(gray_row[end - 1]);
            continue;
        }
        let threshold = i32::from(threshold_u8);
        for x in start..end {
            let next = i32::from(gray_row[x]) - threshold;
            if (next < 0) != (previous < 0) {
                let place = x as f64 - 0.5 + share(previous, next);
                edges = (edges.1, edges.2, edges.3, edges.4, edges.5, place);
                if edges.1 > edges.0
                    && let Some(runs) = Runs::new(edges)
                    && let Some(pattern) =
                        refine_finder_pattern(picture, runs.middle as isize, y as isize, runs.module, previous >= 0)
                {
                    if out.len() >= MAXIMUM_FINDS {
                        *overflowed = true;
                        return;
                    }
                    out.push((QrPoint::new(runs.middle, y as f64 + 0.5), pattern));
                }
            }
            previous = next;
        }
    }
    edges = (edges.1, edges.2, edges.3, edges.4, edges.5, width as f64);
    if edges.1 > edges.0
        && let Some(runs) = Runs::new(edges)
        && let Some(pattern) =
            refine_finder_pattern(picture, runs.middle as isize, y as isize, runs.module, previous >= 0)
    {
        if out.len() >= MAXIMUM_FINDS {
            *overflowed = true;
            return;
        }
        out.push((QrPoint::new(runs.middle, y as f64 + 0.5), pattern));
    }
}

fn finder_patterns_sequential(picture: &QrPicture, owners: &mut Vec<i32>) -> Vec<FinderPattern> {
    let width = picture.width;
    let height = picture.height();
    let columns = picture.columns();
    let mut found: Vec<FinderPattern> = Vec::new();
    owners.clear();
    owners.resize(picture.thresholds.len(), -1);
    let mut y = ROW_STEP / 2;
    while y < height {
        let mut edges = (0.0f64, 0.0, 0.0, 0.0, 0.0, 0.0);
        let row_offset = picture.offsets[y];
        let gray_row = &picture.gray[row_offset..row_offset + width];
        let thresh_row = &picture.thresholds[(y >> 3) * columns..(y >> 3) * columns + columns];
        let mut previous = i32::from(gray_row[0]) - i32::from(thresh_row[0]);
        for (column, &threshold_u8) in thresh_row.iter().enumerate() {
            let start = column << 3;
            let end = width.min(start + 8);
            if threshold_u8 == 0 && previous >= 0 {
                previous = i32::from(gray_row[end - 1]);
                continue;
            }
            let threshold = i32::from(threshold_u8);
            for x in start..end {
                let next = i32::from(gray_row[x]) - threshold;
                if (next < 0) != (previous < 0) {
                    let place = x as f64 - 0.5 + share(previous, next);
                    edges = (edges.1, edges.2, edges.3, edges.4, edges.5, place);
                    if edges.1 > edges.0
                        && found.len() < MAXIMUM_FINDS
                        && let Some(runs) = Runs::new(edges)
                    {
                        add_pattern(picture, runs, y, previous >= 0, &mut found, owners);
                    }
                }
                previous = next;
            }
        }
        edges = (edges.1, edges.2, edges.3, edges.4, edges.5, width as f64);
        if edges.1 > edges.0
            && found.len() < MAXIMUM_FINDS
            && let Some(runs) = Runs::new(edges)
        {
            add_pattern(picture, runs, y, previous >= 0, &mut found, owners);
        }
        y += ROW_STEP;
    }
    found.sort_by(|a, b| cmp_f64(a.deviation, b.deviation));
    found.truncate(MAXIMUM_PATTERNS);
    found
}

fn finder_patterns_in_picture(picture: &QrPicture, owners: &mut Vec<i32>) -> Vec<FinderPattern> {
    let height = picture.height();
    let total_rows = height / ROW_STEP;
    let threads = if picture.width.saturating_mul(height) >= 400_000 && total_rows >= 12 {
        6usize.min(std::thread::available_parallelism().map_or(1, usize::from))
    } else {
        1
    };
    if threads <= 1 {
        return finder_patterns_sequential(picture, owners);
    }
    let chunk = total_rows.div_ceil(threads);
    let mut buckets: Vec<(Vec<(QrPoint, FinderPattern)>, bool)> = (0..threads).map(|_| (Vec::new(), false)).collect();
    run_parts(buckets.iter_mut().enumerate(), |(part, (bucket, overflowed))| {
        for r in part * chunk..((part + 1) * chunk).min(total_rows) {
            scan_row_candidates(picture, ROW_STEP / 2 + r * ROW_STEP, bucket, overflowed);
            if *overflowed {
                break;
            }
        }
    });
    if buckets.iter().any(|(_, overflowed)| *overflowed) {
        return finder_patterns_sequential(picture, owners);
    }
    let mut found: Vec<FinderPattern> = Vec::new();
    owners.clear();
    owners.resize(picture.thresholds.len(), -1);
    for (bucket, _) in buckets {
        for (runs_place, pattern) in bucket {
            if found.len() >= MAXIMUM_FINDS {
                break;
            }
            if is_known(picture, runs_place, pattern.is_light, &found, owners) {
                continue;
            }
            let place = pattern.center.div_scalar(picture.scale);
            if is_known(picture, place, pattern.is_light, &found, owners) {
                continue;
            }
            let slot = ((place.y as usize) >> 3) * picture.columns() + ((place.x as usize) >> 3);
            owners[slot] = found.len() as i32;
            found.push(pattern);
        }
    }
    found.sort_by(|a, b| cmp_f64(a.deviation, b.deviation));
    found.truncate(MAXIMUM_PATTERNS);
    found
}

fn is_known(picture: &QrPicture, place: QrPoint, is_light: bool, found: &[FinderPattern], owners: &[i32]) -> bool {
    let columns = picture.columns();
    let rows = owners.len() / columns;
    let column = (place.x as isize) >> 3;
    let row = (place.y as isize) >> 3;
    let y_start = (row - 1).max(0) as usize;
    let y_end = (row + 1).min(rows as isize - 1) as usize;
    let x_start = (column - 1).max(0) as usize;
    let x_end = (column + 1).min(columns as isize - 1) as usize;
    for y in y_start..=y_end {
        for &owner in &owners[y * columns + x_start..=y * columns + x_end] {
            if owner >= 0 {
                let known = &found[owner as usize];
                if known.is_light == is_light {
                    let offset = known.center.div_scalar(picture.scale).sub(place);
                    let near = swift_max_f64(1.5, known.module / picture.scale);
                    if offset.x.abs() < near && offset.y.abs() < near * 1.5 {
                        return true;
                    }
                }
            }
        }
    }
    false
}

fn add_pattern(
    picture: &QrPicture,
    runs: Runs,
    row: usize,
    is_light: bool,
    found: &mut Vec<FinderPattern>,
    owners: &mut [i32],
) {
    if is_known(picture, QrPoint::new(runs.middle, row as f64 + 0.5), is_light, found, owners) {
        return;
    }
    let Some(pattern) = refine_finder_pattern(picture, runs.middle as isize, row as isize, runs.module, is_light)
    else {
        return;
    };
    let place = pattern.center.div_scalar(picture.scale);
    if is_known(picture, place, is_light, found, owners) {
        return;
    }
    let slot = ((place.y as usize) >> 3) * picture.columns() + ((place.x as usize) >> 3);
    owners[slot] = found.len() as i32;
    found.push(pattern);
}

fn trace_edges(picture: &QrPicture, x: isize, y: isize, dx: isize, dy: isize, limit: usize) -> Option<(f64, f64, f64)> {
    let width = picture.width as isize;
    let height = picture.height() as isize;
    let mut cx = x;
    let mut cy = y;
    let mut previous = picture.difference_xy(cx as usize, cy as usize);
    let mut count = 0usize;
    let mut found = (0.0f64, 0.0, 0.0);
    for step in 1..=limit {
        cx += dx;
        cy += dy;
        if cx < 0 || cy < 0 || cx >= width || cy >= height {
            return if count == 2 { Some((found.1, found.2, step as f64 - 0.5)) } else { None };
        }
        let next = picture.difference_xy(cx as usize, cy as usize);
        if (next < 0) != (previous < 0) {
            found = (found.1, found.2, (step - 1) as f64 + share(previous, next));
            count += 1;
            if count == 3 {
                return Some(found);
            }
        }
        previous = next;
    }
    None
}

fn refine_finder_pattern(
    picture: &QrPicture,
    x: isize,
    y: isize,
    module: f64,
    is_light: bool,
) -> Option<FinderPattern> {
    let limit = (module * 9.0) as usize + 2;
    let width = picture.width as isize;
    let height = picture.height() as isize;
    let probe = |place: QrPoint, dx: isize, dy: isize| -> Option<Runs> {
        let px = (place.x as isize).clamp(0, width - 1);
        let py = (place.y as isize).clamp(0, height - 1);
        if (picture.difference_xy(px as usize, py as usize) < 0) == is_light {
            return None;
        }
        let after = trace_edges(picture, px, py, dx, dy, limit)?;
        let before = trace_edges(picture, px, py, -dx, -dy, limit)?;
        Runs::new((-before.2, -before.1, -before.0, after.0, after.1, after.2))
    };
    let mut center = QrPoint::new(x as f64 + 0.5, y as f64 + 0.5);
    let first = probe(center, 0, 1)?;
    center.y = swift_min_f64(swift_max_f64(0.5, center.y + first.middle), picture.height() as f64 - 0.5).floor() + 0.5;
    let across = probe(center, 1, 0)?;
    let middle = center.x + across.middle;
    let down = probe(QrPoint::new(middle, center.y), 0, 1)?;
    if !(swift_max_f64(across.module, down.module) < 2.5 * swift_min_f64(across.module, down.module)) {
        return None;
    }
    center = QrPoint::new(middle, center.y + down.middle);
    let diag_a = probe(center, 1, 1);
    let diag_b = probe(center, 1, -1);
    let mut diag_count = 0usize;
    let mut smallest = swift_min_f64(across.module, down.module);
    let sqrt2 = 2.0_f64.sqrt();
    for diag in [diag_a, diag_b].into_iter().flatten() {
        diag_count += 1;
        smallest = swift_min_f64(smallest, diag.module * sqrt2);
    }
    if diag_count == 0
        || !(center.x >= 0.0
            && center.y >= 0.0
            && center.x < picture.width as f64
            && center.y < picture.height() as f64)
    {
        return None;
    }
    let mut deviation = (across.deviation + down.deviation) + (2 - diag_count) as f64;
    for diag in [diag_a, diag_b].into_iter().flatten() {
        deviation += diag.deviation;
    }
    Some(FinderPattern {
        center: center.mul_scalar(picture.scale),
        module: smallest * picture.scale,
        is_light,
        deviation,
    })
}

#[derive(Clone, Copy, Debug)]
pub(crate) struct Corners {
    pub first: FinderPattern,
    pub right: FinderPattern,
    pub below: FinderPattern,
    error: f64,
}

pub(crate) fn corner_groups(patterns: &[FinderPattern]) -> Vec<Corners> {
    let mut groups: Vec<Corners> = Vec::new();
    let mut near: Vec<(FinderPattern, QrPoint, f64)> = Vec::new();
    let mut combined: Vec<(FinderPattern, QrPoint, f64)> = Vec::new();
    for &first in patterns {
        near.clear();
        for &other in patterns {
            if other.is_light == first.is_light
                && swift_max_f64(other.module, first.module) < 2.5 * swift_min_f64(other.module, first.module)
            {
                let offset = other.center.sub(first.center);
                let modules = (offset.norm_sq() / (first.module * other.module)).sqrt();
                if (11.0..=300.0).contains(&modules) {
                    near.push((other, offset, modules));
                }
            }
        }
        combined.clear();
        let head_len = near.len().min(NEIGHBOURS);
        combined.extend_from_slice(&near[..head_len]);
        if near.len() > NEIGHBOURS {
            let tail = &mut near[NEIGHBOURS..];
            tail.sort_by(|a, b| cmp_f64(a.2, b.2));
            let take_len = tail.len().min(NEIGHBOURS);
            combined.extend_from_slice(&tail[..take_len]);
        }
        combined.sort_by(|a, b| cmp_f64(a.2, b.2));
        for index in 0..combined.len() {
            let a = combined[index];
            for &b in &combined[index + 1..] {
                if !(b.2 < a.2 * 2.4) {
                    continue;
                }
                let cosine = a.1.dot(b.1).abs() / (a.1.norm_sq() * b.1.norm_sq()).sqrt();
                if !(cosine < 0.75) {
                    continue;
                }
                let is_clockwise = a.1.x * b.1.y > a.1.y * b.1.x;
                let max_s = swift_max_f64(swift_max_f64(first.module, a.0.module), b.0.module);
                let min_s = swift_min_f64(swift_min_f64(first.module, a.0.module), b.0.module);
                let error = ((cosine + b.2 / a.2) + max_s / min_s) + a.2 / 400.0;
                groups.push(Corners {
                    first,
                    right: if is_clockwise { a.0 } else { b.0 },
                    below: if is_clockwise { b.0 } else { a.0 },
                    error,
                });
            }
        }
    }
    groups.sort_by(|a, b| cmp_f64(a.error, b.error));
    groups.truncate(MAXIMUM_GROUPS);
    groups
}

#[cfg(test)]
mod threads_tests {
    use super::*;
    use crate::parts::tests::with_threads;

    #[test]
    fn the_patterns_are_the_same_without_any_thread() {
        let (width, height) = (800, 600);
        let mut pixels = vec![255u8; width * height * 4];
        for (left, top) in [(100, 80), (500, 90), (120, 400)] {
            for y in 0..56 {
                for x in 0..56 {
                    let ring = (x / 8).min(y / 8).min((55 - x) / 8).min((55 - y) / 8);
                    if ring != 1 {
                        pixels[((top + y) * width + left + x) * 4..][..3].fill(0);
                    }
                }
            }
        }
        let levels = QrPicture::levels_from_rgba(&pixels, width, height);
        let find = || {
            let found = finder_patterns_in(&levels);
            found.iter().map(|p| (p.center.x.to_bits(), p.center.y.to_bits(), p.is_light)).collect::<Vec<_>>()
        };
        let expected = find();
        assert!(expected.len() >= 3);
        for given in [0, 1] {
            assert_eq!(with_threads(given, find), expected, "{given} threads");
        }
    }
}
