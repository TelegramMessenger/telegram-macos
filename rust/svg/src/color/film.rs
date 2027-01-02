use super::budget::{Budget, Hold, PIXELS_PER_WORK};
use super::pixels::Color;
use super::region::Rect;
use super::texture::TexturePixels;
use path_raster::Point;
use std::ops::Range;
use std::rc::Rc;
use std::sync::LazyLock;

type Levels = [u16; 4];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) struct PixelBox {
    pub low: [i32; 2],
    pub high: [i32; 2],
}

impl PixelBox {
    pub const EMPTY: Self = Self { low: [0; 2], high: [0; 2] };

    pub fn from(rect: Rect) -> Self {
        let side = |value: f64| if value.is_finite() { value.clamp(-1e8, 1e8) as i32 } else { 0 };
        let low = rect.low.map(side);
        let high = [0, 1].map(|axis| low[axis].max(side(rect.high[axis])));
        Self { low, high }
    }

    pub fn from_ranges(x: Range<usize>, y: Range<usize>) -> Self {
        Self { low: [x.start as i32, y.start as i32], high: [x.end as i32, y.end as i32] }
    }

    pub fn axis(self, index: usize) -> Range<i32> {
        self.low[index]..self.high[index]
    }

    pub fn size(self) -> [usize; 2] {
        [self.axis(0).len(), self.axis(1).len()]
    }

    pub fn count(self) -> usize {
        let [width, height] = self.size();
        width.saturating_mul(height)
    }

    pub fn is_empty(self) -> bool {
        self.low[0] >= self.high[0] || self.low[1] >= self.high[1]
    }

    pub fn clamped(self, other: Self) -> Self {
        Self {
            low: [0, 1].map(|axis| self.low[axis].clamp(other.low[axis], other.high[axis])),
            high: [0, 1].map(|axis| self.high[axis].clamp(other.low[axis], other.high[axis])),
        }
    }

    pub fn moved(self, by: [i32; 2]) -> Self {
        Self {
            low: [0, 1].map(|axis| self.low[axis].saturating_add(by[axis])),
            high: [0, 1].map(|axis| self.high[axis].saturating_add(by[axis])),
        }
    }

    pub fn grown(self, reach: Point) -> Self {
        let reach = reach.map(|side| side.min(1e8) as i32);
        Self {
            low: [0, 1].map(|axis| self.low[axis].saturating_sub(reach[axis])),
            high: [0, 1].map(|axis| self.high[axis].saturating_add(reach[axis])),
        }
    }

    pub fn union(self, other: Self) -> Self {
        if self.is_empty() {
            return other;
        }
        if other.is_empty() {
            return self;
        }
        Self {
            low: [0, 1].map(|axis| self.low[axis].min(other.low[axis])),
            high: [0, 1].map(|axis| self.high[axis].max(other.high[axis])),
        }
    }

    pub fn first(self) -> Self {
        Self { low: self.low, high: self.low.map(|value| value + 1) }
    }
}

struct Storage {
    pixels: Vec<Levels>,
    _hold: Hold,
}

#[derive(Clone)]
pub(super) struct Film {
    pub area: PixelBox,
    pub linear: bool,
    storage: Rc<Storage>,
}

fn read(level: Levels) -> Color {
    level.map(|value| f32::from(value) / 65535.0)
}

fn clamped_level(pixel: Levels) -> Levels {
    let highest = pixel[3];
    [pixel[0].min(highest), pixel[1].min(highest), pixel[2].min(highest), highest]
}

pub(super) fn level(color: Color) -> Levels {
    let alpha = color[3];
    let highest = if alpha.is_nan() { 0.0 } else { alpha.clamp(0.0, 1.0) };
    color.map(|value| rounded_level(value.max(0.0).min(highest) * 65535.0))
}

pub(super) fn rounded_level(value: f32) -> u16 {
    (value + 8_388_608.0).to_bits() as u16
}

pub(super) fn allows_pixels(budget: &mut Budget, pixels: usize) -> bool {
    budget.allows(1 + pixels / PIXELS_PER_WORK)
}

impl Film {
    pub fn new(
        area: PixelBox,
        linear: bool,
        budget: &mut Budget,
        cost: usize,
        draw: impl FnOnce(&mut [Levels]),
    ) -> Option<Self> {
        let count = area.count();
        if !allows_pixels(budget, count.checked_mul(cost)?) {
            return None;
        }
        let hold = budget.hold(count.checked_mul(size_of::<Levels>())?)?;
        let mut pixels = vec![[0; 4]; count];
        draw(&mut pixels);
        Some(Self { area, linear, storage: Rc::new(Storage { pixels, _hold: hold }) })
    }

    pub(super) fn empty(&self, budget: &mut Budget) -> Option<Self> {
        Self::new(PixelBox::EMPTY, self.linear, budget, 2, |_| {})
    }

    pub(super) fn pixels(&self) -> &[Levels] {
        &self.storage.pixels
    }

    #[cfg(test)]
    fn get(&self, x: i32, y: i32) -> Color {
        if !self.area.axis(0).contains(&x) || !self.area.axis(1).contains(&y) {
            return [0.0; 4];
        }
        let [left, top] = self.area.low;
        read(self.pixels()[(y - top) as usize * self.area.axis(0).len() + (x - left) as usize])
    }

    fn row(&self, y: i32) -> Option<&[Levels]> {
        if !self.area.axis(1).contains(&y) {
            return None;
        }
        let stride = self.area.axis(0).len();
        let index = (i64::from(y) - i64::from(self.area.low[1])) as usize * stride;
        Some(&self.pixels()[index..index + stride])
    }

    fn overlap(&self, xs: Range<i32>) -> (Range<usize>, usize) {
        let low = i64::from(xs.start);
        let high = i64::from(xs.end);
        let start = i64::from(self.area.low[0]).max(low).min(high);
        let end = i64::from(self.area.high[0]).max(start).min(high);
        let base = if start < end { (start - i64::from(self.area.low[0])) as usize } else { 0 };
        ((start - low) as usize..(end - low) as usize, base)
    }

    pub fn from_canvas(
        area: PixelBox,
        offset: [i32; 2],
        width: usize,
        bytes: &[u8],
        budget: &mut Budget,
    ) -> Option<Self> {
        Self::new(area.moved(offset), false, budget, 2, |levels| {
            let [span, _] = area.size();
            if span == 0 {
                return;
            }
            let left = area.low[0] as usize;
            for (target, y) in levels.chunks_exact_mut(span).zip(area.axis(1)) {
                let start = (y as usize * width + left) * 4;
                let bytes = bytes[start..][..span * 4].as_chunks::<4>().0;
                for (target, &pixel) in target.iter_mut().zip(bytes) {
                    *target = pixel.map(|part| u16::from(part) * 257);
                }
            }
        })
    }

    pub fn mapped(
        &self,
        area: PixelBox,
        linear: bool,
        budget: &mut Budget,
        cost: usize,
        change: impl Fn(Color) -> Color,
    ) -> Option<Self> {
        let area = self.area.clamped(area);
        Self::new(area, linear, budget, cost, |levels| {
            let [span, _] = area.size();
            if span == 0 {
                return;
            }
            let start = (area.low[0] - self.area.low[0]) as usize;
            let stride = self.area.axis(0).len();
            for (target, y) in levels.chunks_exact_mut(span).zip(area.axis(1)) {
                let index = (y - self.area.low[1]) as usize * stride + start;
                for (target, &pixel) in target.iter_mut().zip(&self.pixels()[index..][..span]) {
                    *target = level(change(read(pixel)));
                }
            }
        })
    }

    pub fn joined(
        &self,
        other: &Self,
        area: PixelBox,
        budget: &mut Budget,
        change: impl Fn(Color, Color) -> Color,
    ) -> Option<Self> {
        Self::new(area, self.linear, budget, 3, |levels| {
            let [span, _] = area.size();
            if span == 0 {
                return;
            }
            let xs = area.axis(0);
            let (a_range, a_base) = self.overlap(xs.clone());
            let (b_range, b_base) = other.overlap(xs);
            let both_start = a_range.start.max(b_range.start);
            let both_end = a_range.end.min(b_range.end).max(both_start);
            let zero = [0.0; 4];
            let paint_one = |out: &mut [Levels], row: &[Levels], base: usize, range: &Range<usize>, flip: bool| {
                for (target, &pixel) in out[range.clone()].iter_mut().zip(&row[base..]) {
                    let color = read(pixel);
                    *target = level(if flip { change(zero, color) } else { change(color, zero) });
                }
            };
            for (target, y) in levels.chunks_exact_mut(span).zip(area.axis(1)) {
                match (self.row(y), other.row(y)) {
                    (None, None) => target.fill(level(change(zero, zero))),
                    (Some(a_row), None) => {
                        let empty = level(change(zero, zero));
                        target[..a_range.start].fill(empty);
                        paint_one(target, a_row, a_base, &a_range, false);
                        target[a_range.end..].fill(empty);
                    }
                    (None, Some(b_row)) => {
                        let empty = level(change(zero, zero));
                        target[..b_range.start].fill(empty);
                        paint_one(target, b_row, b_base, &b_range, true);
                        target[b_range.end..].fill(empty);
                    }
                    (Some(a_row), Some(b_row)) => {
                        let edge = |out: &mut [Levels], start: usize| {
                            for (i, target) in out.iter_mut().enumerate() {
                                let col = start + i;
                                let a =
                                    if a_range.contains(&col) { read(a_row[a_base + col - a_range.start]) } else { zero };
                                let b =
                                    if b_range.contains(&col) { read(b_row[b_base + col - b_range.start]) } else { zero };
                                *target = level(change(a, b));
                            }
                        };
                        edge(&mut target[..both_start], 0);
                        if both_start < both_end {
                            let a_mid = &a_row[a_base + both_start - a_range.start..];
                            let b_mid = &b_row[b_base + both_start - b_range.start..];
                            for ((target, &a), &b) in target[both_start..both_end].iter_mut().zip(a_mid).zip(b_mid) {
                                *target = level(change(read(a), read(b)));
                            }
                        }
                        edge(&mut target[both_end..], both_end);
                    }
                }
            }
        })
    }

    pub fn changed(
        &self,
        area: PixelBox,
        fills: bool,
        budget: &mut Budget,
        change: impl Fn(Color) -> Color,
    ) -> Option<Self> {
        if fills {
            self.joined(self, area, budget, |color, _| change(color))
        } else {
            self.mapped(area, self.linear, budget, 3, change)
        }
    }

    pub fn moved(&self, offset: Point, bounds: PixelBox, budget: &mut Budget) -> Option<Self> {
        let whole = offset.map(f64::floor);
        if whole.iter().any(|value| value.abs() >= 1e8) {
            return self.empty(budget);
        }
        let fraction = [0, 1].map(|axis| (offset[axis] - whole[axis]) as f32);
        let [dx, dy] = whole.map(|n| n as i32);
        let room = self.area.moved([dx, dy]);
        let exact = fraction == [0.0; 2];
        let size = if exact { room } else { room.union(room.moved([1, 1])) };
        let area = size.clamped(bounds);
        if exact && area.count() == room.count() {
            return Some(Self { area: room, ..self.clone() });
        }
        Self::new(area, self.linear, budget, if exact { 2 } else { 4 }, |levels| {
            let [span, _] = area.size();
            if span == 0 {
                return;
            }
            let xs = area.axis(0);
            let shifted = (xs.start - dx)..(xs.end - dx);
            if exact {
                let (range, base) = self.overlap(shifted);
                for (target, y) in levels.chunks_exact_mut(span).zip(area.axis(1)) {
                    if let Some(src) = self.row(y - dy) {
                        for (pixel, &value) in target[range.clone()].iter_mut().zip(&src[base..]) {
                            *pixel = clamped_level(value);
                        }
                    }
                }
                return;
            }
            let [fx, fy] = fraction;
            let blend = |first: Color, right: Color, lower: Color, across: Color| {
                [0, 1, 2, 3].map(|channel| {
                    let upper = first[channel] * (1.0 - fx) + right[channel] * fx;
                    let lower = lower[channel] * (1.0 - fx) + across[channel] * fx;
                    upper * (1.0 - fy) + lower * fy
                })
            };
            let zero = [0.0; 4];
            let (first_range, _) = self.overlap(shifted.clone());
            let (prev_range, _) = self.overlap((shifted.start - 1)..(shifted.end - 1));
            let mid_start = first_range.start.max(prev_range.start);
            let mid_end = first_range.end.min(prev_range.end).max(mid_start);
            let base = if mid_start < mid_end {
                (i64::from(shifted.start) + mid_start as i64 - i64::from(self.area.low[0])) as usize
            } else {
                0
            };
            let src_get = |row: Option<&[Levels]>, sx: i32| {
                row.filter(|_| self.area.axis(0).contains(&sx))
                    .map_or(zero, |r| read(r[(i64::from(sx) - i64::from(self.area.low[0])) as usize]))
            };
            for (target, y) in levels.chunks_exact_mut(span).zip(area.axis(1)) {
                let sy = y - dy;
                let top = self.row(sy);
                let bot = self.row(sy - 1);
                if top.is_none() && bot.is_none() {
                    continue;
                }
                let edge = |out: &mut [Levels], start: usize| {
                    for (i, pixel) in out.iter_mut().enumerate() {
                        let sx = shifted.start + (start + i) as i32;
                        let color =
                            blend(src_get(top, sx), src_get(top, sx - 1), src_get(bot, sx), src_get(bot, sx - 1));
                        *pixel = level(color);
                    }
                };
                if let (Some(top_row), Some(bot_row)) = (top, bot)
                    && mid_start < mid_end
                {
                    edge(&mut target[..mid_start], 0);
                    let mut right = read(top_row[base - 1]);
                    let mut across = read(bot_row[base - 1]);
                    let count = mid_end - mid_start;
                    for ((pixel, &t), &b) in target[mid_start..mid_end]
                        .iter_mut()
                        .zip(&top_row[base..base + count])
                        .zip(&bot_row[base..base + count])
                    {
                        let first = read(t);
                        let lower = read(b);
                        *pixel = level(blend(first, right, lower, across));
                        right = first;
                        across = lower;
                    }
                    edge(&mut target[mid_end..], mid_end);
                } else {
                    edge(target, 0);
                }
            }
        })
    }

    pub fn tiled(&self, tile: PixelBox, area: PixelBox, budget: &mut Budget) -> Option<Self> {
        if tile.is_empty() {
            return self.empty(budget);
        }
        let [tile_w, tile_h] = tile.size();
        let (tile_w_i, tile_h_i) = (tile_w as i64, tile_h as i64);
        Self::new(area, self.linear, budget, 2, |levels| {
            let [span, _] = area.size();
            if span == 0 {
                return;
            }
            let x_start = (i64::from(area.low[0]) - i64::from(tile.low[0])).rem_euclid(tile_w_i) as usize;
            let (tile_range, tile_base) = self.overlap(tile.axis(0));
            for (target, y) in levels.chunks_exact_mut(span).zip(area.axis(1)) {
                let sy = tile.low[1] + (i64::from(y) - i64::from(tile.low[1])).rem_euclid(tile_h_i) as i32;
                let Some(src) = self.row(sy) else {
                    continue;
                };
                if tile_range.is_empty() {
                    continue;
                }
                if tile_range == (0..tile_w) {
                    let first_len = span.min(tile_w - x_start);
                    for (pixel, &value) in target[..first_len].iter_mut().zip(&src[tile_base + x_start..]) {
                        *pixel = clamped_level(value);
                    }
                    let tail = (span - first_len).min(x_start);
                    for (pixel, &value) in target[first_len..first_len + tail].iter_mut().zip(&src[tile_base..]) {
                        *pixel = clamped_level(value);
                    }
                    let mut filled = first_len + tail;
                    while filled < span {
                        let take = filled.min(span - filled);
                        target.copy_within(0..take, filled);
                        filled += take;
                    }
                    continue;
                }
                let mut tx = x_start;
                for pixel in target.iter_mut() {
                    if tile_range.contains(&tx) {
                        *pixel = clamped_level(src[tile_base + tx - tile_range.start]);
                    }
                    tx += 1;
                    if tx == tile_w {
                        tx = 0;
                    }
                }
            }
        })
    }

    pub fn converted(&self, linear: bool, budget: &mut Budget) -> Option<Self> {
        if self.linear == linear {
            return Some(self.clone());
        }
        let levels = curve_for(linear);
        self.mapped(self.area, linear, budget, 3, |light| {
            let alpha = light[3];
            if alpha <= 0.0 || light[..3].iter().all(|&value| value <= 0.0) {
                return light;
            }
            let tone = apply_curve(levels, light.map(|value| value / alpha));
            tone.map(|value| value * alpha)
        })
    }

    pub fn texture(&self, budget: &mut Budget) -> Option<TexturePixels> {
        if self.area.is_empty() || !allows_pixels(budget, self.area.count()) {
            return None;
        }
        let hold = budget.hold(self.area.count().checked_mul(4)?)?;
        let bytes =
            self.pixels().iter().flat_map(|&pixel| pixel.map(|value| ((u32::from(value) + 128) / 257) as u8)).collect();
        Some(TexturePixels { size: self.area.size(), bytes, _hold: hold })
    }
}

const PARTS: usize = 4096;

type Curve = Box<[f32; PARTS + 2]>;

fn curve(change: impl Fn(f64) -> f64) -> Curve {
    let levels: Vec<_> = (0..PARTS + 2).map(|index| change((index as f64 / PARTS as f64).min(1.0)) as f32).collect();
    levels.try_into().unwrap_or_else(|_| unreachable!())
}

static LINEAR: LazyLock<Curve> =
    LazyLock::new(|| curve(|value| if value <= 0.04045 { value / 12.92 } else { ((value + 0.055) / 1.055).powf(2.4) }));
static SCREEN: LazyLock<Curve> = LazyLock::new(|| {
    curve(|value| if value <= 0.0031308 { value * 12.92 } else { 1.055 * value.powf(1.0 / 2.4) - 0.055 })
});

pub(super) fn tone(linear: bool, color: Color) -> Color {
    apply_curve(curve_for(linear), color)
}

fn curve_for(linear: bool) -> &'static [f32; PARTS + 2] {
    if linear { &LINEAR } else { &SCREEN }
}

fn apply_curve(levels: &[f32; PARTS + 2], color: Color) -> Color {
    let [a, b, c, _] = color.map(|value| {
        let value = if value.is_nan() { 1.0 } else { value };
        let place = value.clamp(0.0, 1.0) * PARTS as f32;
        let index = place as usize;
        levels[index] + (levels[index + 1] - levels[index]) * (place - index as f32)
    });
    [a, b, c, 1.0]
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::color::budget::Limits;

    fn sample_film(area: PixelBox, seed: u32, budget: &mut Budget) -> Film {
        Film::new(area, false, budget, 1, |pixels| {
            for (index, pixel) in pixels.iter_mut().enumerate() {
                let x = index as u32 ^ seed;
                let a = ((x.wrapping_mul(1_664_525) + 1_013_904_223) >> 16) as u16;
                *pixel = [
                    a.wrapping_mul(3) % (u32::from(a) + 1) as u16,
                    a.wrapping_mul(7) % (u32::from(a) + 1) as u16,
                    a.wrapping_mul(11) % (u32::from(a) + 1) as u16,
                    a,
                ];
            }
        })
        .unwrap()
    }

    fn box_of(x0: i32, y0: i32, x1: i32, y1: i32) -> PixelBox {
        PixelBox { low: [x0, y0], high: [x1, y1] }
    }

    #[test]
    fn joined_matches_point_sampling_on_all_overlaps() {
        let mut budget = Budget::new(Limits::PICTURE);
        let a = sample_film(box_of(-2, -1, 5, 4), 11, &mut budget);
        let others = [
            sample_film(box_of(-2, -1, 5, 4), 23, &mut budget),
            sample_film(box_of(0, 1, 8, 6), 37, &mut budget),
            sample_film(box_of(-5, -3, -3, 2), 41, &mut budget),
            sample_film(box_of(10, 10, 12, 12), 53, &mut budget),
            sample_film(PixelBox::EMPTY, 59, &mut budget),
            sample_film(box_of(2, 0, 3, 2), 61, &mut budget),
        ];
        let areas = [
            box_of(-2, -1, 5, 4),
            box_of(-4, -3, 9, 7),
            box_of(1, 0, 4, 3),
            box_of(20, 20, 23, 22),
            PixelBox::EMPTY,
        ];
        let change = |x: Color, y: Color| [0, 1, 2, 3].map(|i| x[i] * 0.5 + y[i] * 0.4 + 0.1);
        for b in &others {
            for &area in &areas {
                let actual = a.joined(b, area, &mut budget, change).unwrap();
                let mut expected = Vec::with_capacity(area.count());
                for y in area.axis(1) {
                    for x in area.axis(0) {
                        expected.push(level(change(a.get(x, y), b.get(x, y))));
                    }
                }
                assert_eq!(actual.pixels(), expected.as_slice(), "{:?} {:?}", b.area, area);
            }
        }
    }

    #[test]
    fn moved_matches_point_sampling_for_exact_and_fractional_offsets() {
        let mut budget = Budget::new(Limits::PICTURE);
        let films = [
            sample_film(box_of(-2, -1, 6, 5), 17, &mut budget),
            sample_film(box_of(0, 0, 1, 1), 29, &mut budget),
            sample_film(PixelBox::EMPTY, 31, &mut budget),
        ];
        let offsets = [[0.0, 0.0], [2.0, -3.0], [-1.0, 4.0], [0.25, 0.75], [-1.4, 2.3], [1e9, 0.0]];
        let bounds_list = [box_of(-10, -10, 10, 10), box_of(0, 0, 4, 3), box_of(2, 2, 2, 4)];
        for film in &films {
            for &offset in &offsets {
                for &bounds in &bounds_list {
                    let actual = film.moved(offset, bounds, &mut budget).unwrap();
                    let whole = offset.map(f64::floor);
                    if whole.iter().any(|value| value.abs() >= 1e8) {
                        assert!(actual.area.is_empty());
                        continue;
                    }
                    let [fx, fy] = [0, 1].map(|axis| (offset[axis] - whole[axis]) as f32);
                    let [dx, dy] = whole.map(|n| n as i32);
                    let exact = [fx, fy] == [0.0; 2];
                    let mut expected = Vec::with_capacity(actual.area.count());
                    for y in actual.area.axis(1) {
                        for x in actual.area.axis(0) {
                            let [x, y] = [x - dx, y - dy];
                            let first = film.get(x, y);
                            let color = if exact {
                                first
                            } else {
                                let right = film.get(x - 1, y);
                                let lower = film.get(x, y - 1);
                                let across = film.get(x - 1, y - 1);
                                [0, 1, 2, 3].map(|channel| {
                                    let upper = first[channel] * (1.0 - fx) + right[channel] * fx;
                                    let lower = lower[channel] * (1.0 - fx) + across[channel] * fx;
                                    upper * (1.0 - fy) + lower * fy
                                })
                            };
                            expected.push(level(color));
                        }
                    }
                    assert_eq!(actual.pixels(), expected.as_slice(), "{:?} {offset:?} {bounds:?}", film.area);
                }
            }
        }
    }

    #[test]
    fn clamped_level_matches_level_of_read_for_all_u16() {
        for value in 0..=u16::MAX {
            let alpha = value.wrapping_mul(37);
            let pixel = [value, u16::MAX - value, value / 2, alpha];
            assert_eq!(clamped_level(pixel), level(read(pixel)), "{value} {alpha}");
        }
    }

    #[test]
    fn tiled_matches_point_sampling_for_full_and_partial_tiles() {
        let mut budget = Budget::new(Limits::PICTURE);
        let film = sample_film(box_of(1, 2, 7, 6), 43, &mut budget);
        let tiles = [
            box_of(1, 2, 4, 5),
            box_of(2, 3, 7, 6),
            box_of(-1, 0, 5, 4),
            box_of(6, 5, 10, 9),
            box_of(20, 20, 24, 24),
            PixelBox::EMPTY,
        ];
        let areas = [box_of(-9, -7, 15, 11), box_of(2, 3, 3, 4), box_of(-2, 1, 1, 9), PixelBox::EMPTY];
        for &tile in &tiles {
            for &area in &areas {
                let actual = film.tiled(tile, area, &mut budget).unwrap();
                if tile.is_empty() {
                    assert!(actual.area.is_empty());
                    continue;
                }
                let place = |value: i32, axis: usize| {
                    tile.low[axis] + (value - tile.low[axis]).rem_euclid(tile.high[axis] - tile.low[axis])
                };
                let mut expected = Vec::with_capacity(area.count());
                for y in area.axis(1) {
                    for x in area.axis(0) {
                        expected.push(level(film.get(place(x, 0), place(y, 1))));
                    }
                }
                assert_eq!(actual.pixels(), expected.as_slice(), "{tile:?} {area:?}");
            }
        }
    }
}
