#![forbid(unsafe_code)]

mod alpha;
mod bit_writer;
mod block;
mod coefficients;
mod encoder;
mod planes;
mod prediction;
mod segments;
mod share;
mod tables;

use encoder::Encoder;

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum ColorSpace {
    Srgb,
    DisplayP3,
}

pub fn encode(
    width: i64,
    height: i64,
    premultiplied_rgba: &[u8],
    color_space: ColorSpace,
    quality: f64,
) -> Option<Vec<u8>> {
    encode_with_workers(width, height, premultiplied_rgba, color_space, quality, workers())
}

fn encode_with_workers(
    width: i64,
    height: i64,
    premultiplied_rgba: &[u8],
    color_space: ColorSpace,
    quality: f64,
    workers: usize,
) -> Option<Vec<u8>> {
    if !(0.0..=100.0).contains(&quality)
        || !(1..=16383).contains(&width)
        || !(1..=16383).contains(&height)
        || width * height > 4 << 20
        || color_space != ColorSpace::Srgb
        || premultiplied_rgba.len() != (width * height * 4) as usize
    {
        return None;
    }
    let (w, h) = (width as usize, height as usize);
    let mut planes = planes::Planes::new(w, h, premultiplied_rgba, workers);
    let alpha = std::mem::take(&mut planes.alpha);
    let quality = f64::from(quality as f32) / 100.0;
    let small = w * h <= 1 << 18;
    let compress = || alpha::encode(&alpha, w, workers);
    let encode = || Encoder::new(planes, quality, workers).picture();
    let (picture, compressed) = if !alpha.is_empty() && small {
        share::both(encode, compress, workers)
    } else {
        (encode(), if alpha.is_empty() { Vec::new() } else { compress() })
    };
    let mut picture = picture?;
    if !picture.len().is_multiple_of(2) {
        picture.push(0)
    }
    let mut file = Vec::with_capacity(20 + picture.len());
    file.extend_from_slice(b"RIFF\0\0\0\0WEBP");
    if !alpha.is_empty() {
        let mut canvas = [0u8; 10];
        canvas[0] = 0x10;
        canvas[4..6].copy_from_slice(&((w - 1) as u16).to_le_bytes());
        canvas[7..9].copy_from_slice(&((h - 1) as u16).to_le_bytes());
        file.reserve(36 + compressed.len() + picture.len());
        chunk(&mut file, b"VP8X", &canvas);
        chunk(&mut file, b"ALPH", &compressed);
    }
    chunk(&mut file, b"VP8 ", &picture);
    let size = (file.len() - 8) as u32;
    file[4..8].copy_from_slice(&size.to_le_bytes());
    Some(file)
}

fn chunk(file: &mut Vec<u8>, tag: &[u8; 4], bytes: &[u8]) {
    file.extend_from_slice(tag);
    file.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
    file.extend_from_slice(bytes);
    if !bytes.len().is_multiple_of(2) {
        file.push(0)
    }
}

pub fn encode_alpha(alpha: &[u8], width: usize, height: usize) -> Option<Vec<u8>> {
    if !(1..=16383).contains(&width) || !(1..=16383).contains(&height) {
        return None;
    }
    if alpha.len() != width.checked_mul(height)? {
        return None;
    }
    Some(alpha::encode(alpha, width, workers()))
}

fn workers() -> usize {
    std::thread::available_parallelism().map_or(1, usize::from).min(8)
}

pub fn levels(rows: [[i32; 4]; 4]) -> ([i16; 16], i32, bool, u32) {
    let levels = block::Levels::new(block::Block(rows));
    (levels.values, levels.len() as i32 - 1, levels.used != 0, levels.details())
}

#[cfg(test)]
mod tests;
