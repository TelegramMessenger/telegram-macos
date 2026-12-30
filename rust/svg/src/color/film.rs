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

    pub(super) fn get(&self, x: i32, y: i32) -> Color {
        if !self.area.axis(0).contains(&x) || !self.area.axis(1).contains(&y) {
            return [0.0; 4];
        }
        let [left, top] = self.area.low;
        read(self.pixels()[(y - top) as usize * self.area.axis(0).len() + (x - left) as usize])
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
            for (target, (y, x)) in levels.iter_mut().zip(area.axis(1).flat_map(|y| area.axis(0).map(move |x| (y, x))))
            {
                *target = level(change(self.get(x, y), other.get(x, y)));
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
            let [fx, fy] = fraction;
            for (pixel, (y, x)) in levels.iter_mut().zip(area.axis(1).flat_map(|y| area.axis(0).map(move |x| (y, x)))) {
                let [x, y] = [x - dx, y - dy];
                let first = self.get(x, y);
                let color = if exact {
                    first
                } else {
                    let right = self.get(x - 1, y);
                    let lower = self.get(x, y - 1);
                    let across = self.get(x - 1, y - 1);
                    [0, 1, 2, 3].map(|channel| {
                        let upper = first[channel] * (1.0 - fx) + right[channel] * fx;
                        let lower = lower[channel] * (1.0 - fx) + across[channel] * fx;
                        upper * (1.0 - fy) + lower * fy
                    })
                };
                *pixel = level(color);
            }
        })
    }

    pub fn tiled(&self, tile: PixelBox, area: PixelBox, budget: &mut Budget) -> Option<Self> {
        if tile.is_empty() {
            return self.empty(budget);
        }
        let place = |value: i32, axis: usize| {
            tile.low[axis] + (value - tile.low[axis]).rem_euclid(tile.high[axis] - tile.low[axis])
        };
        Self::new(area, self.linear, budget, 2, |levels| {
            for (pixel, (y, x)) in levels.iter_mut().zip(area.axis(1).flat_map(|y| area.axis(0).map(move |x| (y, x)))) {
                *pixel = level(self.get(place(x, 0), place(y, 1)));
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
