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

fn ramp_words(color: [u8; 4]) -> [u32; 256] {
    std::array::from_fn(|a| u32::from_ne_bytes(premultiplied(color, a as u8)))
}

#[inline(always)]
fn first_opaque(alphas: [u8; 8]) -> Option<usize> {
    const LOW: u64 = 0x7f7f_7f7f_7f7f_7f7f;
    let inverted = !u64::from_le_bytes(alphas);
    let hits = !(((inverted & LOW) + LOW) | inverted | LOW);
    (hits != 0).then(|| (hits.trailing_zeros() / 8) as usize)
}

#[inline]
fn all_rows(data: &[u8], width: usize, stride: usize, check: impl Fn(&[[u8; 4]]) -> bool) -> bool {
    if stride == width * 4 {
        check(data.as_chunks::<4>().0)
    } else {
        data.chunks_exact(stride)
            .all(|row| check(&row.as_chunks::<4>().0[..width]))
    }
}

#[inline]
fn is_mask_color(data: &[u8], width: usize, stride: usize, color: [u8; 4]) -> bool {
    if color[..3] == [0; 3] {
        let rgb = u32::from_ne_bytes([255, 255, 255, 0]);
        all_rows(data, width, stride, |row| {
            row.chunks(64).all(|chunk| {
                chunk
                    .iter()
                    .fold(0_u32, |bad, &p| bad | (u32::from_ne_bytes(p) & rgb))
                    == 0
            })
        })
    } else if color[..3] == [255; 3] {
        all_rows(data, width, stride, |row| {
            row.chunks(64).all(|chunk| {
                chunk.iter().fold(0_u32, |bad, &p| {
                    let word = u32::from_ne_bytes(p);
                    bad | (word ^ word.rotate_left(8))
                }) == 0
            })
        })
    } else {
        let palette = ramp_words(color);
        all_rows(data, width, stride, |row| {
            row.chunks(64).all(|chunk| {
                chunk.iter().fold(0_u32, |bad, &p| {
                    bad | (u32::from_ne_bytes(p) ^ palette[usize::from(p[3])])
                }) == 0
            })
        })
    }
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
        let row_bytes = self.width * 4;
        let tight = self.stride == row_bytes;
        let mut plane = Vec::with_capacity(self.width * self.height);
        let mut opaque = None;
        let mut scan_row = |pixels: &[[u8; 4]]| {
            let (chunks, tail) = pixels.as_chunks::<8>();
            for chunk in chunks {
                let alphas = [
                    chunk[0][3],
                    chunk[1][3],
                    chunk[2][3],
                    chunk[3][3],
                    chunk[4][3],
                    chunk[5][3],
                    chunk[6][3],
                    chunk[7][3],
                ];
                plane.extend_from_slice(&alphas);
                if opaque.is_none()
                    && let Some(lane) = first_opaque(alphas)
                {
                    opaque = Some(chunk[lane]);
                }
            }
            for &p in tail {
                plane.push(p[3]);
                if opaque.is_none() && p[3] == 255 {
                    opaque = Some(p);
                }
            }
        };
        if tight {
            scan_row(data.as_chunks::<4>().0);
        } else {
            for row in data.chunks_exact(self.stride) {
                scan_row(&row.as_chunks::<4>().0[..self.width]);
            }
        }
        if let Some(color) = opaque
            && is_mask_color(data, self.width, self.stride, color)
        {
            return Some((plane, Pixels::Mask(color)));
        }
        let bytes = if tight {
            data.to_vec()
        } else {
            let mut bytes = vec![0; data.len()];
            for (dst, src) in bytes
                .chunks_exact_mut(self.stride)
                .zip(data.chunks_exact(self.stride))
            {
                dst[..row_bytes].copy_from_slice(&src[..row_bytes]);
            }
            bytes
        };
        Some((plane, Pixels::Bytes(bytes)))
    }

    fn expand(self, plane: &[u8], pixel: impl Fn(u8) -> [u8; 4]) -> Vec<u8> {
        let mut bytes = vec![0; self.height * self.stride];
        if self.stride == self.width * 4 {
            for (out, &a) in bytes.as_chunks_mut::<4>().0.iter_mut().zip(plane) {
                *out = pixel(a);
            }
        } else {
            for (dst, row) in bytes
                .chunks_exact_mut(self.stride)
                .zip(plane.chunks_exact(self.width))
            {
                for (out, &a) in dst.as_chunks_mut::<4>().0.iter_mut().zip(row) {
                    *out = pixel(a);
                }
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
                } else if color[..3] == [255; 3] {
                    self.expand(plane, |a| [a; 4])
                } else {
                    let palette = ramp(*color);
                    self.expand(plane, |a| palette[usize::from(a)])
                };
                Some(Cow::Owned(bytes))
            }
        }
    }
}
