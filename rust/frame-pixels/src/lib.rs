#![forbid(unsafe_code)]

mod blend;
mod matrix;
mod wide;

use matrix::{Matrix, Shift};
use std::borrow::Cow;
use std::sync::Mutex;
use std::thread;
use wide::{Known, Tables};

const BLOCK: usize = 512;
const LARGEST_SIDE: usize = 8192;
const MAX_SURFACE_BYTES: usize = 128 * 1024 * 1024;
const MOST_PIXELS: usize = 4096 * 4096;
const PIXELS_PER_THREAD: usize = 1 << 19;
const MOST_THREADS: usize = 4;
const MOST_WIDE_THREADS: usize = 8;

static OPAQUE: [u8; BLOCK] = [255; BLOCK];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Format {
    Bgra,
    VideoRange,
    FullRange,
    VideoRangeAlpha,
}

impl Format {
    pub fn from_code(code: u32) -> Option<Self> {
        match &code.to_be_bytes() {
            b"BGRA" => Some(Self::Bgra),
            b"420v" => Some(Self::VideoRange),
            b"420f" => Some(Self::FullRange),
            b"v0a8" => Some(Self::VideoRangeAlpha),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Color {
    pub matrix: i64,
    pub primaries: i64,
    pub transfer: i64,
}

#[derive(Clone, Copy)]
pub struct Frame<'a> {
    format: Format,
    width: usize,
    height: usize,
    bytes: &'a [u8],
    color: Color,
}

impl<'a> Frame<'a> {
    pub fn byte_count(format: Format, width: usize, height: usize) -> Option<usize> {
        if width == 0 || height == 0 || width > LARGEST_SIDE || height > LARGEST_SIDE || width * height > MOST_PIXELS {
            return None;
        }
        let luma = width * height;
        let chroma = width.next_multiple_of(2) * height.div_ceil(2);
        Some(match format {
            Format::Bgra => luma * 4,
            Format::VideoRange | Format::FullRange => luma + chroma,
            Format::VideoRangeAlpha => luma + chroma + luma,
        })
    }

    pub fn new(format: Format, width: usize, height: usize, bytes: &'a [u8], color: Color) -> Option<Self> {
        (Self::byte_count(format, width, height)? == bytes.len()).then_some(Self {
            format,
            width,
            height,
            bytes,
            color,
        })
    }

    pub fn resized_bgra(
        &self,
        target: (usize, usize),
        bytes_per_row: usize,
        premultiplied: bool,
        processors: usize,
    ) -> Option<(Cow<'a, [u8]>, bool)> {
        let (width, height) = target;
        Self::byte_count(Format::Bgra, width, height)?;
        if bytes_per_row < width * 4 || bytes_per_row > MAX_SURFACE_BYTES / height {
            return None;
        }
        let source = self.bgra(premultiplied, processors);
        let size = (self.width, self.height);
        let pixels = if target == size && bytes_per_row == width * 4 {
            source
        } else {
            telegram_picture_filters::averaged_strided(&source, size, self.width * 4, target, bytes_per_row, false)?
                .into()
        };
        let opaque = if !bytes_per_row.is_multiple_of(4) {
            (3..pixels.len()).step_by(4).all(|i| i % bytes_per_row >= width * 4 || pixels[i] == 255)
        } else {
            matches!(self.format, Format::VideoRange | Format::FullRange)
                || pixels
                    .chunks_exact(bytes_per_row)
                    .all(|row| row[..width * 4].as_chunks::<4>().0.iter().all(|p| p[3] == 255))
        };
        Some((pixels, opaque))
    }

    pub fn bgra(&self, premultiplied: bool, processors: usize) -> Cow<'a, [u8]> {
        if self.format == Format::Bgra {
            return self.bytes.into();
        }
        let mut pixels = vec![0; self.width * self.height * 4];
        self.bgra_into(premultiplied, processors, &mut pixels);
        pixels.into()
    }

    pub fn bgra_into(&self, premultiplied: bool, processors: usize, pixels: &mut [u8]) -> bool {
        if pixels.len() != self.width * self.height * 4 {
            return false;
        }
        if self.format == Format::Bgra {
            pixels.copy_from_slice(self.bytes);
            return true;
        }
        if self.color.primaries == 3 && self.format != Format::VideoRangeAlpha {
            let (tables, matrix) = (Tables::of(self.color.transfer), Matrix::wide(self));
            self.paint_into(pixels, processors.min(MOST_WIDE_THREADS), |top, target| {
                let mut known = Known::new(target.len());
                self.paint(top, target, |line, luma, chroma, _, target| {
                    if line == 0 {
                        known.color(chroma);
                    }
                    known.paint(tables, &matrix, luma, target);
                });
            });
            return true;
        }
        let matrix = Matrix::new(self);
        let blend = match self.format {
            Format::VideoRangeAlpha if premultiplied => blend::multiply,
            Format::VideoRangeAlpha => blend::divide,
            _ => blend::keep,
        };
        self.paint_into(pixels, processors.min(MOST_THREADS), |top, target| {
            let mut shifts = [Shift::new(), Shift::new(), Shift::new()];
            self.paint(top, target, |line, luma, chroma, alpha, target| {
                if line == 0 {
                    matrix.shift(chroma, &mut shifts);
                }
                blend(&matrix, &shifts, luma, alpha, target);
            });
        });
        true
    }

    fn paint_into(&self, pixels: &mut [u8], processors: usize, paint: impl Fn(usize, &mut [[u8; 4]]) + Sync) {
        let threads = (self.width * self.height / PIXELS_PER_THREAD).min(processors).max(1);
        let rows = self.height.div_ceil(2).div_ceil(threads) * 2;
        let bands = Mutex::new(pixels.as_chunks_mut().0.chunks_mut(rows * self.width).enumerate());
        let next = || bands.lock().ok()?.next();
        let work = || {
            while let Some((band, target)) = next() {
                paint(band * rows, target);
            }
        };
        thread::scope(|scope| {
            for _ in 1..threads {
                if thread::Builder::new().spawn_scoped(scope, work).is_err() {
                    break;
                }
            }
            work();
        });
    }

    fn paint(
        &self,
        top: usize,
        target: &mut [[u8; 4]],
        mut paint: impl FnMut(usize, &[u8], &[u8], &[u8], &mut [[u8; 4]]),
    ) {
        let width = self.width;
        let chroma_width = width.next_multiple_of(2);
        let (luma, chroma) = self.bytes.split_at(width * self.height);
        let (chroma, alpha) = chroma.split_at(chroma_width * self.height.div_ceil(2));
        for (row, target) in (top..).step_by(2).zip(target.chunks_mut(width * 2)) {
            let chroma = &chroma[row / 2 * chroma_width..][..chroma_width];
            for (left, chroma) in (0..).step_by(BLOCK).zip(chroma.chunks(BLOCK)) {
                let count = BLOCK.min(width - left);
                for (line, target) in target.chunks_exact_mut(width).enumerate() {
                    let start = (row + line) * width + left;
                    let alpha = alpha.get(start..start + count).unwrap_or(&OPAQUE[..count]);
                    paint(line, &luma[start..][..count], chroma, alpha, &mut target[left..][..count]);
                }
            }
        }
    }
}
