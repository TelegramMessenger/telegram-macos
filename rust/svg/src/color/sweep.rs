use super::budget::Budget;
use super::film::{Film, PixelBox, allows_pixels, rounded_level};
use path_raster::Point;
use std::ops::Range;

type Sample = [i32; 4];

const TILE: usize = 16;

impl Film {
    pub fn blurred(&self, size: f64, columns: Range<i32>, budget: &mut Budget) -> Option<Self> {
        let size = size.min(4096.0);
        if size < 2.0 {
            let reach = (size * 3.0).ceil() as usize;
            let mut weights: Vec<_> = (0..=reach)
                .map(|tap| if size > 0.0 { (-((tap * tap) as f64) / (2.0 * size * size)).exp() as f32 } else { 1.0 })
                .collect();
            let sum = weights[1..].iter().fold(weights[0], |sum, &weight| sum + weight * 2.0);
            for weight in &mut weights {
                *weight /= sum;
            }
            self.swept(reach as i32, columns, budget, 3, false, |line, old, _| weigh_into(line, old, &weights))
        } else {
            let width = (size * 3.0 * (2.0 * std::f64::consts::PI).sqrt() / 4.0 + 0.5).floor() as usize;
            let half = width / 2;
            let near = if width % 2 == 1 { half } else { half - 1 };
            self.swept((half * 3) as i32, columns, budget, 3, false, |line, old, _| {
                average_into(line, old, half, near);
                average_into(old, line, near, half);
                average_into(line, old, half, half);
                true
            })
        }
    }

    pub fn spread(&self, size: Point, wider: bool, area: PixelBox, budget: &mut Budget) -> Option<Self> {
        let reach = size.map(|size| size.round().clamp(0.0, 4096.0) as i32);
        let horizontal = self.swept(reach[0], area.axis(0), budget, 8, true, |line, ahead, behind| {
            extreme(line, ahead, behind, reach[0] as usize, wider);
            false
        })?;
        horizontal.swept(reach[1], area.axis(1), budget, 8, true, |line, ahead, behind| {
            extreme(line, ahead, behind, reach[1] as usize, wider);
            false
        })
    }

    fn swept(
        &self,
        reach: i32,
        range: Range<i32>,
        budget: &mut Budget,
        cost: usize,
        needs_behind: bool,
        mut change: impl FnMut(&mut [Sample], &mut [Sample], &mut [Sample]) -> bool,
    ) -> Option<Self> {
        if self.area.is_empty() {
            return self.empty(budget);
        }
        let [left, top] = self.area.low;
        let [right, bottom] = self.area.high;
        let columns = range.start.clamp(left - reach, right + reach)..range.end.clamp(left - reach, right + reach);
        if columns.is_empty() {
            return self.empty(budget);
        }
        let start = left.max(columns.start) - reach;
        let end = start.max(right.min(columns.end) + reach);
        let known = left.clamp(start, end)..right.clamp(start, end);
        let [width, height] = self.area.size();
        let line_width = (end - start) as usize;
        if !allows_pixels(budget, height.checked_mul(line_width)?.checked_mul(cost)?) {
            return None;
        }
        let target = PixelBox { low: [top, columns.start], high: [bottom, columns.end] };
        Self::new(target, self.linear, budget, 2, |pixels| {
            let mut line = vec![[0; 4]; line_width];
            let mut scratch = vec![[0; 4]; line_width];
            let mut behind = if needs_behind { vec![[0; 4]; line_width] } else { Vec::new() };
            let first = columns.start.max(start);
            let last = columns.end.min(end);
            let out_width = last.saturating_sub(first) as usize;
            let col_base = (first - columns.start) as usize;
            let use_tile = height >= 32 && out_width >= 32;
            let mut tile = if use_tile { vec![[0_u16; 4]; TILE * out_width] } else { Vec::new() };
            let span = known.len();
            let padding = (known.start - start) as usize;
            let first_input = (known.start - left) as usize;
            let offset = (first - start) as usize;
            for (row, input) in self.pixels().chunks_exact(width).enumerate() {
                line[..padding].fill([0; 4]);
                line[padding + span..].fill([0; 4]);
                for (slot, &values) in line[padding..][..span].iter_mut().zip(&input[first_input..][..span]) {
                    *slot = values.map(i32::from);
                }
                let result = if change(&mut line, &mut scratch, &mut behind) { &scratch } else { &line };
                let src = &result[offset..][..out_width];
                if !use_tile {
                    for (step, values) in src.iter().enumerate() {
                        pixels[row + (col_base + step) * height] = values.map(|value| value as u16);
                    }
                    continue;
                }
                let local_row = row % TILE;
                for (dst, values) in tile[local_row * out_width..][..out_width].iter_mut().zip(src) {
                    *dst = values.map(|value| value as u16);
                }
                if local_row + 1 == TILE || row + 1 == height {
                    let (row_start, rh) = (row - local_row, local_row + 1);
                    for c_start in (0..out_width).step_by(TILE) {
                        for c in c_start..(c_start + TILE).min(out_width) {
                            let dst = &mut pixels[(col_base + c) * height + row_start..][..rh];
                            for (r, out) in dst.iter_mut().enumerate() {
                                *out = tile[r * out_width + c];
                            }
                        }
                    }
                }
            }
        })
    }
}

#[inline(always)]
fn round_scaled(s: Sample, k: f32) -> Sample {
    round_sample(scale_sample(s, k))
}

#[inline(always)]
fn round_sample(s: [f32; 4]) -> Sample {
    [i32::from(rounded_level(s[0])), i32::from(rounded_level(s[1])), i32::from(rounded_level(s[2])), i32::from(rounded_level(s[3]))]
}

#[inline(always)]
fn scale_sample(s: Sample, w: f32) -> [f32; 4] {
    [s[0] as f32 * w, s[1] as f32 * w, s[2] as f32 * w, s[3] as f32 * w]
}

#[inline(always)]
fn add_scaled(sum: [f32; 4], s: Sample, w: f32) -> [f32; 4] {
    [sum[0] + s[0] as f32 * w, sum[1] + s[1] as f32 * w, sum[2] + s[2] as f32 * w, sum[3] + s[3] as f32 * w]
}

fn weigh_edge(src: &[Sample], index: usize, w0: f32, rest: &[f32]) -> Sample {
    let mut sum = scale_sample(src[index], w0);
    for (step, &weight) in rest.iter().enumerate() {
        if let Some(prev) = index.checked_sub(step + 1) {
            sum = add_scaled(sum, src[prev], weight);
        }
        if let Some(&next) = src.get(index + step + 1) {
            sum = add_scaled(sum, next, weight);
        }
    }
    round_sample(sum)
}

fn weigh_into(src: &[Sample], dst: &mut [Sample], weights: &[f32]) -> bool {
    let reach = weights.len().saturating_sub(1);
    if reach == 0 {
        return false;
    }
    let (len, w0, rest) = (src.len(), weights[0], &weights[1..]);
    let head = reach.min(len);
    let tail = len.saturating_sub(reach).max(head);
    for (index, pixel) in dst[..head].iter_mut().enumerate() {
        *pixel = weigh_edge(src, index, w0, rest);
    }
    let span = 2 * reach + 1;
    for (offset, pixel) in dst[head..tail].iter_mut().enumerate() {
        let win = &src[offset..][..span];
        let mut sum = scale_sample(win[reach], w0);
        for (step, &weight) in rest.iter().enumerate() {
            sum = add_scaled(add_scaled(sum, win[reach - step - 1], weight), win[reach + step + 1], weight);
        }
        *pixel = round_sample(sum);
    }
    for (offset, pixel) in dst[tail..].iter_mut().enumerate() {
        *pixel = weigh_edge(src, tail + offset, w0, rest);
    }
    true
}

fn average_into(src: &[Sample], dst: &mut [Sample], before: usize, after: usize) {
    let len = src.len();
    let share = 1.0 / (before + after + 1) as f32;
    let mut sum = [0_i32; 4];
    for &v in src.iter().take(after) {
        sum = [sum[0].wrapping_add(v[0]), sum[1].wrapping_add(v[1]), sum[2].wrapping_add(v[2]), sum[3].wrapping_add(v[3])];
    }
    let add_end = len.saturating_sub(after);
    let sub_start = before.saturating_add(1).min(len);
    let (mid_start, mid_end) = (sub_start.min(add_end), sub_start.max(add_end));
    for (index, target) in dst[..mid_start].iter_mut().enumerate() {
        let a = src[index + after];
        sum = [sum[0].wrapping_add(a[0]), sum[1].wrapping_add(a[1]), sum[2].wrapping_add(a[2]), sum[3].wrapping_add(a[3])];
        *target = round_scaled(sum, share);
    }
    if sub_start < add_end {
        let added = &src[sub_start + after..add_end + after];
        let removed = &src[sub_start - before - 1..add_end - before - 1];
        for ((target, &a), &s) in dst[sub_start..add_end].iter_mut().zip(added).zip(removed) {
            sum = [sum[0].wrapping_add(a[0]).wrapping_sub(s[0]), sum[1].wrapping_add(a[1]).wrapping_sub(s[1]), sum[2].wrapping_add(a[2]).wrapping_sub(s[2]), sum[3].wrapping_add(a[3]).wrapping_sub(s[3])];
            *target = round_scaled(sum, share);
        }
    } else if add_end < sub_start {
        dst[add_end..sub_start].fill(round_scaled(sum, share));
    }
    if mid_end < len {
        for (target, &s) in dst[mid_end..].iter_mut().zip(&src[mid_end - before - 1..len - before - 1]) {
            sum = [sum[0].wrapping_sub(s[0]), sum[1].wrapping_sub(s[1]), sum[2].wrapping_sub(s[2]), sum[3].wrapping_sub(s[3])];
            *target = round_scaled(sum, share);
        }
    }
}

fn extreme(line: &mut [Sample], ahead: &mut [Sample], behind: &mut [Sample], reach: usize, wider: bool) {
    if reach == 0 || line.is_empty() {
        return;
    }
    if wider {
        extreme_pass::<true>(line, ahead, behind, reach);
    } else {
        extreme_pass::<false>(line, ahead, behind, reach);
    }
}

#[inline(always)]
fn pick<const WIDER: bool>(a: Sample, b: Sample) -> Sample {
    if WIDER {
        [a[0].max(b[0]), a[1].max(b[1]), a[2].max(b[2]), a[3].max(b[3])]
    } else {
        [a[0].min(b[0]), a[1].min(b[1]), a[2].min(b[2]), a[3].min(b[3])]
    }
}

fn extreme_pass<const WIDER: bool>(line: &mut [Sample], ahead: &mut [Sample], behind: &mut [Sample], reach: usize) {
    let width = 2 * reach + 1;
    let last = line.len() - 1;
    ahead.copy_from_slice(line);
    for block in ahead.chunks_mut(width) {
        let mut acc = block[0];
        for slot in &mut block[1..] {
            acc = pick::<WIDER>(*slot, acc);
            *slot = acc;
        }
    }
    behind.copy_from_slice(line);
    for block in behind.chunks_mut(width) {
        let end = block.len() - 1;
        let mut acc = block[end];
        for slot in block[..end].iter_mut().rev() {
            acc = pick::<WIDER>(*slot, acc);
            *slot = acc;
        }
    }
    let head = reach.min(line.len());
    let tail = line.len().saturating_sub(reach).max(head);
    for (index, target) in line[..head].iter_mut().enumerate() {
        let high = (index + reach).min(last);
        *target = if !WIDER && high < 2 * reach { [0; 4] } else { ahead[high] };
    }
    let mut low_rem = 0;
    for (low, target) in line[head..tail].iter_mut().enumerate() {
        let high = low + 2 * reach;
        *target = if low_rem == 0 { ahead[high] } else { pick::<WIDER>(behind[low], ahead[high]) };
        low_rem = if low_rem + 1 == width { 0 } else { low_rem + 1 };
    }
    for (offset, target) in line[tail..].iter_mut().enumerate() {
        let index = tail + offset;
        let (low, high) = (index.saturating_sub(reach), (index + reach).min(last));
        *target = if !WIDER && high - low < 2 * reach {
            [0; 4]
        } else if low.is_multiple_of(width) {
            ahead[high]
        } else if low / width == high / width {
            behind[low]
        } else {
            pick::<WIDER>(behind[low], ahead[high])
        };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn samples(len: usize) -> Vec<Sample> {
        (0..len)
            .map(|i| [0, 1, 2, 3].map(|c| ((i * 73 + c * 19 + i * i * 7) % 65536) as i32))
            .collect()
    }

    #[test]
    fn average_matches_reference_on_edge_lengths() {
        for len in [0, 1, 2, 3, 5, 7, 13, 33] {
            let src = samples(len);
            for (before, after) in [(0, 0), (0, 1), (1, 0), (1, 2), (2, 1), (2, 2), (5, 5), (7, 3)] {
                let mut got = vec![[0; 4]; len];
                average_into(&src, &mut got, before, after);
                let share = 1.0 / (before + after + 1) as f32;
                let mut sum = [0_i32; 4];
                for &values in src.iter().take(after) {
                    sum = [0, 1, 2, 3].map(|i| sum[i].wrapping_add(values[i]));
                }
                let mut expected = vec![[0; 4]; len];
                for (index, target) in expected.iter_mut().enumerate() {
                    if let Some(&values) = src.get(index + after) {
                        sum = [0, 1, 2, 3].map(|i| sum[i].wrapping_add(values[i]));
                    }
                    if index > before {
                        let values = src[index - before - 1];
                        sum = [0, 1, 2, 3].map(|i| sum[i].wrapping_sub(values[i]));
                    }
                    *target = sum.map(|value| i32::from(rounded_level(value as f32 * share)));
                }
                assert_eq!(got, expected, "len={len} before={before} after={after}");
            }
        }
    }

    #[test]
    fn weigh_matches_reference_on_edge_lengths() {
        for len in [0, 1, 2, 3, 5, 9, 17] {
            let src = samples(len);
            for reach in [0, 1, 2, 4, 6] {
                let weights: Vec<f32> = (0..=reach).map(|i| 1.0 / ((i + 1) * (reach + 2)) as f32).collect();
                let mut got = vec![[0; 4]; len];
                let wrote = weigh_into(&src, &mut got, &weights);
                if reach == 0 {
                    assert!(!wrote);
                    continue;
                }
                assert!(wrote);
                let expected: Vec<Sample> = (0..len)
                    .map(|index| weigh_edge(&src, index, weights[0], &weights[1..]))
                    .collect();
                assert_eq!(got, expected, "len={len} reach={reach}");
            }
        }
    }

    #[test]
    fn extreme_matches_reference_on_edge_lengths() {
        for len in [0, 1, 2, 3, 5, 7, 13, 33] {
            let src = samples(len);
            for reach in [0, 1, 2, 3, 5, 8] {
                for wider in [false, true] {
                    let mut got = src.clone();
                    let mut ahead = vec![[0; 4]; len];
                    let mut behind = vec![[0; 4]; len];
                    extreme(&mut got, &mut ahead, &mut behind, reach, wider);
                    let expected: Vec<Sample> = (0..len)
                        .map(|index| {
                            let low = index.saturating_sub(reach);
                            let high = (index + reach).min(len - 1);
                            if !wider && high - low < 2 * reach {
                                [0; 4]
                            } else {
                                src[low..=high]
                                    .iter()
                                    .copied()
                                    .reduce(|a, b| [0, 1, 2, 3].map(|i| if wider { a[i].max(b[i]) } else { a[i].min(b[i]) }))
                                    .unwrap()
                            }
                        })
                        .collect();
                    assert_eq!(got, expected, "len={len} reach={reach} wider={wider}");
                }
            }
        }
    }
}
