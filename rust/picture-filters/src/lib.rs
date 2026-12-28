#![forbid(unsafe_code)]

mod adjustments;
mod enhancement;
mod filters;
mod pixel_average;
mod power;
mod reduction;
mod story_histograms;
mod vignette_grain;

pub use adjustments::{AdjustmentFilter, PictureAdjustments};
pub use enhancement::Enhancement;
pub use filters::{ColorCube, Curve, Gaussian, HighlightsAndShadows, WhiteBalance};
pub use pixel_average::{averaged, averaged_into, averaged_strided};
pub use power::{srgb_decode_all, srgb_encode_all};
pub use reduction::{Reduction, ReductionAxis, TileKey, TilePlan, Tiles};
pub use story_histograms::story_image_histograms;
pub use vignette_grain::VignetteAndGrain;

pub type Ink = [f32; 4];

const PIXELS_PER_THREAD: usize = 1 << 16;
const MOST_THREADS: usize = 6;

pub(crate) const BYTE_TO_F32: [f32; 256] = {
    let mut table = [0.0f32; 256];
    let mut i = 0usize;
    while i < 256 {
        table[i] = i as f32 / 255.0;
        i += 1;
    }
    table
};

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub width: f64,
    pub height: f64,
}

impl Rect {
    pub const fn new(x: f64, y: f64, width: f64, height: f64) -> Self {
        Self { x, y, width, height }
    }

    pub const MISSING: Self = Self { x: f64::INFINITY, y: f64::INFINITY, width: 0.0, height: 0.0 };

    pub fn is_missing(self) -> bool {
        self.x == f64::INFINITY || self.y == f64::INFINITY
    }

    pub fn normalized(self) -> Self {
        if self.is_missing() {
            return Self::MISSING;
        }
        Self {
            x: self.x + swift_min_f64(0.0, self.width),
            y: self.y + swift_min_f64(0.0, self.height),
            width: self.width.abs(),
            height: self.height.abs(),
        }
    }

    pub fn max_x(self) -> f64 {
        self.x + self.width
    }

    pub fn max_y(self) -> f64 {
        self.y + self.height
    }

    pub fn covers(self, px: f64, py: f64) -> bool {
        px >= self.x && py >= self.y && px < self.max_x() && py < self.max_y()
    }
}

#[inline(always)]
pub(crate) fn swift_min_f32(x: f32, y: f32) -> f32 {
    if y < x { y } else { x }
}

#[inline(always)]
pub(crate) fn swift_max_f32(x: f32, y: f32) -> f32 {
    if y >= x { y } else { x }
}

#[inline(always)]
pub(crate) fn swift_min_f64(x: f64, y: f64) -> f64 {
    if y < x { y } else { x }
}

#[inline(always)]
pub(crate) fn swift_max_f64(x: f64, y: f64) -> f64 {
    if y >= x { y } else { x }
}

#[inline(always)]
pub fn limited(pixel: Ink, low: f32, high: f32) -> Ink {
    [
        limited_channel(pixel[0], low, high),
        limited_channel(pixel[1], low, high),
        limited_channel(pixel[2], low, high),
        limited_channel(pixel[3], low, high),
    ]
}

#[inline(always)]
pub(crate) fn limited_channel(v: f32, low: f32, high: f32) -> f32 {
    let raised = if (v.to_bits() & 0x7fff_ffff) <= 0x7f80_0000 && v >= low { v } else { low };
    if raised < high { raised } else { high }
}

#[inline(always)]
pub fn srgb_decode(c: f32) -> f32 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

#[inline(always)]
pub fn srgb_encode(c: f32) -> f32 {
    if c <= 0.0 {
        return 0.0;
    }
    if c >= 1.0 {
        return 1.0;
    }
    if c <= 0.0031308 { 12.92 * c } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
}

#[inline(always)]
pub fn rgba_to_ink(r: u8, g: u8, b: u8, a: u8) -> Ink {
    if a == 0 {
        return [0.0; 4];
    }
    let cr = r.min(a);
    let cg = g.min(a);
    let cb = b.min(a);
    [BYTE_TO_F32[cr as usize], BYTE_TO_F32[cg as usize], BYTE_TO_F32[cb as usize], BYTE_TO_F32[a as usize]]
}

#[inline(always)]
pub(crate) fn byte(value: f32) -> u8 {
    let whole = value as u8;
    whole.saturating_add(u8::from(value - f32::from(whole) >= 0.5))
}

#[inline(always)]
pub fn ink_to_rgba(pixel: Ink) -> [u8; 4] {
    [
        byte(swift_min_f32(255.0, swift_max_f32(0.0, pixel[0] * 255.0))),
        byte(swift_min_f32(255.0, swift_max_f32(0.0, pixel[1] * 255.0))),
        byte(swift_min_f32(255.0, swift_max_f32(0.0, pixel[2] * 255.0))),
        byte(swift_min_f32(255.0, swift_max_f32(0.0, pixel[3] * 255.0))),
    ]
}

#[inline(always)]
pub(crate) fn colored(pixel: Ink, f: impl FnOnce(Ink) -> Ink) -> Ink {
    let a = pixel[3];
    if a > 0.0 {
        let out = f([pixel[0] / a, pixel[1] / a, pixel[2] / a, 1.0]);
        [out[0] * a, out[1] * a, out[2] * a, out[3] * a]
    } else {
        [0.0; 4]
    }
}

pub(crate) fn thread_count(pixels: usize, rows: usize) -> usize {
    thread_count_with(pixels, rows, PIXELS_PER_THREAD)
}

pub(crate) fn thread_count_with(pixels: usize, rows: usize, per_thread: usize) -> usize {
    let most = (pixels / per_thread).min(rows);
    if most < 2 {
        return 1;
    }
    most.min(MOST_THREADS).min(std::thread::available_parallelism().map_or(1, usize::from))
}

pub(crate) fn valid_rgba_layout(len: usize, width: usize, height: usize, row_bytes: usize) -> bool {
    width > 0 && height > 0 && width <= row_bytes / 4 && height <= len / row_bytes
}

#[cfg(test)]
mod byte_tests {
    #[test]
    fn a_byte_is_the_rounded_value() {
        let near = (0..=256_u32).flat_map(|step| {
            let half = (step as f32 + 0.5).to_bits();
            [(step as f32).to_bits(), half - 1, half, half + 1]
        });
        let odd = [0.0, -0.0, -0.4, -0.5, -0.6, -300.0, 300.0, f32::MAX, f32::INFINITY, f32::NEG_INFINITY, f32::NAN];
        let spread = (0..=u32::MAX).step_by(65_521);
        for bits in near.chain(odd.map(f32::to_bits)).chain(spread) {
            let value = f32::from_bits(bits);
            assert_eq!(super::byte(value), value.round() as u8, "{value:e}");
        }
    }
}
