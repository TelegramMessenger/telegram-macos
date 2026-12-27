use super::{Brush, Canvas, Clip, Covers, Sheet, Span, clip::Opacity};
use crate::{budget::Budget, color::Color};
use path_raster::Blend;

type Pixel = [u8; 4];
const TILE: usize = 2048;

#[inline]
pub(super) fn put(pixel: &mut Pixel, mut color: Color, share: f32) {
    color[3] = 1.0;
    let weight = share * 255.0;
    let rest = 1.0 - share;
    for i in 0..4 {
        pixel[i] = (color[i] * weight + f32::from(pixel[i]) * rest + 0.5) as u8;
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

#[inline]
fn solid_row(row: &mut [Pixel], color: Color, strength: f32, covers: Covers<'_>) {
    let [r, g, b, _] = color.map(|v| (v * 255.0).round() as u8);
    let opaque = [r, g, b, 255];
    match covers {
        Covers::Uniform(cover) => {
            let share = cover.min(1.0) * strength;
            if share >= 0.999 {
                row.fill(opaque);
            } else if share > 0.0 {
                for pixel in row {
                    put(pixel, color, share);
                }
            }
        }
        Covers::Cells(cells) => {
            for (pixel, &cover) in row.iter_mut().zip(cells) {
                if cover > 0.0 {
                    let share = cover.min(1.0) * strength;
                    if share >= 0.999 {
                        *pixel = opaque;
                    } else {
                        put(pixel, color, share);
                    }
                }
            }
        }
    }
}

fn masked_solid(pixels: &mut [Pixel], color: Color, covers: Covers<'_>, opacity: Opacity<'_>, offset: usize) {
    let [r, g, b, _] = color.map(|v| (v * 255.0 + 0.5) as u8);
    let opaque = [r, g, b, 255];
    if let Covers::Uniform(1.0) = covers {
        match opacity {
            Opacity::Level(255) => pixels.fill(opaque),
            Opacity::Level(value) => {
                let share = f32::from(value) / 255.0;
                for pixel in pixels {
                    put(pixel, color, share);
                }
            }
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

pub(super) struct Fill<'a, B> {
    pub pixels: &'a mut [Pixel],
    pub width: usize,
    pub colors: &'a mut Vec<Color>,
    pub shares: &'a mut Vec<f32>,
    pub brush: &'a B,
    pub solid: Option<Color>,
    pub blend: Blend,
    pub alpha: f32,
    pub clip: &'a Clip,
    pub mask: Option<&'a [u8]>,
}

impl<B: Brush> Fill<'_, B> {
    pub fn paint(&mut self, span: Span<'_>, budget: &mut Budget<'_>) {
        let start = span.y * self.width + span.x;
        if let Some(color) = self.solid
            && self.blend == Blend::Normal
            && self.mask.is_none()
        {
            let pixels = &mut self.pixels[start..start + span.len];
            if !self.clip.masked() {
                solid_row(pixels, color, color[3] * self.alpha, span.covers);
                return;
            }
            if self.alpha == 1.0 && color[3] == 1.0 {
                self.clip.segments(span.x, span.y, span.len, |offset, count, opacity| {
                    masked_solid(&mut pixels[offset..offset + count], color, span.covers, opacity, offset);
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
                    if let Some(color) = self.solid {
                        let share = share * color[3];
                        if share > 0.0 {
                            for pixel in pixels {
                                mix(pixel, color, share, self.blend);
                            }
                        }
                    } else if !(share == 1.0 && self.blend == Blend::Normal && self.brush.opaque_row(x, span.y, pixels))
                    {
                        self.colors.resize(len, [0.0; 4]);
                        self.brush.row(x, span.y, self.colors, budget);
                        if share == 1.0 && self.blend == Blend::Normal {
                            over(pixels, self.colors);
                        } else {
                            for (pixel, &color) in pixels.iter_mut().zip(self.colors.iter()) {
                                let share = share * color[3];
                                if share > 0.0 {
                                    mix(pixel, color, share, self.blend);
                                }
                            }
                        }
                    }
                    continue;
                }
                self.shares.resize(len, 0.0);
                for (i, share) in self.shares.iter_mut().enumerate() {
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
                        *share *= f32::from(mask[from + i]) / 255.0;
                    }
                }
                if let Some(color) = self.solid {
                    for (pixel, &share) in pixels.iter_mut().zip(self.shares.iter()) {
                        let share = share * color[3];
                        if share > 0.0 {
                            mix(pixel, color, share, self.blend);
                        }
                    }
                    continue;
                }
                self.colors.resize(len, [0.0; 4]);
                let mut first = 0;
                while first < len {
                    if self.shares[first] <= 0.0 {
                        first += 1;
                        continue;
                    }
                    let mut end = first + 1;
                    while end < len && self.shares[end] > 0.0 {
                        end += 1;
                    }
                    self.brush.row(x + first, span.y, &mut self.colors[first..end], budget);
                    for ((pixel, &share), &color) in
                        pixels[first..end].iter_mut().zip(&self.shares[first..end]).zip(&self.colors[first..end])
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
