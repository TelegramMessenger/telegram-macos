#![forbid(unsafe_code)]

use std::borrow::Cow;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Pixels {
    Mask([u8; 4]),
    Bytes(Vec<u8>),
}

pub const BLACK_TEMPLATE: Pixels = Pixels::Mask([0; 4]);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Layout {
    width: usize,
    height: usize,
    stride: usize,
}

fn premultiplied(color: [u8; 4], alpha: u8) -> [u8; 4] {
    let channel = |c: u8| ((u16::from(c) * u16::from(alpha) + 127) / 255) as u8;
    [
        channel(color[0]),
        channel(color[1]),
        channel(color[2]),
        alpha,
    ]
}

fn ramp(color: [u8; 4]) -> [[u8; 4]; 256] {
    std::array::from_fn(|a| premultiplied(color, a as u8))
}

impl Layout {
    pub fn new(width: usize, height: usize, bytes_per_row: usize) -> Option<Self> {
        if width == 0
            || height == 0
            || bytes_per_row < width.checked_mul(4)?
            || bytes_per_row.checked_mul(height)? > isize::MAX as usize
        {
            return None;
        }
        Some(Self {
            width,
            height,
            stride: bytes_per_row,
        })
    }

    pub fn capture(self, data: &[u8]) -> Option<(Vec<u8>, Pixels)> {
        let data = data.get(..self.height * self.stride)?;
        let rows = data
            .chunks_exact(self.stride)
            .map(|row| &row.as_chunks::<4>().0[..self.width]);
        let mut plane = Vec::with_capacity(self.width * self.height);
        for row in rows.clone() {
            plane.extend(row.iter().map(|p| p[3]));
        }
        if let Some(&color) = rows.clone().flatten().find(|p| p[3] == 255) {
            let palette = ramp(color);
            if rows
                .clone()
                .all(|row| row.iter().all(|&p| p == palette[usize::from(p[3])]))
            {
                return Some((plane, Pixels::Mask(color)));
            }
        }
        let mut bytes = vec![0; data.len()];
        for (dst, row) in bytes.chunks_exact_mut(self.stride).zip(rows) {
            dst[..self.width * 4].copy_from_slice(row.as_flattened());
        }
        Some((plane, Pixels::Bytes(bytes)))
    }

    fn expand(self, plane: &[u8], pixel: impl Fn(u8) -> [u8; 4]) -> Vec<u8> {
        let mut bytes = vec![0; self.height * self.stride];
        for (dst, row) in bytes
            .chunks_exact_mut(self.stride)
            .zip(plane.chunks_exact(self.width))
        {
            for (out, &a) in dst.as_chunks_mut::<4>().0.iter_mut().zip(row) {
                *out = pixel(a);
            }
        }
        bytes
    }

    pub fn bytes<'a>(self, pixels: &'a Pixels, plane: &[u8]) -> Option<Cow<'a, [u8]>> {
        let len = self.height * self.stride;
        match pixels {
            Pixels::Bytes(bytes) => bytes.get(..len).map(Cow::Borrowed),
            Pixels::Mask(color) => {
                let plane = plane.get(..self.width * self.height)?;
                let bytes = if color[..3] == [0; 3] {
                    self.expand(plane, |a| [0, 0, 0, a])
                } else {
                    let palette = ramp(*color);
                    self.expand(plane, |a| palette[usize::from(a)])
                };
                Some(Cow::Owned(bytes))
            }
        }
    }
}
