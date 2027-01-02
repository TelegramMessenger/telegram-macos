use super::{
    Brush, Canvas, Clip, Covers, Sheet, Span,
    clip::Opacity,
    image::{Kept, Straight},
};
use crate::{budget::Budget, color::Color, function::truncated};
use path_raster::Blend;

type Pixel = [u8; 4];
const TILE: usize = 2048;

#[inline]
pub(super) fn put(pixel: &mut Pixel, mut color: Color, share: f32) {
    color[3] = 1.0;
    let weight = share * 255.0;
    let rest = 1.0 - share;
    for i in 0..4 {
        pixel[i] = truncated(color[i] * weight + f32::from(pixel[i]) * rest + 0.5);
    }
}

#[inline]
fn mix(pixel: &mut Pixel, color: Color, share: f32, blend: Blend) {
    if blend == Blend::Normal {
        put(pixel, color, share);
        return;
    }
    let below = pixel.map(|b| f32::from(b) / 255.0);
    let opacity = below[3];
    let plain = if opacity > 0.0 { below.map(|v| (v / opacity).clamp(0.0, 1.0)) } else { below };
    let mixed = blend.mix(plain, color, false);
    let mut above = [1.0; 4];
    for i in 0..3 {
        above[i] = color[i] * (1.0 - opacity) + mixed[i].clamp(0.0, 1.0) * opacity;
    }
    for i in 0..4 {
        pixel[i] = ((above[i] * share + below[i] * (1.0 - share)) * 255.0 + 0.5) as u8;
    }
}

const LUT_MIN_LEN: usize = 32;

pub(super) struct SolidLut {
    key: Option<[u32; 4]>,
    table: [[u8; 256]; 4],
}

impl Default for SolidLut {
    fn default() -> Self {
        Self { key: None, table: [[0; 256]; 4] }
    }
}

impl SolidLut {
    #[inline]
    pub(super) fn fill(&mut self, pixels: &mut [Pixel], color: Color, share: f32) {
        let key = [color[0].to_bits(), color[1].to_bits(), color[2].to_bits(), share.to_bits()];
        if self.key != Some(key) {
            if pixels.len() < LUT_MIN_LEN
                || !(share.is_normal() && share > 0.0 && share <= 1.0)
                || !color[0].is_finite()
                || !color[1].is_finite()
                || !color[2].is_finite()
            {
                for pixel in pixels {
                    put(pixel, color, share);
                }
                return;
            }
            let weight = share * 255.0;
            let rest = 1.0 - share;
            for (i, c) in [color[0], color[1], color[2], 1.0].into_iter().enumerate() {
                let base = c * weight;
                let row = &mut self.table[i];
                for (p, slot) in row.iter_mut().enumerate() {
                    *slot = truncated(base + f32::from(p as u8) * rest + 0.5);
                }
            }
            self.key = Some(key);
        }
        let [r, g, b, a] = &self.table;
        for pixel in pixels {
            pixel[0] = r[usize::from(pixel[0])];
            pixel[1] = g[usize::from(pixel[1])];
            pixel[2] = b[usize::from(pixel[2])];
            pixel[3] = a[usize::from(pixel[3])];
        }
    }
}

#[derive(Clone, Copy)]
pub(super) struct Ink {
    pub color: Color,
    opaque: Pixel,
}

impl Ink {
    pub fn new(color: Color) -> Self {
        let [r, g, b, _] = color.map(|v| (v * 255.0).round() as u8);
        Self { color, opaque: [r, g, b, 255] }
    }

    #[inline]
    fn row(self, row: &mut [Pixel], strength: f32, covers: Covers<'_>, lut: &mut SolidLut) {
        match covers {
            Covers::Uniform(cover) => {
                let share = cover.min(1.0) * strength;
                if share >= 0.999 {
                    row.fill(self.opaque);
                } else if share > 0.0 {
                    lut.fill(row, self.color, share);
                }
            }
            Covers::Cells(cells) => {
                for (pixel, &cover) in row.iter_mut().zip(cells) {
                    if cover > 0.0 {
                        let share = cover.min(1.0) * strength;
                        if share >= 0.999 {
                            *pixel = self.opaque;
                        } else {
                            put(pixel, self.color, share);
                        }
                    }
                }
            }
        }
    }
}

pub(super) fn masked_solid(
    pixels: &mut [Pixel],
    color: Color,
    covers: Covers<'_>,
    opacity: Opacity<'_>,
    offset: usize,
    lut: &mut SolidLut,
) {
    let [r, g, b, _] = color.map(|v| (v * 255.0 + 0.5) as u8);
    let opaque = [r, g, b, 255];
    if let Covers::Uniform(1.0) = covers {
        match opacity {
            Opacity::Level(255) => pixels.fill(opaque),
            Opacity::Level(0) if color[0].is_finite() && color[1].is_finite() && color[2].is_finite() => {}
            Opacity::Level(value) => lut.fill(pixels, color, f32::from(value) / 255.0),
            Opacity::Samples(values) => {
                for (pixel, &value) in pixels.iter_mut().zip(values) {
                    match value {
                        0 => {}
                        255 => *pixel = opaque,
                        _ => put(pixel, color, f32::from(value) / 255.0),
                    }
                }
            }
        }
        return;
    }
    for (i, pixel) in pixels.iter_mut().enumerate() {
        let level = match opacity {
            Opacity::Level(value) => value,
            Opacity::Samples(values) => values[i],
        };
        if level == 0 {
            continue;
        }
        let cover = match covers {
            Covers::Uniform(level) => level,
            Covers::Cells(cells) => cells[offset + i],
        };
        if cover >= 1.0 && level == 255 {
            *pixel = opaque;
        } else if cover > 0.0 {
            put(pixel, color, cover.min(1.0) * (f32::from(level) / 255.0));
        }
    }
}

#[derive(Default)]
pub(super) struct Buffers {
    colors: Vec<Color>,
    shares: Vec<f32>,
    lut: SolidLut,
    pub kept: Kept,
}

pub(super) struct Fill<'a, B: ?Sized> {
    pub pixels: &'a mut [Pixel],
    pub top: usize,
    pub width: usize,
    pub buffers: &'a mut Buffers,
    pub brush: &'a B,
    pub straight: Option<&'a Straight<'a>>,
    pub solid: Option<Ink>,
    pub blend: Blend,
    pub alpha: f32,
    pub clip: &'a Clip,
    pub mask: Option<&'a [u8]>,
}

impl<B: Brush + ?Sized> Fill<'_, B> {
    pub fn paint(&mut self, span: Span<'_>, budget: &mut Budget<'_>) {
        let start = (span.y - self.top) * self.width + span.x;
        let Buffers { colors, shares, lut, kept } = &mut *self.buffers;
        if let Some(ink) = self.solid
            && self.blend == Blend::Normal
            && self.mask.is_none()
        {
            let pixels = &mut self.pixels[start..start + span.len];
            if !self.clip.masked() {
                ink.row(pixels, ink.color[3] * self.alpha, span.covers, lut);
                return;
            }
            if self.alpha == 1.0 && ink.color[3] == 1.0 {
                self.clip.segments(span.x, span.y, span.len, |offset, count, opacity| {
                    masked_solid(&mut pixels[offset..offset + count], ink.color, span.covers, opacity, offset, lut);
                });
                return;
            }
        }
        self.clip.segments(span.x, span.y, span.len, |offset, count, opacity| {
            for at in (0..count).step_by(TILE) {
                let len = TILE.min(count - at);
                let from = start + offset + at;
                let pixels = &mut self.pixels[from..from + len];
                let x = span.x + offset + at;
                if let (Covers::Uniform(cover), Opacity::Level(level), None) = (span.covers, opacity, self.mask) {
                    let share = cover.min(1.0) * self.alpha * (f32::from(level) / 255.0);
                    if share <= 0.0 {
                        continue;
                    }
                    if let Some(Ink { color, .. }) = self.solid {
                        let share = share * color[3];
                        if share > 0.0 {
                            if self.blend == Blend::Normal {
                                lut.fill(pixels, color, share);
                            } else {
                                for pixel in pixels {
                                    mix(pixel, color, share, self.blend);
                                }
                            }
                        }
                    } else if let Some(straight) = self.straight
                        && share == 1.0
                        && self.blend == Blend::Normal
                    {
                        straight.paint(x, span.y, pixels, kept);
                    } else if !(share == 1.0 && self.blend == Blend::Normal && self.brush.opaque_row(x, span.y, pixels))
                    {
                        colors.resize(len, [0.0; 4]);
                        self.brush.row(x, span.y, colors, budget);
                        if share == 1.0 && self.blend == Blend::Normal {
                            over(pixels, colors);
                        } else {
                            for (pixel, &color) in pixels.iter_mut().zip(colors.iter()) {
                                let share = share * color[3];
                                if share > 0.0 {
                                    mix(pixel, color, share, self.blend);
                                }
                            }
                        }
                    }
                    continue;
                }
                shares.resize(len, 0.0);
                for (i, share) in shares.iter_mut().enumerate() {
                    let cover = match span.covers {
                        Covers::Uniform(level) => level,
                        Covers::Cells(cells) => cells[offset + at + i],
                    };
                    let level = match opacity {
                        Opacity::Level(level) => level,
                        Opacity::Samples(values) => values[at + i],
                    };
                    *share = cover.min(1.0) * self.alpha * (f32::from(level) / 255.0);
                    if let Some(mask) = self.mask {
                        *share *= f32::from(mask[self.top * self.width + from + i]) / 255.0;
                    }
                }
                if let Some(Ink { color, .. }) = self.solid {
                    for (pixel, &share) in pixels.iter_mut().zip(shares.iter()) {
                        let share = share * color[3];
                        if share > 0.0 {
                            mix(pixel, color, share, self.blend);
                        }
                    }
                    continue;
                }
                colors.resize(len, [0.0; 4]);
                let mut first = 0;
                while first < len {
                    if shares[first] <= 0.0 {
                        first += 1;
                        continue;
                    }
                    let mut end = first + 1;
                    while end < len && shares[end] > 0.0 {
                        end += 1;
                    }
                    self.brush.row(x + first, span.y, &mut colors[first..end], budget);
                    for ((pixel, &share), &color) in
                        pixels[first..end].iter_mut().zip(&shares[first..end]).zip(&colors[first..end])
                    {
                        let share = share * color[3];
                        if share > 0.0 {
                            mix(pixel, color, share, self.blend);
                        }
                    }
                    first = end;
                }
            }
        });
    }
}

fn over(pixels: &mut [Pixel], colors: &[Color]) {
    for (pixel, &color) in pixels.iter_mut().zip(colors) {
        if color[3] == 1.0 {
            *pixel = color.map(|v| (v * 255.0 + 0.5) as u8);
        } else if color[3] > 0.0 {
            put(pixel, color, color[3]);
        }
    }
}

#[inline(always)]
pub(super) fn lay_over_pixel(pixel: &mut Pixel, color: Pixel) {
    let a = color[3];
    if a == 0 {
        return;
    }
    if a == 255 {
        *pixel = color;
        return;
    }
    let inv = 255 - u32::from(a);
    let blend = |c: u8, d: u8| ((u32::from(c) * 255 + u32::from(d) * inv + 127) / 255).min(255) as u8;
    *pixel = [blend(color[0], pixel[0]), blend(color[1], pixel[1]), blend(color[2], pixel[2]), blend(a, pixel[3])];
}

fn lay_normal_opaque_alpha(row: &mut [Pixel], above: &[Pixel]) {
    let (dst_chunks, dst_tail) = row.as_chunks_mut::<4>();
    let (src_chunks, src_tail) = above.as_chunks::<4>();
    for (dst, src) in dst_chunks.iter_mut().zip(src_chunks) {
        if src[0][3] | src[1][3] | src[2][3] | src[3][3] == 0 {
            continue;
        }
        if src[0][3] & src[1][3] & src[2][3] & src[3][3] == 255 {
            *dst = *src;
            continue;
        }
        for (pixel, &color) in dst.iter_mut().zip(src) {
            lay_over_pixel(pixel, color);
        }
    }
    for (pixel, &color) in dst_tail.iter_mut().zip(src_tail) {
        lay_over_pixel(pixel, color);
    }
}

struct NormalLayerLut {
    level: u8,
    weight: [f32; 256],
    rest: [f32; 256],
    src255: [f32; 256],
    dst255: [f32; 256],
}

impl NormalLayerLut {
    fn new() -> Self {
        Self { level: 0, weight: [0.0; 256], rest: [0.0; 256], src255: [0.0; 256], dst255: [0.0; 256] }
    }

    fn prepare(&mut self, alpha: f32, level: u8) {
        if self.level == level {
            return;
        }
        let level_share = f32::from(level) / 255.0;
        for a in 1..=255usize {
            let share = (alpha * f32::from(a as u8) / 255.0) * level_share;
            self.weight[a] = if share > 0.0 { share * 255.0 } else { 0.0 };
            self.rest[a] = 1.0 - share;
        }
        let w255 = self.weight[255];
        let r255 = self.rest[255];
        for v in 0..=255usize {
            let vf = f32::from(v as u8);
            self.src255[v] = (vf / 255.0) * w255;
            self.dst255[v] = vf * r255;
        }
        self.level = level;
    }

    #[inline(always)]
    fn blend_opaque(&self, pixel: &mut Pixel, color: Pixel, w255: f32) {
        *pixel = [
            truncated(self.src255[usize::from(color[0])] + self.dst255[usize::from(pixel[0])] + 0.5),
            truncated(self.src255[usize::from(color[1])] + self.dst255[usize::from(pixel[1])] + 0.5),
            truncated(self.src255[usize::from(color[2])] + self.dst255[usize::from(pixel[2])] + 0.5),
            truncated(w255 + self.dst255[usize::from(pixel[3])] + 0.5),
        ];
    }

    #[inline(always)]
    fn blend_pixel(&self, pixel: &mut Pixel, color: Pixel, w255: f32) {
        let a = color[3];
        if a == 0 {
            return;
        }
        if a == 255 {
            if w255 > 0.0 {
                self.blend_opaque(pixel, color, w255);
            }
            return;
        }
        let idx = usize::from(a);
        let w = self.weight[idx];
        if w > 0.0 {
            let af = f32::from(a);
            let r = self.rest[idx];
            *pixel = [
                truncated((f32::from(color[0]) / af) * w + f32::from(pixel[0]) * r + 0.5),
                truncated((f32::from(color[1]) / af) * w + f32::from(pixel[1]) * r + 0.5),
                truncated((f32::from(color[2]) / af) * w + f32::from(pixel[2]) * r + 0.5),
                truncated(w + f32::from(pixel[3]) * r + 0.5),
            ];
        }
    }

    fn paint(&self, row: &mut [Pixel], above: &[Pixel]) {
        let w255 = self.weight[255];
        let (dst_chunks, dst_tail) = row.as_chunks_mut::<4>();
        let (src_chunks, src_tail) = above.as_chunks::<4>();
        for (dst, src) in dst_chunks.iter_mut().zip(src_chunks) {
            if src[0][3] | src[1][3] | src[2][3] | src[3][3] == 0 {
                continue;
            }
            if w255 > 0.0 && src[0][3] & src[1][3] & src[2][3] & src[3][3] == 255 {
                for (pixel, &color) in dst.iter_mut().zip(src) {
                    self.blend_opaque(pixel, color, w255);
                }
                continue;
            }
            for (pixel, &color) in dst.iter_mut().zip(src) {
                self.blend_pixel(pixel, color, w255);
            }
        }
        for (pixel, &color) in dst_tail.iter_mut().zip(src_tail) {
            self.blend_pixel(pixel, color, w255);
        }
    }
}

impl Canvas {
    pub fn lay(
        &mut self,
        layer: &Sheet,
        alpha: f32,
        blend: Blend,
        clip: &Clip,
        mask: Option<&Sheet>,
        budget: &mut Budget<'_>,
    ) {
        if clip.is_empty()
            || !budget.charge(clip.width() * (clip.bottom - clip.top), if blend == Blend::Normal { 2 } else { 6 })
        {
            return;
        }
        let layer = layer.values().as_chunks::<4>().0;
        let below = self.pixels.as_chunks_mut::<4>().0;
        let mask = mask.map(Sheet::values);
        if blend == Blend::Normal && mask.is_none() && alpha.is_finite() && (0.0..=1.0).contains(&alpha) {
            if alpha == 0.0 {
                return;
            }
            let mut lut = NormalLayerLut::new();
            for y in clip.top..clip.bottom {
                let line = y * self.width + clip.left;
                clip.segments(clip.left, y, clip.width(), |offset, len, opacity| {
                    let start = line + offset;
                    let above = &layer[start..start + len];
                    let row = &mut below[start..start + len];
                    match opacity {
                        Opacity::Level(0) => {}
                        Opacity::Level(255) if alpha == 1.0 => lay_normal_opaque_alpha(row, above),
                        Opacity::Level(level) => {
                            lut.prepare(alpha, level);
                            lut.paint(row, above);
                        }
                        Opacity::Samples(samples) => {
                            for (i, (pixel, &color)) in row.iter_mut().zip(above).enumerate() {
                                if color[3] == 0 {
                                    continue;
                                }
                                let a = f32::from(color[3]);
                                let share = (alpha * a / 255.0) * (f32::from(samples[i]) / 255.0);
                                if share > 0.0 {
                                    if share == 1.0 && color[3] == 255 {
                                        *pixel = color;
                                    } else {
                                        put(pixel, color.map(|v| f32::from(v) / a), share);
                                    }
                                }
                            }
                        }
                    }
                });
            }
            return;
        }
        for y in clip.top..clip.bottom {
            let line = y * self.width + clip.left;
            clip.segments(clip.left, y, clip.width(), |offset, len, opacity| {
                let start = line + offset;
                let above = &layer[start..start + len];
                let row = &mut below[start..start + len];
                for (i, (pixel, &color)) in row.iter_mut().zip(above).enumerate() {
                    if color[3] == 0 {
                        continue;
                    }
                    let a = f32::from(color[3]);
                    let mut share = alpha * a / 255.0;
                    let level = match opacity {
                        Opacity::Level(level) => level,
                        Opacity::Samples(samples) => samples[i],
                    };
                    share *= f32::from(level) / 255.0;
                    if let Some(mask) = mask {
                        share *= f32::from(mask[start + i]) / 255.0;
                    }
                    if share > 0.0 {
                        if blend == Blend::Normal && share == 1.0 && color[3] == 255 {
                            *pixel = color;
                        } else {
                            mix(pixel, color.map(|v| f32::from(v) / a), share, blend);
                        }
                    }
                }
            });
        }
    }
}
