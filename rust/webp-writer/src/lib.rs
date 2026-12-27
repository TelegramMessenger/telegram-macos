#![forbid(unsafe_code)]

mod alpha;
mod bit_writer;
mod block;
mod coefficients;
mod encoder;
mod planes;
mod prediction;
mod segments;
mod tables;
mod threads;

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
    let planes = planes::Planes::new(w, h, premultiplied_rgba);
    let has_alpha = !planes.alpha.is_empty();
    let (picture, compressed) = threads::both(
        has_alpha && planes.threads() > 1,
        || encoder::encode(&planes, f64::from(quality as f32) / 100.0),
        || if has_alpha { alpha::encode(&planes.alpha, w) } else { Vec::new() },
    );
    let mut picture = picture?;
    drop(planes);
    if !picture.len().is_multiple_of(2) {
        picture.push(0)
    }
    let mut file = Vec::with_capacity(20 + picture.len());
    file.extend_from_slice(b"RIFF\0\0\0\0WEBP");
    if has_alpha {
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

#[cfg(test)]
mod tests;
