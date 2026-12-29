#![forbid(unsafe_code)]

use path_raster::{Contours, Coverage, Part, Rule};

pub struct Mask<'a> {
    pub x: i64,
    pub y: i64,
    pub width: usize,
    pub height: usize,
    pub rgba: bool,
    pub bytes: &'a [u8],
}

fn checked_length(width: usize, height: usize) -> Option<usize> {
    let count = width.checked_mul(height)?;
    (width > 0 && height > 0 && width <= 16384 && height <= 16384 && count <= 16 * 1024 * 1024).then_some(count * 4)
}

pub fn raster(width: usize, height: usize, geometry: &Contours, masks: &[Mask], color: [f32; 4], remaining_work: usize) -> Option<Vec<u8>> {
    let mut bytes = vec![0; checked_length(width, height)?];
    raster_into(width, height, geometry, masks, color, remaining_work, &mut bytes)?;
    Some(bytes)
}

pub fn raster_into(width: usize, height: usize, geometry: &Contours, masks: &[Mask], color: [f32; 4], remaining_work: usize, bytes: &mut [u8]) -> Option<()> {
    if bytes.len() != checked_length(width, height)?
        || remaining_work > 1 << 23
        || !color.iter().all(|v| (0.0..=1.0).contains(v))
        || geometry.points().len() > 1 << 20
        || !geometry.points().iter().flatten().all(|v| v.is_finite())
        || masks.len() > 65536
    {
        return None;
    }
    let mut total_mask_bytes = 0usize;
    for mask in masks {
        total_mask_bytes = total_mask_bytes.checked_add(mask.bytes.len())?;
        if total_mask_bytes > 64 * 1024 * 1024 {
            return None;
        }
    }

    let mut coverage = Coverage::<4>::new(width, height);
    if coverage.take(geometry, Rule::NonZero) > remaining_work / 16 {
        return None;
    }

    let alpha = color[3];
    let ink = [color[0] * alpha * 255.0, color[1] * alpha * 255.0, color[2] * alpha * 255.0, alpha * 255.0];
    bytes.fill(0);
    let paint = |v: f32| ink.map(|i| (i * v.min(1.0) + 0.5) as u8);
    let mut rows = coverage.rows();
    while let Some(row) = rows.next_row() {
        let line = bytes.get_mut(row.row * width * 4..(row.row + 1) * width * 4)?;
        let (pixels, []) = line.as_chunks_mut::<4>() else { return None };
        for part in row.parts() {
            match part {
                Part::Even { start, end, cover } if cover > 0.0 => pixels.get_mut(start..end)?.fill(paint(cover)),
                Part::Cells { start, covers } => {
                    for (pixel, &cover) in pixels.get_mut(start..start + covers.len())?.iter_mut().zip(covers) {
                        if cover > 0.0 {
                            *pixel = paint(cover);
                        }
                    }
                }
                _ => {}
            }
        }
    }

    for mask in masks {
        let channels = if mask.rgba { 4 } else { 1 };
        if mask.bytes.len() != mask.width.checked_mul(mask.height)?.checked_mul(channels)? {
            return None;
        }
        let (x, y) = (mask.x, mask.y);
        let end_x = x.checked_add(i64::try_from(mask.width).ok()?)?.min(width as i64).max(x.max(0));
        let end_y = y.checked_add(i64::try_from(mask.height).ok()?)?.min(height as i64).max(y.max(0));
        for row in y.max(0)..end_y {
            for col in x.max(0)..end_x {
                let index = ((row - y) as usize * mask.width + (col - x) as usize) * channels;
                let place = (row as usize * width + col as usize) * 4;
                let cover = f32::from(mask.bytes[index + channels - 1]) / 255.0;
                if cover <= 0.0 {
                    continue;
                }
                let remaining = 1.0 - if mask.rgba { cover } else { alpha * cover };
                for channel in 0..4 {
                    let source = if mask.rgba { f32::from(mask.bytes[index + channel]) } else { ink[channel] * cover };
                    bytes[place + channel] = (source + f32::from(bytes[place + channel]) * remaining + 0.5).min(255.0) as u8;
                }
            }
        }
    }
    Some(())
}

mod packed;
pub use packed::raster_packed;
