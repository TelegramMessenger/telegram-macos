use super::budget::Budget;
use super::film::{Film, PixelBox, allows_pixels, rounded_level};
use path_raster::Point;
use std::ops::Range;

type Sample = [i32; 4];

impl Film {
    pub fn blurred(&self, size: f64, columns: Range<i32>, budget: &mut Budget) -> Option<Self> {
        let size = size.min(4096.0);
        let mut old = Vec::new();
        if size < 2.0 {
            let reach = (size * 3.0).ceil() as usize;
            let mut weights: Vec<_> = (0..=reach)
                .map(|tap| if size > 0.0 { (-((tap * tap) as f64) / (2.0 * size * size)).exp() as f32 } else { 1.0 })
                .collect();
            let sum = weights[1..].iter().fold(weights[0], |sum, &weight| sum + weight * 2.0);
            for weight in &mut weights {
                *weight /= sum;
            }
            self.swept(reach as i32, columns, budget, 3, |line| weigh(line, &mut old, &weights))
        } else {
            let width = (size * 3.0 * (2.0 * std::f64::consts::PI).sqrt() / 4.0 + 0.5).floor() as usize;
            let half = width / 2;
            let near = if width % 2 == 1 { half } else { half - 1 };
            self.swept((half * 3) as i32, columns, budget, 3, |line| {
                average(line, &mut old, half, near);
                average(line, &mut old, near, half);
                average(line, &mut old, half, half);
            })
        }
    }

    pub fn spread(&self, size: Point, wider: bool, area: PixelBox, budget: &mut Budget) -> Option<Self> {
        let reach = size.map(|size| size.round().clamp(0.0, 4096.0) as i32);
        let (mut ahead, mut behind) = (Vec::new(), Vec::new());
        let horizontal = self.swept(reach[0], area.axis(0), budget, 8, |line| {
            extreme(line, &mut ahead, &mut behind, reach[0] as usize, wider);
        })?;
        horizontal.swept(reach[1], area.axis(1), budget, 8, |line| {
            extreme(line, &mut ahead, &mut behind, reach[1] as usize, wider);
        })
    }

    fn swept(
        &self,
        reach: i32,
        range: Range<i32>,
        budget: &mut Budget,
        cost: usize,
        mut change: impl FnMut(&mut [Sample]),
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
            let first = columns.start.max(start);
            let last = columns.end.min(end);
            let span = known.len();
            let padding = (known.start - start) as usize;
            for (row, input) in self.pixels().chunks_exact(width).enumerate() {
                line[..padding].fill([0; 4]);
                line[padding + span..].fill([0; 4]);
                let first_input = (known.start - left) as usize;
                for (slot, &values) in line[padding..][..span].iter_mut().zip(&input[first_input..][..span]) {
                    *slot = values.map(i32::from);
                }
                change(&mut line);
                let offset = (first - start) as usize;
                for column in first..last {
                    let output = row + (column - columns.start) as usize * height;
                    pixels[output] = line[offset + (column - first) as usize].map(|value| value as u16);
                }
            }
        })
    }
}

fn weigh(line: &mut [Sample], old: &mut Vec<Sample>, weights: &[f32]) {
    if weights.len() <= 1 {
        return;
    }
    old.clear();
    old.extend_from_slice(line);
    for (index, pixel) in line.iter_mut().enumerate() {
        let mut sum = old[index].map(|level| level as f32 * weights[0]);
        for (step, &weight) in weights.iter().enumerate().skip(1) {
            if let Some(previous) = index.checked_sub(step) {
                sum = [0, 1, 2, 3].map(|i| sum[i] + old[previous][i] as f32 * weight);
            }
            if let Some(next) = old.get(index + step) {
                sum = [0, 1, 2, 3].map(|i| sum[i] + next[i] as f32 * weight);
            }
        }
        *pixel = sum.map(|value| i32::from(rounded_level(value)));
    }
}

fn average(line: &mut [Sample], old: &mut Vec<Sample>, before: usize, after: usize) {
    old.clear();
    old.extend_from_slice(line);
    let share = 1.0 / (before + after + 1) as f32;
    let mut sum = [0_i32; 4];
    for &values in old.iter().take(after) {
        sum = [0, 1, 2, 3].map(|i| sum[i].wrapping_add(values[i]));
    }
    for (index, target) in line.iter_mut().enumerate() {
        if let Some(&values) = old.get(index + after) {
            sum = [0, 1, 2, 3].map(|i| sum[i].wrapping_add(values[i]));
        }
        if index > before {
            let values = old[index - before - 1];
            sum = [0, 1, 2, 3].map(|i| sum[i].wrapping_sub(values[i]));
        }
        *target = sum.map(|value| i32::from(rounded_level(value as f32 * share)));
    }
}

fn extreme(line: &mut [Sample], ahead: &mut Vec<Sample>, behind: &mut Vec<Sample>, reach: usize, wider: bool) {
    if reach == 0 || line.is_empty() {
        return;
    }
    let pick = |first: Sample, second: Sample| {
        [0, 1, 2, 3].map(|i| if wider { first[i].max(second[i]) } else { first[i].min(second[i]) })
    };
    let width = 2 * reach + 1;
    ahead.clear();
    ahead.extend_from_slice(line);
    for index in 1..ahead.len() {
        if !index.is_multiple_of(width) {
            ahead[index] = pick(ahead[index], ahead[index - 1]);
        }
    }
    behind.clear();
    behind.extend_from_slice(line);
    for index in (0..behind.len() - 1).rev() {
        if !(index + 1).is_multiple_of(width) {
            behind[index] = pick(behind[index], behind[index + 1]);
        }
    }
    let last = line.len() - 1;
    for (index, target) in line.iter_mut().enumerate() {
        let low = index.saturating_sub(reach);
        let high = (index + reach).min(last);
        *target = if !wider && high - low < 2 * reach {
            [0; 4]
        } else if low.is_multiple_of(width) {
            ahead[high]
        } else if low / width == high / width {
            behind[low]
        } else {
            pick(behind[low], ahead[high])
        };
    }
}
