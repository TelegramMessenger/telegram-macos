use telegram_picture_filters::{Ink, Rect};

use crate::geometry::{is_empty, is_unbounded, least, most};
use crate::space::{CLEAR, mix, times};

#[derive(Clone, Copy, Debug)]
pub enum Fraction {
    Linear { start: (f64, f64), direction: (f64, f64), length: f64 },
    Radial { center: (f64, f64), radii: (f64, f64) },
}

impl Fraction {
    pub fn linear(start: (f64, f64), end: (f64, f64)) -> Option<Self> {
        let (x, y) = (end.0 - start.0, end.1 - start.1);
        let length = x.hypot(y);
        if !(length.is_finite() && length > 0.0) {
            return None;
        }
        Some(Self::Linear { start, direction: (x / length, y / length), length })
    }

    pub fn radial(center: (f64, f64), radii: (f64, f64)) -> Option<Self> {
        let fits = center.0.is_finite() && center.1.is_finite() && radii.1.is_finite();
        (fits && radii.0 >= 0.0 && radii.1 > radii.0).then_some(Self::Radial { center, radii })
    }

    #[inline(always)]
    fn at(&self, x: f64, y: f64) -> f64 {
        match *self {
            Self::Linear { start, direction, length } => {
                ((x - start.0) * direction.0 + (y - start.1) * direction.1) / length
            }
            Self::Radial { center, radii } => ((x - center.0).hypot(y - center.1) - radii.0) / (radii.1 - radii.0),
        }
    }

    #[inline(always)]
    pub fn ink(&self, colors: &[Ink; 2], x: f64, y: f64) -> Ink {
        mix(colors[0], colors[1], least(1.0, most(0.0, self.at(x, y))) as f32)
    }

    pub fn row(&self, colors: &[Ink; 2], first: f64, y: f64, line: &mut [Ink]) {
        if line.is_empty() {
            return;
        }
        let [c0, c1] = *colors;
        match *self {
            Self::Linear { start, direction, length } => {
                let base_y = (y - start.1) * direction.1;
                if direction.0 == 0.0
                    && (base_y != 0.0 || base_y.is_sign_positive())
                    && (first - start.0).is_finite()
                    && (first + (line.len() - 1) as f64 + 0.5 - start.0).is_finite()
                {
                    let t = least(1.0, most(0.0, base_y / length)) as f32;
                    line.fill(mix(c0, c1, t));
                    return;
                }
                for (i, ink) in line.iter_mut().enumerate() {
                    let x = first + i as f64 + 0.5;
                    let t = ((x - start.0) * direction.0 + base_y) / length;
                    *ink = mix(c0, c1, least(1.0, most(0.0, t)) as f32);
                }
            }
            Self::Radial { center, radii } => {
                let dy = y - center.1;
                let span = radii.1 - radii.0;
                for (i, ink) in line.iter_mut().enumerate() {
                    let x = first + i as f64 + 0.5;
                    let t = ((x - center.0).hypot(dy) - radii.0) / span;
                    *ink = mix(c0, c1, least(1.0, most(0.0, t)) as f32);
                }
            }
        }
    }
}

fn span_bound(edge: f64, first: f64, len: usize) -> usize {
    let offset = (edge - first - 0.5).ceil();
    if offset <= 0.0 {
        0
    } else if offset >= len as f64 {
        len
    } else {
        offset as usize
    }
}

#[derive(Clone, Copy, Debug)]
pub struct RoundedRect {
    area: Rect,
    ink: Ink,
    radius: f64,
    straight: (f64, f64),
}

impl RoundedRect {
    pub fn new(area: Rect, radius: f64, ink: Ink) -> Option<Self> {
        let area = area.normalized();
        if is_empty(area) || is_unbounded(area) || !radius.is_finite() || !(radius >= 0.0) {
            return None;
        }
        let radius = least(radius, least(area.width, area.height) / 2.0);
        Some(Self { area, ink, radius, straight: (area.width / 2.0 - radius, area.height / 2.0 - radius) })
    }

    #[inline(always)]
    pub fn ink(&self, x: f64, y: f64) -> Ink {
        if !self.area.covers(x, y) {
            return CLEAR;
        }
        let across = (x - (self.area.x + self.area.width * 0.5)).abs() - self.straight.0;
        let down = (y - (self.area.y + self.area.height * 0.5)).abs() - self.straight.1;
        if (across <= 0.0 || down <= 0.0) && most(across, down) <= self.radius - 0.5 {
            return self.ink;
        }
        let outside = most(across, 0.0).hypot(most(down, 0.0));
        let distance = outside + least(most(across, down), 0.0) - self.radius;
        times(self.ink, least(1.0, most(0.0, 0.5 - distance)) as f32)
    }

    pub fn row(&self, first: f64, y: f64, line: &mut [Ink]) {
        let len = line.len();
        if len == 0 {
            return;
        }
        if !(y >= self.area.y && y < self.area.max_y()) {
            line.fill(CLEAR);
            return;
        }
        let (min_x, max_x) = (self.area.x, self.area.max_x());
        let (mut start, mut end) = (span_bound(min_x, first, len), span_bound(max_x, first, len));
        while start > 0 && first + (start - 1) as f64 + 0.5 >= min_x {
            start -= 1;
        }
        while start < len && first + start as f64 + 0.5 < min_x {
            start += 1;
        }
        if end < start {
            end = start;
        }
        while end < len && first + end as f64 + 0.5 < max_x {
            end += 1;
        }
        while end > start && first + (end - 1) as f64 + 0.5 >= max_x {
            end -= 1;
        }
        if start >= end {
            line.fill(CLEAR);
            return;
        }
        line[..start].fill(CLEAR);
        line[end..].fill(CLEAR);
        let center_x = self.area.x + self.area.width * 0.5;
        let center_y = self.area.y + self.area.height * 0.5;
        let down = (y - center_y).abs() - self.straight.1;
        let inner_radius = self.radius - 0.5;
        let solid_half = if down <= 0.0 && down <= inner_radius {
            Some(self.straight.0 + inner_radius)
        } else if down <= inner_radius {
            Some(self.straight.0)
        } else {
            None
        };
        if let Some(half) = solid_half
            && half >= 0.0
        {
            let mut mid_start = span_bound(center_x - half, first, len).clamp(start, end);
            let mut mid_end = span_bound(center_x + half, first, len).clamp(start, end);
            if mid_end < mid_start {
                mid_end = mid_start;
            }
            let is_solid = |i: usize| {
                let x = first + i as f64 + 0.5;
                let across = (x - center_x).abs() - self.straight.0;
                (across <= 0.0 || down <= 0.0) && most(across, down) <= inner_radius
            };
            while mid_start > start && is_solid(mid_start - 1) {
                mid_start -= 1;
            }
            while mid_start < end && !is_solid(mid_start) {
                mid_start += 1;
            }
            if mid_end < mid_start {
                mid_end = mid_start;
            }
            while mid_end < end && is_solid(mid_end) {
                mid_end += 1;
            }
            while mid_end > mid_start && !is_solid(mid_end - 1) {
                mid_end -= 1;
            }
            if mid_start < mid_end {
                let solid = &mut line[start..end];
                let (left, rest) = solid.split_at_mut(mid_start - start);
                let (mid, right) = rest.split_at_mut(mid_end - mid_start);
                self.fill_span(first, start, down, center_x, left);
                mid.fill(self.ink);
                self.fill_span(first, mid_end, down, center_x, right);
                return;
            }
        }
        self.fill_span(first, start, down, center_x, &mut line[start..end]);
    }

    #[inline(always)]
    fn fill_span(&self, first: f64, offset: usize, down: f64, center_x: f64, out: &mut [Ink]) {
        let inner_radius = self.radius - 0.5;
        let down_pos = most(down, 0.0);
        for (k, ink) in out.iter_mut().enumerate() {
            let x = first + (offset + k) as f64 + 0.5;
            let across = (x - center_x).abs() - self.straight.0;
            *ink = if (across <= 0.0 || down <= 0.0) && most(across, down) <= inner_radius {
                self.ink
            } else {
                let outside = most(across, 0.0).hypot(down_pos);
                let distance = outside + least(most(across, down), 0.0) - self.radius;
                times(self.ink, least(1.0, most(0.0, 0.5 - distance)) as f32)
            };
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn assert_inks_eq(actual: &[Ink], expected: &[Ink]) {
        assert_eq!(actual.len(), expected.len());
        for (i, (a, b)) in actual.iter().zip(expected).enumerate() {
            assert_eq!(a.map(f32::to_bits), b.map(f32::to_bits), "pixel {i}: {a:?} != {b:?}");
        }
    }

    #[test]
    fn rounded_rect_row_matches_point_sampling_bit_for_bit() {
        let ink = [0.25, 0.5, 0.75, 0.9];
        let cases = [
            (Rect::new(0.0, 0.0, 32.0, 24.0), 6.0, -3.0, 40),
            (Rect::new(0.5, 0.5, 31.0, 29.0), 0.0, -2.0, 36),
            (Rect::new(0.25, -0.75, 3.5, 2.5), 10.0, -3.0, 9),
            (Rect::new(-10.3, 5.7, 45.6, 33.2), 7.3, -12.0, 50),
            (Rect::new(10.0, 10.0, 1.0, 1.0), 0.5, 8.0, 5),
            (Rect::new(1e9, -5.0, 12.0, 12.0), 4.0, 1e9 - 2.0, 18),
            (Rect::new(2.0, 2.0, 20.0, 20.0), 5.0, 10.0, 4),
            (Rect::new(2.0, 2.0, 20.0, 20.0), 5.0, 0.0, 0),
        ];
        for (area, radius, first, len) in cases {
            let shape = RoundedRect::new(area, radius, ink).unwrap();
            let mut row = vec![[1.0; 4]; len];
            let mut expected = vec![CLEAR; len];
            for step in -2..=(area.height.ceil() as i64 + 2) {
                let y = area.y.floor() + step as f64 + 0.5;
                shape.row(first, y, &mut row);
                for (i, slot) in expected.iter_mut().enumerate() {
                    *slot = shape.ink(first + i as f64 + 0.5, y);
                }
                assert_inks_eq(&row, &expected);
            }
        }
    }

    #[test]
    fn fraction_row_matches_point_sampling_bit_for_bit() {
        let colors = [[0.1, 0.2, 0.5, 1.0], [0.9, 0.4, 0.2, 0.7]];
        let fractions = [
            Fraction::linear((0.0, 0.0), (0.0, 20.0)).unwrap(),
            Fraction::linear((5.0, 20.0), (5.0, 0.0)).unwrap(),
            Fraction::linear((0.0, 0.0), (20.0, 20.0)).unwrap(),
            Fraction::radial((10.0, 10.0), (2.0, 15.0)).unwrap(),
        ];
        for fraction in fractions {
            let mut row = vec![CLEAR; 36];
            let mut expected = vec![CLEAR; 36];
            for y in [-2.5, -0.5, 0.0, 0.5, 10.0, 19.5, 20.0, 25.5] {
                fraction.row(&colors, -4.0, y, &mut row);
                for (i, slot) in expected.iter_mut().enumerate() {
                    *slot = fraction.ink(&colors, -4.0 + i as f64 + 0.5, y);
                }
                assert_inks_eq(&row, &expected);
            }
        }
    }
}
