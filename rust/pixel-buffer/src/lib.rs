#![forbid(unsafe_code)]

mod recognition;
pub use recognition::{GrayPicture, linux_text_picture, windows_text_picture};

use std::borrow::Cow;

const PIXEL_BYTE_LIMIT: usize = 64 * 1024 * 1024;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum Format {
    Rgba8,
    Bgra8,
    Rgba16,
    Rgba16Float,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Layout {
    pub width: usize,
    pub height: usize,
    pub bytes_per_row: usize,
    pub offset: usize,
    pub format: Format,
    pub opaque: bool,
}

#[derive(Debug, Eq, PartialEq)]
pub enum Overlay {
    Original,
    Rgba(Vec<u8>),
}

impl Layout {
    fn rows(self, data: &[u8]) -> Option<&[u8]> {
        let step = match self.format {
            Format::Rgba8 | Format::Bgra8 => 4,
            Format::Rgba16 => 8,
            Format::Rgba16Float => return None,
        };
        if self.width == 0 || self.height == 0 || self.width.checked_mul(step)? > self.bytes_per_row {
            return None;
        }
        data.get(self.offset..)?.get(..self.bytes_per_row.checked_mul(self.height)?)
    }

    pub fn pixels(self, data: &[u8]) -> Option<Cow<'_, [u8]>> {
        let rows = self.rows(data)?;
        if self.format == Format::Rgba8 && !self.opaque && self.bytes_per_row == self.width * 4 {
            return Some(Cow::Borrowed(rows));
        }
        Some(Cow::Owned(self.render(rows, |pixel| pixel)))
    }

    pub fn black_overlay(self, data: &[u8], opacity: f64, as_mask: bool) -> Option<Overlay> {
        let rows = self.rows(data)?;
        if !opacity.is_finite() || self.width * 4 > PIXEL_BYTE_LIMIT / self.height {
            return None;
        }
        let alpha = (opacity.clamp(0.0, 1.0) as f32 * 255.0).round() as u8;
        if alpha == 0 && !as_mask {
            return Some(Overlay::Original);
        }
        let pixels = if as_mask {
            self.render(rows, |[_, _, _, a]| {
                let fill = if alpha == 255 {
                    (u16::from(a) * u16::from(a) / 255) as u8
                } else {
                    product(a, product(a, alpha))
                };
                [0, 0, 0, 255 - a + fill]
            })
        } else {
            let keep = 255 - alpha;
            self.render(rows, |[r, g, b, a]| {
                [product(r, keep), product(g, keep), product(b, keep), alpha + product(a, keep)]
            })
        };
        Some(Overlay::Rgba(pixels))
    }

    pub fn display_bgra(self, data: &[u8]) -> Option<(Vec<u8>, bool)> {
        let rows = self.rows(data)?;
        if self.width * 4 > PIXEL_BYTE_LIMIT / self.height {
            return None;
        }
        let mut alpha = 255;
        let pixels = self.render(rows, |[r, g, b, a]| {
            alpha &= a;
            [b, g, r, a]
        });
        Some((pixels, alpha == 255))
    }

    fn render(self, rows: &[u8], mut apply: impl FnMut([u8; 4]) -> [u8; 4]) -> Vec<u8> {
        let mut output = vec![0; self.width * self.height * 4];
        let alpha = if self.opaque { 255 } else { 0 };
        match self.format {
            Format::Rgba8 => self.map(rows, &mut output, |[r, g, b, a]| apply([r, g, b, a | alpha])),
            Format::Bgra8 => self.map(rows, &mut output, |[b, g, r, a]| apply([r, g, b, a | alpha])),
            Format::Rgba16 => self.map(rows, &mut output, |[_, r, _, g, _, b, _, a]| apply([r, g, b, a | alpha])),
            Format::Rgba16Float => unreachable!(),
        }
        output
    }

    fn map<const N: usize>(self, rows: &[u8], output: &mut [u8], mut convert: impl FnMut([u8; N]) -> [u8; 4]) {
        for (source, target) in rows.chunks_exact(self.bytes_per_row).zip(output.chunks_exact_mut(self.width * 4)) {
            for (&input, pixel) in source.as_chunks::<N>().0.iter().zip(target.as_chunks_mut::<4>().0) {
                *pixel = convert(input);
            }
        }
    }
}

fn product(x: u8, y: u8) -> u8 {
    ((u16::from(x) * u16::from(y) + 127) / 255) as u8
}

pub fn mirror_frame_rows(pixels: &mut [u8], width: usize, height: usize, bytes_per_row: usize) {
    if width <= 1 || height == 0 || width > bytes_per_row / 4 || height > pixels.len() / bytes_per_row {
        return;
    }
    for row in pixels[..height * bytes_per_row].chunks_exact_mut(bytes_per_row) {
        row[..width * 4].as_chunks_mut::<4>().0.reverse();
    }
}
